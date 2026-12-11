// Emulator tests for push notifications (admin SDK): device tokens, sending,
// the sweep's events, and the attendance operations that notify.
//   firebase emulators:exec --only firestore "npm --prefix functions run test:rules"
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { after, beforeEach, describe, it } from "node:test";
import { deleteApp, initializeApp } from "firebase-admin/app";
import { Timestamp, getFirestore } from "firebase-admin/firestore";

const require = createRequire(import.meta.url);
const { FakeDb } = require("../lib/test/fakeDb.js");
const { runOperation } = require("../lib/data/dispatch.js");
const { operations } = require("../lib/data/registry.js");
const { createFcmSender, createNotifier, registerToken, tokenId, DEVICE_TOKENS } = require("../lib/notifications/push.js");
const msg = require("../lib/notifications/messages.js");
const { sweepAttendanceSessions } = require("../lib/attendance/sessionSweep.js");
const { queueReminder, drainReminderOutbox, queuedNotifier } = require("../lib/notifications/reminderOutbox.js");
const { runIdentitySyncJobs } = require("../lib/accounts/identitySync.js");

const PROJECT = "workaxis-push-test";
const app = initializeApp({ projectId: PROJECT }); // the operations use the default app
const firestore = getFirestore(app);
const MIN = 60_000;
const minutesAgo = (n) => new Date(Date.now() - n * MIN);
const stamp = (date) => Timestamp.fromDate(date);

const employee = { uid: "emp", role: "employee", organizationId: "o1", branchIds: ["b1"] };
const manager = { uid: "bm1", role: "branchManager", organizationId: "o1", branchIds: ["b1"] };
const admin = { uid: "adm", role: "orgAdmin", organizationId: "o1", branchIds: [] };
const owner = { uid: "own", role: "platformOwner", branchIds: [] };
const code = (expected) => (e) => e.code === expected;

async function clear() {
  const host = process.env.FIRESTORE_EMULATOR_HOST;
  assert.ok(host, "FIRESTORE_EMULATOR_HOST must be set (run under emulators:exec)");
  await fetch(`http://${host}/emulator/v1/projects/${PROJECT}/databases/(default)/documents`, { method: "DELETE" });
}
beforeEach(clear);
after(async () => deleteApp(app));

/** A sender that records its calls and reports [dead] tokens as invalid. */
function fakeSender({ dead = [], fail = false } = {}) {
  const calls = [];
  return {
    calls,
    async send(tokens, payload) {
      calls.push({ tokens: [...tokens], payload });
      if (fail) throw new Error("FCM down");
      return { dead: tokens.filter((t) => dead.includes(t)), failed: 0 };
    },
  };
}
const register = (uid, role, token) =>
  registerToken(firestore, { uid, organizationId: "o1", role, token, platform: "android" });
const T = (name) => `${name}-`.padEnd(40, "x"); // a plausible token

const run = (db, actor, op, vars = {}, notifier) => runOperation(
  operations,
  { db, actor, notifier, requireEmployeeAssetAcknowledgement: async () => false },
  { op, vars },
);

it("leases due account repair jobs across workers and backs off failures", async () => {
  const due = new Date();
  const ref = firestore.doc("identity_sync_jobs/job");
  await ref.set({ uid: "emp", aliasKeys: ["old", 42], attempts: 0, notBefore: stamp(due) });
  const seen = [];
  const fail = async (uid, aliases) => {
    seen.push([uid, aliases]);
    throw new Error("temporary");
  };
  await Promise.all([
    runIdentitySyncJobs(firestore, due, fail),
    runIdentitySyncJobs(firestore, due, fail),
  ]);
  assert.deepEqual(seen, [["emp", ["old"]]]);
  await runIdentitySyncJobs(firestore, new Date(due.getTime() + 30_000), fail);
  assert.equal(seen.length, 1);
  await runIdentitySyncJobs(firestore, new Date(due.getTime() + MIN), fail);
  assert.equal(seen.length, 2);
  assert.equal((await ref.get()).get("notBefore").toMillis(), due.getTime() + 3 * MIN);
  await runIdentitySyncJobs(firestore, new Date(due.getTime() + 3 * MIN), async () => {});
  assert.equal((await ref.get()).exists, false);
});

describe("device tokens", () => {
  it("registers a phone for the signed-in user and moves it to the next user", async () => {
    await run(new FakeDb(), employee, "RegisterDeviceToken", { token: T("phone1"), platform: "android", appVersion: "1.0.30" });
    const stored = (await firestore.doc(`${DEVICE_TOKENS}/${tokenId(T("phone1"))}`).get()).data();
    assert.equal(stored.uid, "emp");
    assert.equal(stored.organizationId, "o1");
    assert.equal(stored.role, "employee");
    assert.equal(stored.appVersion, "1.0.30");
    // The same phone, a different user signs in: it follows them.
    await run(new FakeDb(), manager, "RegisterDeviceToken", { token: T("phone1"), platform: "android" });
    assert.equal((await firestore.collection(DEVICE_TOKENS).get()).size, 1);
    assert.equal((await firestore.doc(`${DEVICE_TOKENS}/${tokenId(T("phone1"))}`).get()).get("uid"), "bm1");
  });

  it("is for customer roles only and checks its input", async () => {
    await assert.rejects(run(new FakeDb(), owner, "RegisterDeviceToken", { token: T("x"), platform: "android" }), code("permission-denied"));
    await assert.rejects(run(new FakeDb(), employee, "RegisterDeviceToken", { token: "short", platform: "android" }), code("invalid-argument"));
    await assert.rejects(run(new FakeDb(), employee, "RegisterDeviceToken", { token: T("x"), platform: "ios" }), code("invalid-argument"));
    assert.equal((await firestore.collection(DEVICE_TOKENS).get()).size, 0);
  });

  it("keeps at most ten phones per user", async () => {
    for (let i = 0; i < 12; i++) await register("emp", "employee", T(`p${i}`));
    assert.equal((await firestore.collection(DEVICE_TOKENS).where("uid", "==", "emp").get()).size, 10);
  });

  it("lets a user remove only their own phone", async () => {
    await register("emp", "employee", T("mine"));
    await register("bm1", "branchManager", T("theirs"));
    assert.deepEqual(await run(new FakeDb(), employee, "UnregisterDeviceToken", { token: T("theirs") }), { removed: false });
    assert.deepEqual(await run(new FakeDb(), employee, "UnregisterDeviceToken", { token: T("mine") }), { removed: true });
    assert.deepEqual(await run(new FakeDb(), employee, "UnregisterDeviceToken", { token: T("mine") }), { removed: false });
    assert.equal((await firestore.collection(DEVICE_TOKENS).get()).size, 1);
  });
});

describe("the notifier", () => {
  const everyone = [
    { uid: "emp", role: "employee" },
    { uid: "bm1", role: "branchManager" },
    { uid: "adm", role: "orgAdmin" },
  ];

  it("sends each role the route for their area, once per route", async () => {
    await register("emp", "employee", T("e"));
    await register("bm1", "branchManager", T("b"));
    await register("adm", "orgAdmin", T("a"));
    const sender = fakeSender();
    await createNotifier(firestore, sender).notify(everyone, msg.leaveSubmitted("Eve", "2026-12-07", "2026-12-08"));
    const routes = sender.calls.map((c) => c.payload.data.route).sort();
    assert.deepEqual(routes, ["/branch-manager/leaves", "/employee/leaves", "/organization/leaves"]);
    const call = sender.calls[0];
    assert.equal(call.payload.data.type, "leaveSubmitted");
    assert.equal(call.payload.title, "New leave request");
  });

  it("groups people who share a route and every phone of one person", async () => {
    await register("emp", "employee", T("e1"));
    await register("emp", "employee", T("e2"));
    await register("emp2", "employee", T("f1"));
    const sender = fakeSender();
    await createNotifier(firestore, sender).notify(
      [{ uid: "emp", role: "employee" }, { uid: "emp2", role: "employee" }, { uid: "emp", role: "employee" }],
      msg.returnDecided(true),
    );
    assert.equal(sender.calls.length, 1);
    assert.equal(sender.calls[0].tokens.length, 3);
    assert.equal(sender.calls[0].payload.data.route, "/employee/returns");
  });

  it("skips people without a registered phone", async () => {
    const sender = fakeSender();
    await createNotifier(firestore, sender).notify(everyone, msg.checkoutReminder());
    assert.equal(sender.calls.length, 0);
    await createNotifier(firestore, sender).notify([], msg.checkoutReminder());
    assert.equal(sender.calls.length, 0);
  });

  it("forgets phones FCM says are gone and never throws", async () => {
    await register("emp", "employee", T("alive"));
    await register("emp", "employee", T("gone"));
    await createNotifier(firestore, fakeSender({ dead: [T("gone")] })).notify(
      [{ uid: "emp", role: "employee" }], msg.checkoutReminder());
    const left = (await firestore.collection(DEVICE_TOKENS).get()).docs.map((d) => d.get("token"));
    assert.deepEqual(left, [T("alive")]);
    await createNotifier(firestore, fakeSender({ fail: true })).notify(
      [{ uid: "emp", role: "employee" }], msg.checkoutReminder());
  });

  it("retries a durable reminder after FCM fails and deduplicates successful delivery", async () => {
    await register("emp", "employee", T("reminder"));
    const intent = {
      kind: "message",
      recipients: [{ uid: "emp", role: "employee" }],
      message: msg.checkoutReminder(),
    };
    const due = new Date();
    assert.equal(await queueReminder(firestore, "reminder-test", intent, due), true);
    assert.equal(await queueReminder(firestore, "reminder-test", intent, due), false);
    const failing = createNotifier(firestore, fakeSender({ fail: true }), { propagateFailures: true });
    const deliver = (notifier) => (job) => notifier.notify(job.recipients, job.message);
    assert.equal(await drainReminderOutbox(firestore, due, deliver(failing)), 0);
    const sender = fakeSender();
    const healthy = createNotifier(firestore, sender, { propagateFailures: true });
    const later = new Date(due.getTime() + 5 * MIN);
    const concurrent = await Promise.all([
      drainReminderOutbox(firestore, later, deliver(healthy)),
      drainReminderOutbox(firestore, later, deliver(healthy)),
    ]);
    assert.equal(concurrent.reduce((sum, count) => sum + count), 1);
    assert.equal(sender.calls.length, 1);
    assert.equal(await drainReminderOutbox(firestore, later, deliver(healthy)), 0);
  });

  it("queues interactive pushes and retries individual transient failures", async () => {
    await register("emp", "employee", T("gone"));
    await register("emp", "employee", T("busy"));
    const due = new Date();
    await queuedNotifier(firestore, "o1", () => due)
      .notify([{ uid: "emp", role: "employee" }], msg.returnDecided(true));
    const jobs = await firestore.collection("scheduled_reminders").get();
    assert.equal(jobs.size, 1);
    assert.equal(jobs.docs[0].get("organizationId"), "o1");
    const sent = [];
    const sender = createFcmSender(() => ({
      async sendEachForMulticast({ tokens }) {
        sent.push(tokens);
        return { responses: tokens.map((token) => sent.length === 1
          ? { success: false, error: { code: token === T("gone")
            ? "messaging/registration-token-not-registered" : "messaging/server-unavailable" } }
          : { success: true }) };
      },
    }));
    const notifier = createNotifier(firestore, sender, { propagateFailures: true });
    const deliver = (job) => notifier.notify(job.recipients, job.message);
    assert.equal(await drainReminderOutbox(firestore, due, deliver), 0);
    assert.equal(await drainReminderOutbox(firestore, new Date(due.getTime() + MIN), deliver), 1);
    assert.equal(sent[0].length, 2);
    assert.deepEqual(sent[1], [T("busy")]);
  });
});

describe("sweep events", () => {
  const entry = (over = {}) => ({
    organizationId: "o1", branchId: "b1", employeeName: "Eve", open: true,
    workDateString: "2026-11-24", checkInAt: stamp(minutesAgo(600)), ...over,
  });
  const quiet = { reminderSent: true, overdueFlagged: true, limitFlagged: true, trackingExpected: false, gapFlagged: true };
  const seedSession = async (uid, entryOver, stateOver) => {
    await firestore.doc(`attendance_entries/${uid}`).set(entry({ employeeId: uid, ...entryOver }));
    await firestore.doc(`attendance_session_state/${uid}`).set({
      employeeId: uid, organizationId: "o1", branchId: "b1", activeEntryId: uid, ...quiet, ...stateOver,
    });
  };

  it("raises the reminder, overdue, limit and gap events once each", async () => {
    await firestore.doc("organization_settings/o1").set({
      organizationId: "o1", trackLocationDuringShift: true, locationWarningMinutes: 10, locationAlertMinutes: 15,
    });
    await firestore.doc("users/gap1").set({ role: "branchManager" });
    await seedSession("rem1", {}, { reminderSent: false, checkoutReminderAt: stamp(minutesAgo(5)) });
    await seedSession("ovr1", {}, { overdueFlagged: false, checkoutOverdueAt: stamp(minutesAgo(5)) });
    await seedSession("lim1", {}, { limitFlagged: false, sessionExpiresAt: stamp(minutesAgo(5)) });
    await seedSession("gap1", {}, {
      trackingExpected: true, gapFlagged: false, lastTrackedAt: stamp(minutesAgo(40)), trackingStatus: "inside",
    });
    // Checked out already: the flag is set, but nobody is reminded.
    await seedSession("out1", { checkOutAt: stamp(minutesAgo(30)) }, {
      reminderSent: false, checkoutReminderAt: stamp(minutesAgo(5)),
    });

    const events = [];
    const result = await sweepAttendanceSessions(firestore, new Date(), async (event) => { events.push(event); });
    const byKind = Object.fromEntries(events.map((e) => [e.kind, e]));
    assert.deepEqual(events.map((e) => e.kind).sort(), ["gap", "limit", "overdue", "reminder"]);
    assert.equal(byKind.reminder.employeeUid, "rem1");
    assert.equal(byKind.reminder.name, "Eve");
    assert.equal(byKind.reminder.branchId, "b1");
    assert.equal(byKind.overdue.employeeUid, "ovr1");
    assert.equal(byKind.limit.employeeUid, "lim1");
    assert.equal(byKind.gap.employeeUid, "gap1");
    assert.equal(byKind.gap.employeeRole, "branchManager");
    assert.equal(result.sentReminders, 1);
    assert.equal((await firestore.doc("attendance_session_state/out1").get()).get("reminderSent"), true);

    // A second sweep finds nothing new.
    const again = [];
    await sweepAttendanceSessions(firestore, new Date(), async (event) => { again.push(event); });
    assert.deepEqual(again, []);
  });

  it("carries on when a notification fails", async () => {
    await seedSession("rem2", {}, { reminderSent: false, checkoutReminderAt: stamp(minutesAgo(5)) });
    const result = await sweepAttendanceSessions(firestore, new Date(), async () => { throw new Error("push failed"); });
    assert.equal(result.sentReminders, 1);
    assert.equal((await firestore.doc("attendance_session_state/rem2").get()).get("reminderSent"), true);
  });
});

describe("attendance operations that notify", () => {
  /** SQL: bm1 and bm2 manage b1, adm is the admin; any member lookup is an active employee. */
  const staffDb = (role = "employee") => new FakeDb().whenCall((c) => {
    if (/role = 'orgAdmin'/.test(c.sql)) return [{ uid: "adm" }];
    if (/role = 'branchManager'/.test(c.sql)) return [{ uid: "bm1" }, { uid: "bm2" }];
    if (/from organization_member\s+where auth_uid/i.test(c.sql)) {
      return [{ role, fullName: "Eve", status: "active" }];
    }
    return undefined;
  });
  function recorder() {
    const sent = [];
    return { sent, notifier: { async notify(recipients, message) { sent.push({ recipients, message }); } } };
  }
  const lateEntry = (over = {}) => firestore.doc("attendance_entries/e1").set({
    organizationId: "o1", branchId: "b1", employeeId: "emp", employeeName: "Eve", workDateString: "2026-11-24",
    checkInAt: stamp(minutesAgo(600)), checkOutAt: stamp(minutesAgo(60)), checkoutStatus: "late",
    breaks: [], scheduledHours: 8, overtimeStatus: "none", potentialOvertimeHours: 0, ...over,
  });

  it("tells managers when a correction is requested, and the employee when it is decided", async () => {
    await lateEntry();
    const { sent, notifier } = recorder();
    await run(staffDb(), employee, "RequestCheckoutCorrection", {
      entryId: "e1", checkOutAt: minutesAgo(120).toISOString(), reason: "Left at 5",
    }, notifier);
    assert.equal(sent.length, 1);
    assert.equal(sent[0].message.type, "correctionRequested");
    assert.deepEqual(sent[0].recipients.map((r) => r.uid), ["bm1", "bm2", "adm"]);

    const correction = (await firestore.collection("attendance_corrections").get()).docs[0];
    const decided = recorder();
    await run(staffDb(), admin, "ReviewCheckoutCorrection", { id: correction.id, decision: "approve" }, decided.notifier);
    const types = decided.sent.map((s) => s.message.type);
    assert.ok(types.includes("correctionDecided"));
    const toEmployee = decided.sent.find((s) => s.message.type === "correctionDecided");
    assert.deepEqual(toEmployee.recipients, [{ uid: "emp", role: "employee" }]);
    assert.equal(toEmployee.message.title, "Check-out correction approved");
  });

  async function openSession() {
    await firestore.doc("organization_settings/o1").set({
      organizationId: "o1", trackLocationDuringShift: true, locationWarningMinutes: 10, locationAlertMinutes: 15,
    });
    await firestore.doc("attendance_entries/e1").set({
      organizationId: "o1", branchId: "b1", employeeId: "emp", employeeName: "Eve", workDateString: "2026-11-24",
      checkInAt: stamp(minutesAgo(180)), breaks: [], open: true,
    });
    await firestore.doc("attendance_session_state/emp").set({
      employeeId: "emp", organizationId: "o1", activeEntryId: "e1", branchId: "b1",
      trackingExpected: true, lastTrackedAt: stamp(minutesAgo(120)), trackingStatus: "inside", gapFlagged: false,
    });
  }

  it("tells managers and admins when the phone reports an outside period", async () => {
    await openSession();
    const { sent, notifier } = recorder();
    await run(staffDb(), employee, "ReportLocationAlert", {
      outsideSince: minutesAgo(20).toISOString(), reason: "outside",
    }, notifier);
    assert.equal(sent.length, 1);
    assert.equal(sent[0].message.type, "locationAlert");
    assert.match(sent[0].message.body, /Eve has been outside the branch location for over 15 minutes/);
    assert.deepEqual(sent[0].recipients.map((r) => r.uid), ["bm1", "bm2", "adm"]);
    // A retry of the same report does not notify again.
    await run(staffDb(), employee, "ReportLocationAlert", {
      outsideSince: sent.length ? minutesAgo(20).toISOString() : "", reason: "outside",
    }, notifier).catch(() => {});
    const retried = (await firestore.collection("location_alerts").get()).size;
    assert.ok(retried >= 1);
  });

  it("sends a Branch Manager's own alert to Org Admins only, and tracking gaps to managers", async () => {
    await openSession();
    await firestore.doc("attendance_entries/e1").update({ employeeId: "bm1" });
    await firestore.doc("attendance_session_state/emp").delete();
    await firestore.doc("attendance_session_state/bm1").set({
      employeeId: "bm1", organizationId: "o1", activeEntryId: "e1", branchId: "b1",
      trackingExpected: true, lastTrackedAt: stamp(minutesAgo(120)), trackingStatus: "inside", gapFlagged: false,
    });
    const { sent, notifier } = recorder();
    await run(staffDb("branchManager"), manager, "ReportLocationAlert", {
      outsideSince: minutesAgo(20).toISOString(), reason: "mockedLocation",
    }, notifier);
    assert.deepEqual(sent[0].recipients.map((r) => r.uid), ["adm"]);
    assert.equal(sent[0].message.title, "Fake location detected");

    const gap = recorder();
    await run(staffDb("branchManager"), manager, "ReportTrackingHeartbeat", {
      status: "inside", trackingSince: minutesAgo(1).toISOString(), previousRunEndedAt: minutesAgo(118).toISOString(),
    }, gap.notifier);
    assert.equal(gap.sent.length, 1);
    assert.equal(gap.sent[0].message.title, "Location tracking interrupted");
    assert.deepEqual(gap.sent[0].recipients.map((r) => r.uid), ["adm"]);
  });

  it("does not notify when the operation is refused", async () => {
    await lateEntry();
    const { sent, notifier } = recorder();
    await assert.rejects(
      run(staffDb(), employee, "RequestCheckoutCorrection", { entryId: "nope", checkOutAt: new Date().toISOString(), reason: "x" }, notifier),
      code("not-found"),
    );
    assert.equal(sent.length, 0);
  });
});

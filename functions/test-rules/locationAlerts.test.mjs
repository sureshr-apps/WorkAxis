// Emulator tests for the out-of-geofence alert operations (admin SDK).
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
const { loadEntryAlerts, planAlertClosures } = require("../lib/attendance/locationAlertStore.js");
const { sweepAttendanceSessions } = require("../lib/attendance/sessionSweep.js");

const PROJECT = "workaxis-location-alerts-test";
// The operations use the default Firebase app.
const app = initializeApp({ projectId: PROJECT });
const firestore = getFirestore(app);
const MIN = 60_000;
const minutesAgo = (n) => new Date(Date.now() - n * MIN);
const stamp = (date) => Timestamp.fromDate(date);

const employee = { uid: "emp", role: "employee", organizationId: "o1", branchIds: ["b1"] };
const peerManager = { uid: "bm2", role: "branchManager", organizationId: "o1", branchIds: ["b1"] };
const manager = { uid: "bm1", role: "branchManager", organizationId: "o1", branchIds: ["b1"] };
const admin = { uid: "adm", role: "orgAdmin", organizationId: "o1", branchIds: [] };
const otherAdmin = { uid: "adm2", role: "orgAdmin", organizationId: "o2", branchIds: [] };

const run = (actor, op, vars = {}) => runOperation(
  operations,
  { db: new FakeDb(), actor, requireEmployeeAssetAcknowledgement: async () => false },
  { op, vars },
);
const code = (expected) => (e) => e.code === expected;

async function clear() {
  const host = process.env.FIRESTORE_EMULATOR_HOST;
  assert.ok(host, "FIRESTORE_EMULATOR_HOST must be set (run under emulators:exec)");
  await fetch(`http://${host}/emulator/v1/projects/${PROJECT}/databases/(default)/documents`, { method: "DELETE" });
}

async function seed({ tracking = true, entryOver = {}, settingsOver = {}, stateOver = {} } = {}) {
  await firestore.doc("organization_settings/o1").set({
    organizationId: "o1",
    trackLocationDuringShift: tracking,
    locationWarningMinutes: 10,
    locationAlertMinutes: 15,
    ...settingsOver,
  });
  await firestore.doc("attendance_entries/e1").set({
    organizationId: "o1", branchId: "b1", employeeId: "emp", employeeName: "Eve",
    workDateString: "2026-11-24", checkInAt: stamp(minutesAgo(180)), breaks: [], open: true,
    ...entryOver,
  });
  await firestore.doc("users/emp").set({ role: "employee" });
  await firestore.doc("attendance_session_state/emp").set({
    employeeId: "emp", organizationId: "o1", activeEntryId: "e1", branchId: "b1", ...stateOver,
  });
}

beforeEach(clear);
after(async () => deleteApp(app));

const report = (outsideMinutesAgo, extra = {}) => run(employee, "ReportLocationAlert", {
  outsideSince: minutesAgo(outsideMinutesAgo).toISOString(),
  reason: "outside",
  latitude: 12.97, longitude: 77.59, accuracyMeters: 20,
  ...extra,
});

describe("reporting an outside period", () => {
  it("stores the alert once, however often the phone retries", async () => {
    await seed();
    const outsideSince = minutesAgo(16).toISOString();
    const vars = { outsideSince, reason: "outside", latitude: 12.97, longitude: 77.59 };
    const first = await run(employee, "ReportLocationAlert", vars);
    const again = await run(employee, "ReportLocationAlert", vars);
    assert.equal(first.alert.id, again.alert.id);
    const docs = await firestore.collection("location_alerts").get();
    assert.equal(docs.size, 1);
    const alert = docs.docs[0].data();
    assert.equal(alert.status, "open");
    assert.equal(alert.authorization, "pending");
    assert.equal(alert.employeeRole, "employee");
    assert.equal(alert.entryId, "e1");
    assert.equal(alert.reason, "outside");
    assert.equal(alert.lastLatitude, 12.97);
    // Nothing counts until the period is closed.
    assert.equal((await firestore.doc("attendance_entries/e1").get()).get("unauthorizedOutsideSeconds"), 0);
  });

  it("refuses reports the server cannot believe", async () => {
    await seed();
    await assert.rejects(report(5), code("invalid-argument")); // shorter than the alert time
    await assert.rejects(report(-5), code("invalid-argument")); // in the future
    await assert.rejects(report(400), code("invalid-argument")); // before check-in
    await assert.rejects(report(20, { reason: "nap" }), code("invalid-argument"));
    await assert.rejects(report(20, { latitude: 12.97, longitude: undefined }), code("invalid-argument"));
    assert.equal((await firestore.collection("location_alerts").get()).size, 0);
  });

  it("needs tracking on and an open session", async () => {
    await seed({ tracking: false });
    await assert.rejects(report(20), code("failed-precondition"));
    await firestore.doc("organization_settings/o1").update({ trackLocationDuringShift: true });
    await firestore.doc("attendance_session_state/emp").delete();
    await assert.rejects(report(20), code("failed-precondition"));
  });

  it("closes an earlier open period the phone never reported returning from", async () => {
    await seed();
    const first = await report(60);
    const second = await report(20);
    assert.notEqual(first.alert.id, second.alert.id);
    const earlier = (await firestore.doc(`location_alerts/${first.alert.id}`).get()).data();
    assert.equal(earlier.status, "closed");
    assert.equal(earlier.endEstimated, true);
    // Ended where the next period began: about 40 minutes.
    assert.ok(Math.abs(earlier.durationSeconds - 40 * 60) < 5);
    assert.equal((await firestore.doc("attendance_entries/e1").get()).get("outsideAlertCount"), 1);
  });
});

describe("returning inside and the unauthorized total", () => {
  it("closes the period and adds it to the attendance entry", async () => {
    await seed();
    const { alert } = await report(40);
    const back = minutesAgo(5);
    const closed = await run(employee, "ReportLocationReturn", { alertId: alert.id, returnedAt: back.toISOString() });
    assert.equal(closed.alert.status, "closed");
    // 40 minutes ago to 5 minutes ago: 35 minutes.
    assert.ok(Math.abs(closed.alert.durationSeconds - 35 * 60) < 5);
    const entry = (await firestore.doc("attendance_entries/e1").get()).data();
    assert.equal(entry.unauthorizedOutsideSeconds, closed.alert.durationSeconds);
    assert.equal(entry.outsideAlertCount, 1);
    const stored = (await firestore.doc(`location_alerts/${alert.id}`).get()).data();
    assert.equal(stored.endEstimated, false);
    // A retry changes nothing.
    const retry = await run(employee, "ReportLocationReturn", { alertId: alert.id, returnedAt: minutesAgo(1).toISOString() });
    assert.equal(retry.alert.durationSeconds, closed.alert.durationSeconds);
  });

  it("marks the end as estimated when the phone could not see it", async () => {
    await seed();
    const { alert } = await report(40);
    await run(employee, "ReportLocationReturn", {
      alertId: alert.id, returnedAt: minutesAgo(20).toISOString(), estimated: true,
    });
    assert.equal((await firestore.doc(`location_alerts/${alert.id}`).get()).get("endEstimated"), true);
    await assert.rejects(
      run(employee, "ReportLocationReturn", { alertId: alert.id, returnedAt: new Date().toISOString(), estimated: "yes" }),
      code("invalid-argument"),
    );
  });

  it("accepts a fake location as a reason for an outside period", async () => {
    await seed();
    const { alert } = await report(20, { reason: "mockedLocation" });
    assert.equal((await firestore.doc(`location_alerts/${alert.id}`).get()).get("reason"), "mockedLocation");
  });

  it("only the employee can close their own alert", async () => {
    await seed();
    const { alert } = await report(20);
    await assert.rejects(
      run({ ...employee, uid: "other" }, "ReportLocationReturn", { alertId: alert.id, returnedAt: new Date().toISOString() }),
      code("not-found"),
    );
  });
});

describe("authorizing an outside period", () => {
  async function closedAlert() {
    await seed();
    const { alert } = await report(40);
    await run(employee, "ReportLocationReturn", { alertId: alert.id, returnedAt: minutesAgo(10).toISOString() });
    return alert.id;
  }
  const totals = async () => {
    const entry = (await firestore.doc("attendance_entries/e1").get()).data();
    return [entry.unauthorizedOutsideSeconds, entry.outsideAlertCount];
  };

  it("takes an authorized period out of the total, and puts it back", async () => {
    const id = await closedAlert();
    const [seconds] = await totals();
    assert.ok(seconds > 0);

    await assert.rejects(run(admin, "ReviewLocationAlert", { id, decision: "authorize" }), code("invalid-argument"));
    const authorized = await run(admin, "ReviewLocationAlert", { id, decision: "authorize", note: "Bank errand for the shop" });
    assert.equal(authorized.alert.authorization, "authorized");
    assert.deepEqual(await totals(), [0, 0]);
    const stored = (await firestore.doc(`location_alerts/${id}`).get()).data();
    assert.equal(stored.reviewedById, "adm");
    assert.equal(stored.reviewNote, "Bank errand for the shop");

    await run(admin, "ReviewLocationAlert", { id, decision: "unauthorize" });
    assert.deepEqual(await totals(), [seconds, 1]);
  });

  it("keeps managers within their scope", async () => {
    const id = await closedAlert();
    // The employee's own manager, for the active branch.
    const ok = await run(manager, "ReviewLocationAlert", {
      id, decision: "authorize", note: "Approved", activeBranchId: "b1",
    });
    assert.equal(ok.alert.authorization, "authorized");
    await assert.rejects(run(otherAdmin, "ReviewLocationAlert", { id, decision: "unauthorize" }), code("not-found"));
    await assert.rejects(run(employee, "ReviewLocationAlert", { id, decision: "unauthorize" }), code("permission-denied"));
    // A branch manager needs the active branch, and it must be this alert's.
    await assert.rejects(
      run(manager, "ReviewLocationAlert", { id, decision: "unauthorize", activeBranchId: "b9" }),
      code("permission-denied"),
    );
  });

  it("does not let a Branch Manager review another manager or themselves", async () => {
    await seed({ entryOver: { employeeId: "bm1", employeeName: "Meera" } });
    await firestore.doc("attendance_session_state/emp").delete();
    await firestore.doc("attendance_session_state/bm1").set({ employeeId: "bm1", activeEntryId: "e1", branchId: "b1" });
    const { alert } = await run(manager, "ReportLocationAlert", {
      outsideSince: minutesAgo(20).toISOString(), reason: "locationOff",
    });
    const stored = (await firestore.doc(`location_alerts/${alert.id}`).get()).data();
    assert.equal(stored.employeeRole, "branchManager");
    assert.equal(stored.reason, "locationOff");
    await assert.rejects(
      run(manager, "ReviewLocationAlert", { id: alert.id, decision: "unauthorize", activeBranchId: "b1" }),
      code("permission-denied"),
    );
    await assert.rejects(
      run(peerManager, "ReviewLocationAlert", { id: alert.id, decision: "unauthorize", activeBranchId: "b1" }),
      code("not-found"),
    );
    // The Org Admin can.
    const ok = await run(admin, "ReviewLocationAlert", { id: alert.id, decision: "unauthorize" });
    assert.equal(ok.alert.authorization, "unauthorized");
  });
});

// Heartbeats are sent about every 10 minutes. A tracking run that began before
// the last heartbeat covers it (no signal is not a gap); a later start leaves a gap.
describe("tracking heartbeats and gaps", () => {
  const watched = (lastTrackedMinutesAgo, over = {}) => ({
    trackingExpected: true,
    lastTrackedAt: stamp(minutesAgo(lastTrackedMinutesAgo)),
    trackingStatus: "inside",
    gapFlagged: false,
    ...over,
  });
  const beat = (vars) => run(employee, "ReportTrackingHeartbeat", { status: "inside", ...vars });
  const entryTotals = async () => {
    const entry = (await firestore.doc("attendance_entries/e1").get()).data();
    return [entry.unauthorizedOutsideSeconds, entry.outsideAlertCount];
  };
  const alerts = async () => (await firestore.collection("location_alerts").get()).docs.map((d) => d.data());

  it("treats a phone that kept tracking without signal as no gap", async () => {
    await seed({ stateOver: watched(120) });
    // This run began at check-in, long before the last heartbeat 2 hours ago.
    const result = await beat({ trackingSince: minutesAgo(179).toISOString() });
    assert.deepEqual(result, { tracking: "on", gap: false });
    assert.equal((await alerts()).length, 0);
    const state = (await firestore.doc("attendance_session_state/emp").get()).data();
    assert.ok(Date.now() - state.lastTrackedAt.toMillis() < 10_000);
    assert.equal(state.trackingStatus, "inside");
  });

  it("records the break between where tracking ended and where it began again", async () => {
    await seed({ stateOver: watched(120) });
    const result = await beat({
      trackingSince: minutesAgo(1).toISOString(),
      previousRunEndedAt: minutesAgo(118).toISOString(),
    });
    assert.deepEqual(result, { tracking: "on", gap: true });
    const [gap] = await alerts();
    assert.equal(gap.kind, "gap");
    assert.equal(gap.reason, "trackingInterrupted");
    assert.equal(gap.status, "closed");
    assert.equal(gap.counted, true);
    assert.equal(gap.employeeRole, "employee");
    assert.ok(Math.abs(gap.durationSeconds - 117 * 60) < 5);
    assert.deepEqual(await entryTotals(), [gap.durationSeconds, 1]);
    // The next heartbeat (same run) finds no new gap and no duplicate.
    const again = await beat({ trackingSince: minutesAgo(1).toISOString() });
    assert.equal(again.gap, false);
    assert.equal((await alerts()).length, 1);
  });

  it("shows the gap without counting it when the organization does not count gaps", async () => {
    await seed({ settingsOver: { countTrackingGapsAsUnauthorized: false }, stateOver: watched(120) });
    await beat({ trackingSince: minutesAgo(1).toISOString(), previousRunEndedAt: minutesAgo(118).toISOString() });
    const [gap] = await alerts();
    assert.equal(gap.counted, false);
    assert.deepEqual(await entryTotals(), [0, 0]);
  });

  it("ignores short breaks, the first heartbeat of a session, and a pause", async () => {
    await seed({ stateOver: watched(10) });
    await beat({ trackingSince: minutesAgo(1).toISOString(), previousRunEndedAt: minutesAgo(9).toISOString() });
    assert.equal((await alerts()).length, 0); // 8 minutes is under the alert time

    await clear();
    // A manager recorded this check-in: the phone has not reported before.
    await seed({ stateOver: watched(120, { trackingExpected: false }) });
    await beat({ trackingSince: minutesAgo(1).toISOString() });
    assert.equal((await alerts()).length, 0);
    assert.equal((await firestore.doc("attendance_session_state/emp").get()).get("trackingExpected"), true);

    await clear();
    await seed({ stateOver: watched(120, { trackingStatus: "paused" }) });
    await beat({ trackingSince: minutesAgo(1).toISOString(), previousRunEndedAt: minutesAgo(118).toISOString() });
    assert.equal((await alerts()).length, 0); // a break or off-site pause is authorized
  });

  it("needs tracking on and an open session", async () => {
    await seed({ tracking: false, stateOver: watched(120) });
    assert.deepEqual(await beat({ trackingSince: minutesAgo(1).toISOString() }), { tracking: "off", gap: false });
    await firestore.doc("attendance_session_state/emp").delete();
    assert.deepEqual(await beat({ trackingSince: minutesAgo(1).toISOString() }), { tracking: "noSession", gap: false });
    await assert.rejects(beat({ status: "dancing", trackingSince: new Date().toISOString() }), code("invalid-argument"));
  });

  it("the sweep opens a gap alert for a quiet phone, and a continuous run voids it", async () => {
    await seed({ stateOver: watched(40) }); // quiet 40 minutes: past the 25-minute silence time
    const swept = await sweepAttendanceSessions(firestore, new Date());
    assert.equal(swept.openedGapAlerts, 1);
    const [open] = await alerts();
    assert.equal(open.kind, "gap");
    assert.equal(open.status, "open");
    assert.equal(open.reason, "trackingInterrupted");
    assert.equal((await firestore.doc("attendance_session_state/emp").get()).get("gapFlagged"), true);
    // Later sweeps do not open another.
    assert.equal((await sweepAttendanceSessions(firestore, new Date())).openedGapAlerts, 0);
    assert.equal((await alerts()).length, 1);

    // The phone was only offline: its run began before the last heartbeat.
    await beat({ trackingSince: minutesAgo(179).toISOString() });
    const [voided] = await alerts();
    assert.equal(voided.status, "voided");
    assert.equal(voided.counted, false);
    assert.deepEqual(await entryTotals(), [0, 0]);
    assert.equal((await firestore.doc("attendance_session_state/emp").get()).get("gapFlagged"), false);
  });

  it("continues scanning when a full page of quiet sessions has tracking disabled", async () => {
    await seed({ stateOver: watched(40) });
    const batch = firestore.batch();
    batch.set(firestore.doc("organization_settings/disabled"), { trackLocationDuringShift: false });
    for (let i = 0; i < 200; i++) {
      batch.set(firestore.doc(`attendance_session_state/disabled-${i}`), {
        organizationId: "disabled",
        activeEntryId: `entry-${i}`,
        trackingExpected: true,
        gapFlagged: false,
        lastTrackedAt: Timestamp.fromDate(minutesAgo(60)),
      });
    }
    await batch.commit();
    assert.equal((await sweepAttendanceSessions(firestore, new Date())).openedGapAlerts, 1);
    assert.equal((await alerts()).length, 1);
  });

  it("a heartbeat after a real gap closes the open gap alert at where tracking resumed", async () => {
    await seed({ stateOver: watched(40) });
    await sweepAttendanceSessions(firestore, new Date());
    const result = await beat({
      trackingSince: minutesAgo(1).toISOString(),
      previousRunEndedAt: minutesAgo(38).toISOString(),
    });
    assert.equal(result.gap, true);
    const docs = await alerts();
    assert.equal(docs.length, 1);
    assert.equal(docs[0].status, "closed");
    assert.equal(docs[0].counted, true);
    assert.ok(Math.abs(docs[0].durationSeconds - 37 * 60) < 5);
    assert.deepEqual(await entryTotals(), [docs[0].durationSeconds, 1]);
  });

  it("the sweep leaves paused, recent, untracked and switched-off sessions alone", async () => {
    await seed({ stateOver: watched(40, { trackingStatus: "paused" }) });
    assert.equal((await sweepAttendanceSessions(firestore, new Date())).openedGapAlerts, 0);
    await clear();
    await seed({ stateOver: watched(20) }); // quiet, but under the silence time
    assert.equal((await sweepAttendanceSessions(firestore, new Date())).openedGapAlerts, 0);
    await clear();
    await seed({ stateOver: watched(40, { trackingExpected: false }) });
    assert.equal((await sweepAttendanceSessions(firestore, new Date())).openedGapAlerts, 0);
    await clear();
    await seed({ tracking: false, stateOver: watched(40) });
    assert.equal((await sweepAttendanceSessions(firestore, new Date())).openedGapAlerts, 0);
    assert.equal((await alerts()).length, 0);
  });

  it("an open gap alert at check-out ends there, counted per the organization's setting", async () => {
    await seed({ stateOver: watched(40) });
    await sweepAttendanceSessions(firestore, new Date());
    const counted = await firestore.runTransaction(async (tx) =>
      planAlertClosures(await loadEntryAlerts(firestore, tx, "e1"), new Date(), true));
    assert.equal(counted.updates.length, 1);
    assert.equal(counted.updates[0].data.counted, true);
    assert.ok(Math.abs(counted.totals.unauthorizedOutsideSeconds - 40 * 60) < 5);
    const notCounted = await firestore.runTransaction(async (tx) =>
      planAlertClosures(await loadEntryAlerts(firestore, tx, "e1"), new Date(), false));
    assert.equal(notCounted.totals.unauthorizedOutsideSeconds, 0);
  });
});

describe("check-out with an alert still open", () => {
  it("plans closing it at check-out as estimated and totals it", async () => {
    await seed();
    const { alert } = await report(30);
    const endAt = new Date();
    const plan = await firestore.runTransaction(async (tx) =>
      planAlertClosures(await loadEntryAlerts(firestore, tx, "e1"), endAt));
    assert.equal(plan.updates.length, 1);
    assert.equal(plan.updates[0].ref.id, alert.id);
    assert.equal(plan.updates[0].data.endEstimated, true);
    assert.ok(Math.abs(plan.totals.unauthorizedOutsideSeconds - 30 * 60) < 5);
    assert.equal(plan.totals.outsideAlertCount, 1);
  });
});

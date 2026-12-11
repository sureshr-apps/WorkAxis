// Emulator tests for the server-side attendance session handling (admin SDK,
// rules do not apply). Run with the Firestore emulator:
//   firebase emulators:exec --only firestore "npm --prefix functions run test:rules"
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { after, beforeEach, describe, it } from "node:test";
import { deleteApp, initializeApp } from "firebase-admin/app";
import { Timestamp, getFirestore } from "firebase-admin/firestore";

const require = createRequire(import.meta.url);
const { sweepAttendanceSessions } = require("../lib/attendance/sessionSweep.js");
const { extendDeadlinesForOvertime } = require("../lib/attendance/overtimeDeadlines.js");
const { recomputeDayOvertime } = require("../lib/attendance/attendanceStore.js");

const PROJECT = "workaxis-sessions-test";
const app = initializeApp({ projectId: PROJECT }, "attendance-sessions-test");
const firestore = getFirestore(app);
const ist = (local) => new Date(`${local}+05:30`);
const stamp = (local) => Timestamp.fromDate(ist(local));

async function clear() {
  const host = process.env.FIRESTORE_EMULATOR_HOST;
  assert.ok(host, "FIRESTORE_EMULATOR_HOST must be set (run under emulators:exec)");
  await fetch(`http://${host}/emulator/v1/projects/${PROJECT}/databases/(default)/documents`, {
    method: "DELETE",
  });
}

/** A Monday 9 PM to Tuesday 5 AM night session, still open. */
async function seedOpenNightShift() {
  await firestore.doc("attendance_entries/night").set({
    organizationId: "o1",
    branchId: "b1",
    employeeId: "emp",
    workDateString: "2026-11-23",
    status: "present",
    reviewStatus: "none",
    checkInAt: stamp("2026-11-23T21:00:00"),
    breaks: [],
    open: true,
    scheduledHours: 8,
    checkoutStatus: "none",
    overtimeStatus: "none",
    checkoutOverdueAt: stamp("2026-11-24T09:00:00"),
    sessionExpiresAt: stamp("2026-11-24T13:00:00"),
  });
  await firestore.doc("attendance_session_state/emp").set({
    employeeId: "emp",
    organizationId: "o1",
    branchId: "b1",
    activeEntryId: "night",
    workDateString: "2026-11-23",
    checkInAt: stamp("2026-11-23T21:00:00"),
    checkoutOverdueAt: stamp("2026-11-24T09:00:00"),
    overdueFlagged: false,
    sessionExpiresAt: stamp("2026-11-24T13:00:00"),
    limitFlagged: false,
  });
}

beforeEach(clear);
after(async () => deleteApp(app));

function beforeNextTransaction(update) {
  let first = true;
  return {
    doc: firestore.doc.bind(firestore),
    collection: firestore.collection.bind(firestore),
    getAll: firestore.getAll.bind(firestore),
    async runTransaction(work) {
      if (first) {
        first = false;
        await update();
      }
      return firestore.runTransaction(work);
    },
  };
}

describe("attendance session sweep", () => {
  it("rechecks a reminder and overdue deadline after another worker extends the session", async () => {
    await seedOpenNightShift();
    const state = firestore.doc("attendance_session_state/emp");
    await state.update({ checkoutReminderAt: stamp("2026-11-24T08:00:00"), reminderSent: false });
    const wrapped = beforeNextTransaction(() => state.update({
      checkoutReminderAt: stamp("2026-11-24T10:00:00"),
      checkoutOverdueAt: stamp("2026-11-24T11:00:00"),
    }));
    const result = await sweepAttendanceSessions(wrapped, ist("2026-11-24T09:05:00"));
    assert.equal(result.sentReminders, 0);
    assert.equal(result.flaggedOverdue, 0);
    assert.equal((await state.get()).get("reminderSent"), false);
  });

  it("discards an overdue candidate when a newer session replaces the queried session", async () => {
    await seedOpenNightShift();
    const state = firestore.doc("attendance_session_state/emp");
    const wrapped = beforeNextTransaction(() => state.update({ activeEntryId: "replacement" }));
    const result = await sweepAttendanceSessions(wrapped, ist("2026-11-24T09:05:00"));
    assert.equal(result.flaggedOverdue, 0);
    assert.equal((await state.get()).get("overdueFlagged"), false);
  });

  it("does not shorten a newer overtime extension", async () => {
    await seedOpenNightShift();
    const entry = firestore.doc("attendance_entries/night");
    await entry.update({ scheduledEndAt: stamp("2026-11-24T05:00:00") });
    const wrapped = beforeNextTransaction(() => entry.update({ scheduledEndAt: stamp("2026-11-24T08:00:00") }));
    const moved = await extendDeadlinesForOvertime(wrapped, ist("2026-11-24T09:05:00"), async () => [{
      id: "earlier",
      startAt: ist("2026-11-24T05:00:00"),
      endAt: ist("2026-11-24T07:00:00"),
    }]);
    assert.equal(moved, 0);
    assert.ok((await entry.get()).get("scheduledEndAt").isEqual(stamp("2026-11-24T08:00:00")));
  });

  it("does nothing while the shift is still within its allowance", async () => {
    await seedOpenNightShift();
    const result = await sweepAttendanceSessions(firestore, ist("2026-11-24T08:59:00"));
    assert.deepEqual(result, { flaggedOverdue: 0, flaggedLimit: 0, openedGapAlerts: 0, sentReminders: 0 });
    assert.equal((await firestore.doc("attendance_entries/night").get()).get("checkoutStatus"), "none");
  });

  it("flags an overdue check-out but keeps the session open", async () => {
    await seedOpenNightShift();
    const result = await sweepAttendanceSessions(firestore, ist("2026-11-24T09:05:00"));
    assert.deepEqual(result, { flaggedOverdue: 1, flaggedLimit: 0, openedGapAlerts: 0, sentReminders: 0 });
    const entry = (await firestore.doc("attendance_entries/night").get()).data();
    assert.equal(entry.checkoutStatus, "overdue");
    assert.equal(entry.reviewStatus, "needsReview");
    assert.equal(entry.open, true);
    const state = await firestore.doc("attendance_session_state/emp").get();
    assert.equal(state.get("overdueFlagged"), true);
    // A second run does not flag it again.
    const again = await sweepAttendanceSessions(firestore, ist("2026-11-24T09:20:00"));
    assert.equal(again.flaggedOverdue, 0);
  });

  it("flags a session past the limit but keeps it open for the employee to close", async () => {
    await seedOpenNightShift();
    const result = await sweepAttendanceSessions(firestore, ist("2026-11-24T13:01:00"));
    assert.equal(result.flaggedLimit, 1);
    const entry = (await firestore.doc("attendance_entries/night").get()).data();
    assert.equal(entry.checkOutAt, undefined);
    assert.equal(entry.open, true);
    assert.equal(entry.sessionClosure, undefined);
    assert.equal(entry.status, "incomplete");
    assert.equal(entry.checkoutStatus, "limitExceeded");
    assert.equal(entry.reviewStatus, "needsReview");
    // The session stays open: the employee still sees only Check Out.
    const state = await firestore.doc("attendance_session_state/emp").get();
    assert.equal(state.exists, true);
    assert.equal(state.get("limitFlagged"), true);
    // Later runs neither flag it again nor mark it merely overdue.
    const again = await sweepAttendanceSessions(firestore, ist("2026-11-24T14:00:00"));
    assert.deepEqual(again, { flaggedOverdue: 0, flaggedLimit: 0, openedGapAlerts: 0, sentReminders: 0 });
    assert.equal((await firestore.doc("attendance_entries/night").get()).get("checkoutStatus"), "limitExceeded");
  });
});

describe("day overtime recompute", () => {
  const window = (id, from, to) => ({ id, startAt: ist(from), endAt: ist(to) });
  const longDay = () => firestore.doc("attendance_entries/long").set({
    organizationId: "o1", employeeId: "emp", workDateString: "2026-11-23",
    checkInAt: stamp("2026-11-23T06:00:00"),
    breaks: [], scheduledHours: 8, overtimeStatus: "none", potentialOvertimeHours: 0,
  });
  const close = (windows, at = "2026-11-23T20:00:00") => firestore.runTransaction((tx) =>
    recomputeDayOvertime(firestore, tx, "emp", "o1", "2026-11-23", windows, {
      id: "long",
      checkOutAt: ist(at),
      extra: { checkOutAt: stamp(at), open: false },
    }));

  it("counts only the time worked inside an accepted window as overtime", async () => {
    await longDay();
    // 6 AM to 8 PM: 14 hours worked, 6 beyond the 8 scheduled. The window 6-9 PM
    // holds 2 hours of it; the other 4 hours are extra time and unpaid.
    const result = await close([window("w1", "2026-11-23T18:00:00", "2026-11-23T21:00:00")]);
    assert.deepEqual(result, { potentialOvertimeHours: 6, overtimeStatus: "approved", approvedOvertimeHours: 2 });
    const entry = (await firestore.doc("attendance_entries/long").get()).data();
    assert.equal(entry.overtimeStatus, "approved");
    assert.equal(entry.approvedOvertimeHours, 2);
    assert.equal(entry.potentialOvertimeHours, 6);
    assert.deepEqual(entry.overtimeRequestIds, ["w1"]);
    assert.equal(entry.open, false);
  });

  it("pays nothing without an accepted window", async () => {
    await longDay();
    const result = await close([]);
    assert.deepEqual(result, { potentialOvertimeHours: 6, overtimeStatus: "none", approvedOvertimeHours: null });
    const entry = (await firestore.doc("attendance_entries/long").get()).data();
    assert.equal(entry.approvedOvertimeHours, undefined);
    assert.equal(entry.overtimeRequestIds, undefined);
  });

  it("recomputing is idempotent and follows a corrected check-out", async () => {
    await longDay();
    const windows = [window("w1", "2026-11-23T18:00:00", "2026-11-23T21:00:00")];
    await close(windows);
    await close(windows);
    assert.equal((await firestore.doc("attendance_entries/long").get()).get("approvedOvertimeHours"), 2);
    // Corrected to 6:30 PM: only half an hour of the window was worked.
    const result = await close(windows, "2026-11-23T18:30:00");
    assert.equal(result.approvedOvertimeHours, 0.5);
  });

  it("measures each session against the windows, leaving breaks out", async () => {
    await firestore.doc("attendance_entries/first").set({
      organizationId: "o1", employeeId: "emp", workDateString: "2026-11-23",
      checkInAt: stamp("2026-11-23T09:00:00"), checkOutAt: stamp("2026-11-23T19:00:00"),
      breaks: [{ startAt: stamp("2026-11-23T18:00:00"), endAt: stamp("2026-11-23T18:30:00") }],
      scheduledHours: 8, overtimeStatus: "none", potentialOvertimeHours: 0,
    });
    await firestore.doc("attendance_entries/second").set({
      organizationId: "o1", employeeId: "emp", workDateString: "2026-11-23",
      checkInAt: stamp("2026-11-23T19:30:00"),
      breaks: [], scheduledHours: 8, overtimeStatus: "none", potentialOvertimeHours: 0,
    });
    await firestore.runTransaction((tx) => recomputeDayOvertime(
      firestore, tx, "emp", "o1", "2026-11-23",
      [window("w1", "2026-11-23T17:00:00", "2026-11-23T21:00:00")],
      { id: "second", checkOutAt: ist("2026-11-23T20:30:00"), extra: { checkOutAt: stamp("2026-11-23T20:30:00"), open: false } },
    ));
    // First session: 5-7 PM less the half-hour break = 1.5 h; second: 7:30-8:30 PM = 1 h.
    assert.equal((await firestore.doc("attendance_entries/first").get()).get("approvedOvertimeHours"), 1.5);
    assert.equal((await firestore.doc("attendance_entries/second").get()).get("approvedOvertimeHours"), 1);
  });

  it("withdraws overtime when a corrected check-out leaves the window", async () => {
    await firestore.doc("attendance_entries/first").set({
      organizationId: "o1", employeeId: "emp", workDateString: "2026-11-23",
      checkInAt: stamp("2026-11-23T16:00:00"), checkOutAt: stamp("2026-11-23T19:00:00"),
      breaks: [], scheduledHours: 8, overtimeStatus: "approved", approvedOvertimeHours: 1,
      potentialOvertimeHours: 0,
    });
    await firestore.runTransaction((tx) => recomputeDayOvertime(
      firestore, tx, "emp", "o1", "2026-11-23",
      [window("w1", "2026-11-23T18:00:00", "2026-11-23T19:00:00")],
      { id: "first", checkOutAt: ist("2026-11-23T17:00:00"), extra: { checkOutAt: stamp("2026-11-23T17:00:00") } },
    ));
    const after = (await firestore.doc("attendance_entries/first").get()).data();
    assert.equal(after.overtimeStatus, "none");
    assert.equal(after.approvedOvertimeHours, undefined);
  });
});

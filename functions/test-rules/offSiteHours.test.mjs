// Emulator tests for finishing off-site work without returning (admin SDK).
//   firebase emulators:exec --only firestore "npm --prefix functions run test:rules"
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { after, beforeEach, describe, it } from "node:test";
import { deleteApp, initializeApp } from "firebase-admin/app";
import { Timestamp, getFirestore } from "firebase-admin/firestore";

const require = createRequire(import.meta.url);
const { FakeDb } = require("../lib/test/fakeDb.js");
const { recordOffSiteHours, requireCheckedOutSession } = require("../lib/attendance/offSiteHours.js");

const PROJECT = "workaxis-offsite-test";
const app = initializeApp({ projectId: PROJECT }, "off-site-hours-test");
const firestore = getFirestore(app);
const ist = (local) => new Date(`${local}+05:30`);
const stamp = (local) => Timestamp.fromDate(ist(local));
const NOW = ist("2026-11-24T14:00:00");

async function clear() {
  const host = process.env.FIRESTORE_EMULATOR_HOST;
  assert.ok(host, "FIRESTORE_EMULATOR_HOST must be set (run under emulators:exec)");
  await fetch(`http://${host}/emulator/v1/projects/${PROJECT}/databases/(default)/documents`, {
    method: "DELETE",
  });
}

/** A 6 AM to 2 PM day shift worked until 1:30 PM (7.5 hours). */
async function seedCheckedOutSession(over = {}) {
  await firestore.doc("attendance_entries/day").set({
    organizationId: "o1", branchId: "b1", employeeId: "emp", employeeName: "Eve",
    workDateString: "2026-11-24", status: "present", reviewStatus: "none",
    checkInAt: stamp("2026-11-24T06:00:00"), checkOutAt: stamp("2026-11-24T13:30:00"),
    breaks: [], scheduledHours: 8, scheduledStartAt: stamp("2026-11-24T06:00:00"),
    scheduledEndAt: stamp("2026-11-24T14:00:00"), overtimeStatus: "none", potentialOvertimeHours: 0,
    ...over,
  });
}

const assignmentRow = (over = {}) => ({
  id: "as1", organizationId: "o1", branchId: "b1", employeeUid: "emp", employeeName: "Eve",
  sourceEntryId: "day", attendanceEntryId: null,
  startedAt: ist("2026-11-24T13:35:00").toISOString(),
  finishedAt: ist("2026-11-24T14:35:00").toISOString(),
  ...over,
});

beforeEach(clear);
after(async () => deleteApp(app));

describe("starting a flagged off-site assignment", () => {
  it("needs the employee to have checked out at that branch", async () => {
    await assert.rejects(requireCheckedOutSession(firestore, "emp", "o1", "b1", NOW), /Check out at your workplace/);
    await seedCheckedOutSession();
    const found = await requireCheckedOutSession(firestore, "emp", "o1", "b1", NOW);
    assert.equal(found.id, "day");
    // A session at another branch does not count.
    await assert.rejects(requireCheckedOutSession(firestore, "emp", "o1", "b2", NOW), /Check out at your workplace/);
  });

  it("is refused while a session is open or only missing a check-out", async () => {
    await seedCheckedOutSession();
    await firestore.doc("attendance_session_state/emp").set({ activeEntryId: "x" });
    await assert.rejects(requireCheckedOutSession(firestore, "emp", "o1", "b1", NOW), /Check out at your workplace/);
    await firestore.doc("attendance_session_state/emp").delete();
    await firestore.doc("attendance_entries/day").update({ checkOutAt: null });
    await assert.rejects(requireCheckedOutSession(firestore, "emp", "o1", "b1", NOW), /Check out at your workplace/);
  });
});

describe("off-site working hours", () => {
  it("adds the hours to attendance once, with time beyond the schedule as unpaid extra time", async () => {
    await seedCheckedOutSession();
    const db = new FakeDb()
      .whenCall((c) => /from off_site_work_assignment a/i.test(c.sql) ? [assignmentRow()] : undefined);

    // 7.5 h worked at the branch + 1 h off-site (1:35 to 2:35 PM) = 8.5 h: 0.5 h overtime.
    assert.equal(await recordOffSiteHours(db, firestore, "as1"), "offsite_as1");
    const entry = (await firestore.doc("attendance_entries/offsite_as1").get()).data();
    assert.equal(entry.source, "off-site-work");
    assert.equal(entry.workDateString, "2026-11-24");
    assert.equal(entry.open, false);
    assert.equal(entry.checkInAt.toMillis(), ist("2026-11-24T13:35:00").getTime());
    assert.equal(entry.checkOutAt.toMillis(), ist("2026-11-24T14:35:00").getTime());
    assert.equal(entry.potentialOvertimeHours, 0.5);
    assert.equal(entry.overtimeStatus, "none");
    assert.equal(entry.scheduledHours, 8);
    const marked = db.calls.find((c) => /update off_site_work_assignment set attendance_entry_id/i.test(c.sql));
    assert.deepEqual(marked.params, ["as1", "offsite_as1"]);

    // Running it again (a retry) neither duplicates nor changes the entry.
    await recordOffSiteHours(db, firestore, "as1");
    const all = await firestore.collection("attendance_entries").where("employeeId", "==", "emp").get();
    assert.equal(all.size, 2);
    assert.equal((await firestore.doc("attendance_entries/offsite_as1").get()).get("potentialOvertimeHours"), 0.5);
  });

  it("keeps an already recorded entry and skips unfinished or unflagged assignments", async () => {
    await seedCheckedOutSession();
    const recorded = new FakeDb()
      .whenCall((c) => /from off_site_work_assignment a/i.test(c.sql)
        ? [assignmentRow({ attendanceEntryId: "offsite_as1" })] : undefined);
    assert.equal(await recordOffSiteHours(recorded, firestore, "as1"), "offsite_as1");
    assert.equal((await firestore.doc("attendance_entries/offsite_as1").get()).exists, false);

    // The query only returns finished, flagged assignments.
    assert.equal(await recordOffSiteHours(new FakeDb(), firestore, "as1"), null);
  });

  it("falls back to the start date when the source session is gone", async () => {
    const db = new FakeDb()
      .whenCall((c) => /from off_site_work_assignment a/i.test(c.sql)
        ? [assignmentRow({ sourceEntryId: "deleted" })] : undefined);
    await recordOffSiteHours(db, firestore, "as1");
    const entry = (await firestore.doc("attendance_entries/offsite_as1").get()).data();
    assert.equal(entry.workDateString, "2026-11-24");
    // No schedule known: no overtime is worked out.
    assert.equal(entry.potentialOvertimeHours, 0);
    assert.equal(entry.overtimeStatus, "none");
  });
});

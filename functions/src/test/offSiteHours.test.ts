import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { Timestamp, type Firestore } from "firebase-admin/firestore";
import type { Actor } from "../auth/roles";
import {
  assertNoActiveOffSiteShift,
  healOffSiteHours,
  hoursBetween,
  latestCheckedOutEntry,
  offSiteEntryData,
} from "../attendance/offSiteHours";
import { runOperation } from "../data/dispatch";
import { operations } from "../data/registry";
import { FakeDb } from "./fakeDb";

const ist = (local: string) => new Date(`${local}+05:30`);
const stamp = (local: string) => Timestamp.fromDate(ist(local));
const code = (expected: string) => (e: unknown) => (e as { code?: string }).code === expected;

const employee: Actor = { uid: "e1", role: "employee", organizationId: "o1", branchIds: ["b1"] };
const admin: Actor = { uid: "a1", role: "orgAdmin", organizationId: "o1", branchIds: [] };

function run(db: FakeDb, actor: Actor, op: string, vars: Record<string, unknown> = {}) {
  return runOperation(
    operations,
    { db, actor, requireEmployeeAssetAcknowledgement: async () => false },
    { op, vars },
  );
}

describe("off-site hours", () => {
  it("backs off an unrecoverable row so it cannot occupy every repair batch", async () => {
    const db = new FakeDb().when("attendance_retry_at <= now()", [{ id: "missing-source" }]);
    assert.equal(await healOffSiteHours(db, {} as Firestore), 0);
    const retry = db.calls.find((call) => call.sql.includes("attendance_retry_count + 1"));
    assert.deepEqual(retry?.params, ["missing-source"]);
    assert.match(retry!.sql, /power\(2/);
    assert.match(retry!.sql, /attendance_entry_id IS NULL/);
  });
  it("finds the session the employee just checked out of at that branch", () => {
    const entries = [
      { id: "old", data: { organizationId: "o1", branchId: "b1", checkOutAt: stamp("2026-11-23T14:00:00") } },
      { id: "latest", data: { organizationId: "o1", branchId: "b1", checkOutAt: stamp("2026-11-24T13:30:00") } },
      { id: "elsewhere", data: { organizationId: "o1", branchId: "b2", checkOutAt: stamp("2026-11-24T13:45:00") } },
      { id: "open", data: { organizationId: "o1", branchId: "b1" } },
      { id: "other-org", data: { organizationId: "o2", branchId: "b1", checkOutAt: stamp("2026-11-24T13:50:00") } },
    ];
    assert.equal(latestCheckedOutEntry(entries, "o1", "b1")?.id, "latest");
    assert.equal(latestCheckedOutEntry(entries, "o1", "b9"), null);
    assert.equal(latestCheckedOutEntry([], "o1", "b1"), null);
  });

  it("counts hours from start to finish, two decimals", () => {
    assert.equal(hoursBetween(ist("2026-11-24T13:35:00"), ist("2026-11-24T14:35:00")), 1);
    assert.equal(hoursBetween(ist("2026-11-24T13:35:00"), ist("2026-11-24T14:05:00")), 0.5);
    assert.equal(hoursBetween(ist("2026-11-24T15:00:00"), ist("2026-11-24T14:00:00")), 0);
  });

  it("builds a closed entry on the checked-out session's shift date and schedule", () => {
    const entry = offSiteEntryData({
      assignmentId: "as1",
      organizationId: "o1",
      branchId: "b1",
      employeeUid: "e1",
      employeeName: "Eve",
      startedAt: ist("2026-11-24T13:35:00"),
      finishedAt: ist("2026-11-24T14:35:00"),
      source: {
        workDateString: "2026-11-23", // a night shift that started the day before
        scheduledStartAt: stamp("2026-11-23T21:00:00"),
        scheduledEndAt: stamp("2026-11-24T05:00:00"),
        scheduledHours: 8,
      },
    });
    assert.equal(entry.id, "offsite_as1");
    assert.equal(entry.data.workDateString, "2026-11-23");
    assert.equal(entry.data.source, "off-site-work");
    assert.equal(entry.data.offSiteAssignmentId, "as1");
    assert.equal(entry.data.open, false);
    assert.equal(entry.data.status, "present");
    assert.equal(entry.data.scheduledHours, 8);
    assert.equal(entry.data.checkInAt.toMillis(), ist("2026-11-24T13:35:00").getTime());
    assert.equal(entry.data.checkOutAt.toMillis(), ist("2026-11-24T14:35:00").getTime());
    // Without a source session the start's calendar date is used.
    const bare = offSiteEntryData({
      assignmentId: "as2", organizationId: "o1", branchId: "b1", employeeUid: "e1", employeeName: "Eve",
      startedAt: ist("2026-11-24T13:35:00"), finishedAt: ist("2026-11-24T14:35:00"), source: null,
    });
    assert.equal(bare.data.workDateString, "2026-11-24");
    assert.equal(bare.data.scheduledHours, null);
  });

  it("refuses a check-in while a flagged assignment is being worked", async () => {
    const busy = new FakeDb().when("from off_site_work_assignment", [{ employeeUid: "e1" }]);
    await assert.rejects(
      assertNoActiveOffSiteShift(busy, ["e1"], "Finish your off-site assignment."),
      code("failed-precondition"),
    );
    await assert.rejects(
      assertNoActiveOffSiteShift(busy, ["e1"], "Some are off-site.", true),
      code("already-exists"),
    );
    await assertNoActiveOffSiteShift(new FakeDb(), ["e1"], "x");
    await assertNoActiveOffSiteShift(busy, [], "x");
  });
});

describe("off-site assignments that finish without returning", () => {
  const vars = {
    branchId: "b1", employeeMemberId: "m1", title: "Deliver stock", destination: "Customer site",
  };
  const createDb = () => new FakeDb()
    .when("from branch where id", [{ id: "b1", organizationId: "o1" }])
    .when("from branch", [{ id: "b1", name: "Main" }])
    .when("from organization_member m", [{ id: "m1", uid: "e1", fullName: "Eve" }])
    .whenCall((c) => /from organization_member\s+where auth_uid/i.test(c.sql)
      ? [{ id: "a1", fullName: "Ann" }]
      : undefined)
    .when("insert into off_site_work_assignment", [{ id: "as1" }])
    .when("from off_site_work_assignment a", [{ id: "as1", finishWithoutReturn: true }]);

  it("stores the flag, defaulting to false", async () => {
    const flagged = createDb();
    await run(flagged, admin, "CreateOffSiteWorkAssignment", { ...vars, finishWithoutReturn: true });
    const insert = flagged.calls.find((c) => /insert into off_site_work_assignment/i.test(c.sql))!;
    assert.match(insert.sql, /finish_without_return/);
    assert.ok(insert.params.includes(true));

    const plain = createDb();
    await run(plain, admin, "CreateOffSiteWorkAssignment", vars);
    const plainInsert = plain.calls.find((c) => /insert into off_site_work_assignment/i.test(c.sql))!;
    assert.ok(plainInsert.params.includes(false));
  });

  it("rejects a flag that is not true or false", async () => {
    await assert.rejects(
      run(createDb(), admin, "CreateOffSiteWorkAssignment", { ...vars, finishWithoutReturn: "yes" }),
      code("invalid-argument"),
    );
  });

  it("needs no return to the branch", async () => {
    const db = new FakeDb().when("from off_site_work_assignment where id", [{
      id: "as1", organizationId: "o1", branchId: "b1", employeeUid: "e1",
      requiredEvidenceDescription: null, status: "completed", finishWithoutReturn: true,
    }]);
    await assert.rejects(
      run(db, employee, "RecordOffSiteWorkMilestone", {
        id: "as1", eventType: "returned_to_branch", latitude: 12.9, longitude: 77.6, accuracyMeters: 10,
      }),
      /no return to the branch is needed/,
    );
    assert.ok(!db.calls.some((c) => /insert into off_site_work_event/i.test(c.sql)));
  });
});

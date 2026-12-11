import assert from "node:assert/strict";
import { test } from "node:test";
import type { Actor } from "../auth/roles";
import { runOperation } from "../data/dispatch";
import { operations } from "../data/registry";
import { FakeDb } from "./fakeDb";

const orgAdmin: Actor = {
  uid: "admin-1",
  role: "orgAdmin",
  organizationId: "org-1",
  branchIds: [],
};

const branchManager: Actor = {
  uid: "manager-1",
  role: "branchManager",
  organizationId: "org-1",
  branchIds: ["branch-1"],
};

function run(db: FakeDb, actor: Actor, op: string, vars: Record<string, unknown>) {
  return runOperation(
    operations,
    { db, actor, requireEmployeeAssetAcknowledgement: async () => false },
    { op, vars },
  );
}

test("organization dashboard counts only employees scheduled today", async () => {
  const db = new FakeDb().when("from employee_schedule_history h", [
    { _count: "8" },
  ]);

  const result = (await run(db, orgAdmin, "GetOrganizationDashboardCounts", {
    orgId: "org-1",
  })) as { scheduledEmployeeCount: { _count: number }[] };

  const scheduleQuery = db.calls.find((call) =>
    call.sql.toLowerCase().includes("from employee_schedule_history h"),
  );
  assert.ok(scheduleQuery);
  assert.match(scheduleQuery.sql, /Asia\/Kolkata/);
  assert.match(scheduleQuery.sql, /effective_from <= d\.today/);
  assert.match(scheduleQuery.sql, /effective_to > d\.today/);
  assert.match(scheduleQuery.sql, /weekly_days_off/);
  assert.deepEqual(scheduleQuery.params, ["org-1"]);
  assert.deepEqual(result.scheduledEmployeeCount, [{ _count: 8 }]);
});

test("branch dashboard counts scheduled employees only in that branch", async () => {
  const db = new FakeDb()
    .when("from branch where", [{ id: "branch-1", organizationId: "org-1" }])
    .when("from employee_schedule_history h", [{ _count: "3" }]);

  const result = (await run(db, branchManager, "GetBranchStats", {
    branchId: "branch-1",
  })) as { scheduledMemberCount: { _count: number }[] };

  const scheduleQuery = db.calls.find((call) =>
    call.sql.toLowerCase().includes("from employee_schedule_history h"),
  );
  assert.ok(scheduleQuery);
  assert.match(scheduleQuery.sql, /a\.branch_id = \$1/);
  assert.match(scheduleQuery.sql, /weekly_days_off/);
  assert.deepEqual(scheduleQuery.params, ["branch-1"]);
  assert.deepEqual(result.scheduledMemberCount, [{ _count: 3 }]);
});

test("branch report omits staffing SQL and branch dashboard omits return reasons", async () => {
  const db = new FakeDb().when("from branch where", [{ id: "branch-1", organizationId: "org-1" }]);
  await run(db, branchManager, "GetBranchStats", { branchId: "branch-1", view: "returns" });
  assert.ok(db.calls.some((call) => call.sql.includes("GROUP BY GROUPING SETS")));
  assert.ok(db.calls.every((call) => !call.sql.includes("user_branch_assignment")));
  db.calls.length = 0;
  await run(db, branchManager, "GetBranchStats", { branchId: "branch-1", view: "dashboard" });
  assert.ok(db.calls.some((call) => call.sql.includes("user_branch_assignment")));
  assert.ok(db.calls.every((call) => !call.sql.includes("return_reason")));
});

test("organization returns report reads one aggregate and preserves both response lists", async () => {
  const db = new FakeDb().when("GROUP BY GROUPING SETS", [
    { branchId: "branch-1", status: "approved", _count: 2, _value: 24, byReason: false },
    { returnReason: "damaged", _count: 2, _value: 24, byReason: true },
  ]);
  const result = await run(db, orgAdmin, "GetReturnCountsByBranch", {
    orgId: "org-1", from: "2026-11-01T00:00:00Z", to: "2026-12-01T00:00:00Z",
  });
  assert.equal(db.calls.length, 1);
  assert.deepEqual(db.calls[0].params, ["org-1", "2026-11-01T00:00:00.000Z", "2026-12-01T00:00:00.000Z"]);
  assert.deepEqual(result, {
    returnRecords: [{ branchId: "branch-1", status: "approved", _count: 2 }],
    returnsByReason: [{ returnReason: "damaged", _count: 2, _value: 24 }],
  });
});

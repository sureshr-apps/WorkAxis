import assert from "node:assert/strict";
import { describe, it } from "node:test";
import type { Actor } from "../auth/roles";
import { membersForView, payrollMembers } from "../data/ops/payroll";
import { FakeDb } from "./fakeDb";

const admin: Actor = { uid: "a1", role: "orgAdmin", organizationId: "o1", branchIds: [] };
const manager: Actor = { uid: "m1", role: "branchManager", organizationId: "o1", branchIds: ["b1"] };
const employee: Actor = { uid: "e1", role: "employee", organizationId: "o1", branchIds: ["b1"] };
const members = [
  { id: "admin", authUid: "a1", role: "orgAdmin" },
  { id: "mgr", authUid: "m1", role: "branchManager" },
  { id: "mgr2", authUid: "m2", role: "branchManager" },
  { id: "emp", authUid: "e1", role: "employee" },
];
const ids = (rows: readonly { id: string }[]) => rows.map((row) => row.id);
const deniedError = (e: { code?: string }) => e.code === "permission-denied";

describe("payslip views", () => {
  it("filters the targeted payslip in SQL and scopes a manager to the active branch", async () => {
    const db = new FakeDb().when("from branch where", [{ id: "b1", name: "Outlet" }]);
    await payrollMembers(db, manager, "employee", { activeBranchId: "b1" }, "emp");
    assert.deepEqual(db.calls.at(-1)?.params, ["o1", "b1", "emp"]);
    assert.match(db.calls.at(-1)!.sql, /a.branch_id = \$2/);
    assert.match(db.calls.at(-1)!.sql, /m.id = \$3/);
    await assert.rejects(payrollMembers(db, manager, "employee", { activeBranchId: "other" }, "emp"), deniedError);
    await payrollMembers(db, admin, "self", {});
    assert.deepEqual(db.calls.at(-1)?.params, ["o1", "a1"]);
    assert.match(db.calls.at(-1)!.sql, /m.auth_uid = \$2/);
  });
  it("lets an Org Admin open a Branch Manager's payslip as well as an employee's", () => {
    assert.deepEqual(ids(membersForView(admin, "employee", members, "mgr")), ["mgr"]);
    assert.deepEqual(ids(membersForView(admin, "employee", members, "emp")), ["emp"]);
    // Never another Org Admin through the employee view.
    assert.throws(() => membersForView(admin, "employee", members, "admin"), deniedError);
  });

  it("keeps a Branch Manager to employees, never another manager", () => {
    assert.deepEqual(ids(membersForView(manager, "employee", members, "emp")), ["emp"]);
    assert.throws(() => membersForView(manager, "employee", members, "mgr2"), deniedError);
    assert.throws(() => membersForView(employee, "employee", members, "emp"), deniedError);
  });

  it("includes Branch Managers in the organization summary but not the branch summary", () => {
    assert.deepEqual(ids(membersForView(admin, "organizationSummary", members)), ["mgr", "mgr2", "emp"]);
    assert.deepEqual(ids(membersForView(manager, "branchSummary", members)), ["emp"]);
    assert.throws(() => membersForView(manager, "organizationSummary", members), deniedError);
    assert.throws(() => membersForView(admin, "branchSummary", members), deniedError);
  });

  it("returns only the caller for their own payslip", () => {
    assert.deepEqual(ids(membersForView(manager, "self", members)), ["mgr"]);
  });
});

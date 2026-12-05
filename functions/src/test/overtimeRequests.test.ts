import assert from "node:assert/strict";
import { describe, it } from "node:test";
import type { Actor } from "../auth/roles";
import { runOperation } from "../data/dispatch";
import { operations } from "../data/registry";
import type { PushMessage } from "../notifications/messages";
import type { Notifier } from "../notifications/push";
import type { Recipient } from "../notifications/recipients";
import { FakeDb } from "./fakeDb";

const code = (expected: string) => (e: unknown) => (e as { code?: string }).code === expected;

const employee: Actor = { uid: "emp", role: "employee", organizationId: "o1", branchIds: ["b1"] };
const manager: Actor = { uid: "bm1", role: "branchManager", organizationId: "o1", branchIds: ["b1"] };
const admin: Actor = { uid: "adm", role: "orgAdmin", organizationId: "o1", branchIds: [] };

/** A window two days ahead, 6-8 PM India time, in ISO form. */
function window(startHour = 18, endHour = 20, daysAhead = 2) {
  const day = new Date(Date.now() + daysAhead * 86_400_000).toISOString().slice(0, 10);
  const at = (hour: number) => new Date(`${day}T${String(hour).padStart(2, "0")}:00:00+05:30`).toISOString();
  return { startAt: at(startHour), endAt: at(endHour) };
}

function recorder() {
  const sent: { recipients: Recipient[]; message: PushMessage }[] = [];
  const notifier: Notifier = { async notify(recipients, message) { sent.push({ recipients: [...recipients], message }); } };
  return { sent, notifier };
}

const sqlOf = (c: { sql: string }) => c.sql.replace(/\s+/g, " ").toLowerCase();

interface Setup {
  /** The stored request returned when it is loaded by id. */
  request?: Record<string, unknown>;
  /** Rows an UPDATE ... RETURNING gives back (empty = no row matched). */
  updated?: boolean;
  /** Existing live request overlapping the window. */
  clash?: boolean;
  /** A schedule version of the employee. */
  shift?: string;
}

function database(setup: Setup = {}): FakeDb {
  return new FakeDb().whenCall((c) => {
    const sql = sqlOf(c);
    if (sql.includes("pg_advisory_xact_lock")) return [{}];
    if (/role = 'orgadmin'/.test(sql)) return [{ uid: "adm" }];
    if (/role = 'branchmanager'/.test(sql)) return [{ uid: "bm1" }];
    if (sql.includes("from organization_member m join user_branch_assignment")) {
      return [{ id: "m-emp", uid: "emp", fullName: "Eve" }];
    }
    if (sql.includes("from organization_member")) {
      // Both the actor's own profile and a recipient's role lookup read by uid.
      const uid = c.params[0] as string;
      return [{
        id: `m-${uid}`, uid, status: "active",
        role: uid === "adm" ? "orgAdmin" : uid === "bm1" ? "branchManager" : "employee",
        fullName: uid === "emp" ? "Eve" : uid === "adm" ? "Ann" : "Meera",
      }];
    }
    if (sql.includes("select id, organization_id") && sql.includes("from branch")) {
      return [{ id: "b1", organizationId: "o1" }];
    }
    if (sql.includes("from branch")) return [{ id: "b1", name: "Main" }];
    if (sql.includes("from employee_schedule_history")) {
      return setup.shift
        ? [{
            effectiveFrom: "2020-01-01", effectiveTo: null, shiftHours: setup.shift,
            dailyWorkHours: 8, weeklyDaysOff: [],
          }]
        : [];
    }
    if (sql.includes("from overtime_request r where r.employee_uid")) return setup.clash ? [{ id: "other" }] : [];
    if (sql.includes("insert into overtime_request")) return [{ id: "ot1" }];
    if (sql.includes("update overtime_request")) return setup.updated === false ? [] : [{ id: "ot1" }];
    if (sql.includes("from overtime_request r where r.id")) return setup.request ? [setup.request] : [];
    if (sql.includes("from overtime_request r")) return [];
    return undefined;
  });
}

function stored(over: Record<string, unknown> = {}) {
  const { startAt, endAt } = window();
  return {
    id: "ot1", organizationId: "o1", branchId: "b1", employeeUid: "emp", employeeName: "Eve",
    startAt, endAt, status: "pending", initiatedBy: "manager", requestedByUid: "bm1",
    requestedByName: "Meera", ...over,
  };
}

function run(db: FakeDb, actor: Actor, op: string, vars: Record<string, unknown> = {}, notifier?: Notifier) {
  return runOperation(
    operations,
    { db, actor, notifier, requireEmployeeAssetAcknowledgement: async () => false },
    { op, vars },
  );
}

const insertOf = (db: FakeDb) => db.calls.find((c) => sqlOf(c).includes("insert into overtime_request"))!;

describe("asking for overtime", () => {
  const base = { branchId: "b1", reason: "Stock count", ...window() };

  it("lets a manager ask an employee, who is notified", async () => {
    const db = database({ request: stored() });
    const { sent, notifier } = recorder();
    await run(db, manager, "CreateOvertimeRequest",
      { ...base, employeeMemberId: "m-emp", activeBranchId: "b1" }, notifier);
    const insert = insertOf(db);
    assert.match(insert.sql, /initiated_by/);
    assert.ok(insert.params.includes("manager"));
    assert.ok(insert.params.includes("emp"));
    assert.equal(sent.length, 1);
    assert.equal(sent[0].message.type, "overtimeRequested");
    assert.equal(sent[0].message.area, "overtime");
    assert.deepEqual(sent[0].recipients, [{ uid: "emp", role: "employee" }]);
  });

  it("lets an employee ask, and tells the branch's managers and admins", async () => {
    const db = database({ request: stored({ initiatedBy: "employee", requestedByUid: "emp" }) });
    const { sent, notifier } = recorder();
    await run(db, employee, "CreateOvertimeRequest", base, notifier);
    assert.ok(insertOf(db).params.includes("employee"));
    assert.equal(sent[0].message.title, "Overtime request to review");
    assert.deepEqual(sent[0].recipients.map((r) => r.uid), ["bm1", "adm"]);
  });

  it("needs the employee for a manager, and the active branch for a Branch Manager", async () => {
    await assert.rejects(
      run(database(), manager, "CreateOvertimeRequest", { ...base, activeBranchId: "b1" }),
      code("invalid-argument"),
    );
    await assert.rejects(
      run(database(), manager, "CreateOvertimeRequest", { ...base, employeeMemberId: "m-emp" }),
      code("invalid-argument"),
    );
    await assert.rejects(
      run(database(), manager, "CreateOvertimeRequest",
        { ...base, employeeMemberId: "m-emp", activeBranchId: "other" }),
      code("permission-denied"),
    );
  });

  it("refuses an employee asking for a branch they are not assigned to", async () => {
    await assert.rejects(
      run(database(), employee, "CreateOvertimeRequest", { ...base, branchId: "b9" }),
      code("permission-denied"),
    );
  });

  it("must be agreed before it starts, and be a sensible length", async () => {
    const past = window(18, 20, -1);
    await assert.rejects(run(database(), employee, "CreateOvertimeRequest", { ...base, ...past }), code("invalid-argument"));
    const tooShort = window(18, 18);
    const sameDay = new Date(tooShort.startAt);
    await assert.rejects(
      run(database(), employee, "CreateOvertimeRequest",
        { ...base, startAt: tooShort.startAt, endAt: new Date(sameDay.getTime() + 10 * 60_000).toISOString() }),
      /at least 15 minutes/,
    );
    await assert.rejects(
      run(database(), employee, "CreateOvertimeRequest",
        { ...base, startAt: tooShort.startAt, endAt: new Date(sameDay.getTime() + 17 * 3_600_000).toISOString() }),
      /longer than 16 hours/,
    );
    await assert.rejects(
      run(database(), employee, "CreateOvertimeRequest", { ...base, startAt: base.endAt, endAt: base.startAt }),
      /end after it starts/,
    );
  });

  it("cannot overlap the scheduled shift or another live request", async () => {
    await assert.rejects(
      run(database({ shift: "09:00 AM - 08:00 PM" }), employee, "CreateOvertimeRequest", base),
      /scheduled shift/,
    );
    // A shift that ends before the window does not matter.
    await run(database({ shift: "09:00 AM - 05:00 PM", request: stored() }), employee, "CreateOvertimeRequest", base);
    await assert.rejects(
      run(database({ clash: true }), employee, "CreateOvertimeRequest", base),
      code("already-exists"),
    );
  });

  it("needs a reason", async () => {
    await assert.rejects(
      run(database(), employee, "CreateOvertimeRequest", { ...base, reason: "  " }),
      code("invalid-argument"),
    );
  });
});

describe("answering and cancelling overtime", () => {
  it("lets the employee accept a manager's request, and tells the manager", async () => {
    const db = database({ request: stored() });
    const { sent, notifier } = recorder();
    await run(db, employee, "RespondToOvertimeRequest", { id: "ot1", decision: "accept" }, notifier);
    const update = db.calls.find((c) => sqlOf(c).includes("update overtime_request"))!;
    assert.ok(update.params.includes("accepted"));
    assert.match(sqlOf(update), /status = 'pending' and start_at > now\(\)/);
    assert.equal(sent[0].message.title, "Overtime accepted");
    assert.deepEqual(sent[0].recipients, [{ uid: "bm1", role: "branchManager" }]);
  });

  it("lets the employee decline", async () => {
    const db = database({ request: stored() });
    await run(db, employee, "RespondToOvertimeRequest", { id: "ot1", decision: "decline", note: "Family event" });
    const update = db.calls.find((c) => sqlOf(c).includes("update overtime_request"))!;
    assert.ok(update.params.includes("declined"));
    assert.ok(update.params.includes("Family event"));
  });

  it("lets only the other side answer", async () => {
    // A manager's request is the employee's to answer, not another manager's.
    await assert.rejects(
      run(database({ request: stored() }), manager, "RespondToOvertimeRequest",
        { id: "ot1", decision: "accept", activeBranchId: "b1" }),
      code("permission-denied"),
    );
    await assert.rejects(
      run(database({ request: stored({ employeeUid: "someone" }) }), employee, "RespondToOvertimeRequest",
        { id: "ot1", decision: "accept" }),
      code("permission-denied"),
    );
    // An employee's request is a manager's to answer, not the employee's.
    const mine = stored({ initiatedBy: "employee", requestedByUid: "emp" });
    await assert.rejects(
      run(database({ request: mine }), employee, "RespondToOvertimeRequest", { id: "ot1", decision: "accept" }),
      code("permission-denied"),
    );
    await run(database({ request: mine }), manager, "RespondToOvertimeRequest",
      { id: "ot1", decision: "accept", activeBranchId: "b1" });
    await run(database({ request: mine }), admin, "RespondToOvertimeRequest", { id: "ot1", decision: "decline" });
    // A manager of another branch cannot.
    await assert.rejects(
      run(database({ request: stored({ initiatedBy: "employee", branchId: "b2" }) }), manager,
        "RespondToOvertimeRequest", { id: "ot1", decision: "accept", activeBranchId: "b1" }),
      code("permission-denied"),
    );
  });

  it("cannot be answered once it started or was already answered", async () => {
    const started = stored({ status: "expired" });
    await assert.rejects(
      run(database({ request: started, updated: false }), employee, "RespondToOvertimeRequest",
        { id: "ot1", decision: "accept" }),
      /already started/,
    );
    await assert.rejects(
      run(database({ request: stored({ status: "accepted" }), updated: false }), employee, "RespondToOvertimeRequest",
        { id: "ot1", decision: "accept" }),
      code("failed-precondition"),
    );
  });

  it("lets either side cancel before the window starts, telling the other", async () => {
    const byManager = recorder();
    await run(database({ request: stored({ status: "accepted" }) }), manager, "CancelOvertimeRequest",
      { id: "ot1", activeBranchId: "b1" }, byManager.notifier);
    assert.equal(byManager.sent[0].message.type, "overtimeCancelled");
    assert.deepEqual(byManager.sent[0].recipients.map((r) => r.uid), ["emp"]);

    const byEmployee = recorder();
    const db = database({ request: stored({ status: "accepted" }) });
    await run(db, employee, "CancelOvertimeRequest", { id: "ot1" }, byEmployee.notifier);
    assert.deepEqual(byEmployee.sent[0].recipients.map((r) => r.uid), ["bm1", "adm"]);
  });

  it("cannot cancel after it started, or someone else's", async () => {
    await assert.rejects(
      run(database({ request: stored({ status: "expired" }), updated: false }), employee, "CancelOvertimeRequest", { id: "ot1" }),
      /already started/,
    );
    await assert.rejects(
      run(database({ request: stored({ employeeUid: "someone" }) }), employee, "CancelOvertimeRequest", { id: "ot1" }),
      code("permission-denied"),
    );
  });
});

describe("listing overtime requests", () => {
  const listSql = (db: FakeDb) => db.calls.map(sqlOf).find((s) => s.startsWith("select r.id"))!;

  it("scopes an employee to their own requests", async () => {
    const db = database();
    await run(db, employee, "ListOvertimeRequests", { limit: 50, offset: 0 });
    const select = db.calls.find((c) => sqlOf(c).startsWith("select r.id"))!;
    assert.match(listSql(db), /r\.employee_uid = \$1/);
    assert.equal(select.params[0], "emp");
  });

  it("scopes a Branch Manager to the active branch", async () => {
    const db = database();
    await run(db, manager, "ListOvertimeRequests", { activeBranchId: "b1", limit: 50, offset: 0 });
    assert.match(listSql(db), /r\.branch_id = \$1/);
    await assert.rejects(run(database(), manager, "ListOvertimeRequests", { limit: 50, offset: 0 }), code("invalid-argument"));
    await assert.rejects(
      run(database(), manager, "ListOvertimeRequests", { activeBranchId: "b2", limit: 50, offset: 0 }),
      code("permission-denied"),
    );
  });

  it("scopes an Org Admin to the organization and filters by status, expired included", async () => {
    const db = database();
    await run(db, admin, "ListOvertimeRequests", { status: "expired", limit: 50, offset: 0 });
    assert.match(listSql(db), /r\.organization_id = \$1/);
    assert.match(listSql(db), /case when r\.status = 'pending' and r\.start_at <= now\(\) then 'expired'/);
    await assert.rejects(run(database(), admin, "ListOvertimeRequests", { status: "bogus", limit: 50, offset: 0 }), code("invalid-argument"));
  });
});

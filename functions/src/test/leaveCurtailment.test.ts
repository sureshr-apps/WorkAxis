import assert from "node:assert/strict";
import { describe, it } from "node:test";
import type { Actor } from "../auth/roles";
import { runOperation } from "../data/dispatch";
import { operations } from "../data/registry";
import { workDateStart, workDateString } from "../time/workDate";
import { FakeDb } from "./fakeDb";

const code = (expected: string) => (e: unknown) =>
  (e as { code?: string }).code === expected;

const employee: Actor = {
  uid: "emp-1",
  role: "employee",
  organizationId: "o1",
  branchIds: ["b1"],
};

const manager: Actor = {
  uid: "bm-1",
  role: "branchManager",
  organizationId: "o1",
  branchIds: ["b1"],
};

const orgAdmin: Actor = {
  uid: "oa-1",
  role: "orgAdmin",
  organizationId: "o1",
  branchIds: ["b1"],
};

const sqlOf = (c: { sql: string }) => c.sql.replace(/\s+/g, " ").toLowerCase();

function calendarDate(daysOffset = 0): string {
  return workDateString(new Date(Date.now() + daysOffset * 86_400_000));
}

function makeDb(opts: {
  startDate: string;
  endDate: string;
  status?: string;
  shiftHours?: string | null;
}) {
  const status = opts.status ?? "approved";
  return new FakeDb().whenCall((c) => {
    const sql = sqlOf(c);
    if (sql.includes("from leave_request") && sql.includes("for update")) {
      return [
        {
          id: "lv-1",
          status,
          organizationId: "o1",
          branchId: "b1",
          applicantMemberId: "m-1",
          applicantUid: "emp-1",
          applicantName: "Aarav",
          applicantRole: "employee",
          startDate: opts.startDate,
          endDate: opts.endDate,
        },
      ];
    }
    if (sql.includes("count(*)") && sql.includes("from leave_request")) {
      return [{ total: 1 }];
    }
    if (sql.includes("from leave_request r join branch")) {
      return [
        {
          id: "lv-1",
          organizationId: "o1",
          branchId: "b1",
          branchName: "South",
          applicantMemberId: "m-1",
          applicantUid: "emp-1",
          applicantName: "Aarav",
          applicantRole: "employee",
          leaveTypeId: "lt-1",
          leaveTypeName: "Annual",
          leaveTypePaid: true,
          startDate: opts.startDate,
          endDate: opts.endDate,
          reason: "Trip",
          status,
        },
      ];
    }
    if (sql.includes("from employee_schedule_history")) {
      if (opts.shiftHours === null) return [];
      return [
        {
          effectiveFrom: "2020-01-01",
          effectiveTo: null,
          shiftHours: opts.shiftHours ?? "09:00 AM - 05:00 PM",
          dailyWorkHours: 8,
          weeklyDaysOff: [],
        },
      ];
    }
    if (sql.includes("delete from leave_request")) return [{ id: "lv-1" }];
    if (sql.includes("update leave_request")) return [{ id: "lv-1" }];
    if (sql.includes("select id, organization_id") && sql.includes("from branch")) {
      return [{ id: "b1", organizationId: "o1" }];
    }
    return [];
  });
}

function run(db: FakeDb, actor: Actor, op: string, vars: Record<string, unknown>) {
  return runOperation(
    operations,
    { db, actor, requireEmployeeAssetAcknowledgement: async () => false },
    { op, vars },
  );
}

describe("leave delete & end early shift-start cutoff", () => {
  it("allows deleting before shift start and blocks shortening before shift start", async () => {
    const startDate = calendarDate(2);
    const endDate = calendarDate(4);
    const db = makeDb({ startDate, endDate, shiftHours: "09:00 AM - 05:00 PM" });

    await assert.rejects(
      run(db, employee, "ShortenApprovedLeaveRequest", {
        id: "lv-1",
        newEndDate: calendarDate(3),
      }),
      code("failed-precondition"),
    );

    const deleted = (await run(db, employee, "DeleteMyFutureLeaveRequest", {
      id: "lv-1",
    })) as { deletedId: string };
    assert.equal(deleted.deletedId, "lv-1");
  });

  it("blocks deleting after shift start and allows applicant to end early", async () => {
    const startDate = calendarDate(-1);
    const endDate = calendarDate(2);
    const db = makeDb({ startDate, endDate, shiftHours: "09:00 AM - 05:00 PM" });

    await assert.rejects(
      run(db, employee, "DeleteMyFutureLeaveRequest", { id: "lv-1" }),
      code("failed-precondition"),
    );

    const shortened = (await run(db, employee, "ShortenApprovedLeaveRequest", {
      id: "lv-1",
      newEndDate: calendarDate(0),
    })) as { leaveRequest: { shiftStartAt?: string } };
    assert.ok(shortened.leaveRequest.shiftStartAt);
  });

  it("restricts ShortenApprovedLeaveRequest to the applicant only", async () => {
    const startDate = calendarDate(-1);
    const endDate = calendarDate(2);
    const db = makeDb({ startDate, endDate });

    await assert.rejects(
      run(db, manager, "ShortenApprovedLeaveRequest", {
        id: "lv-1",
        activeBranchId: "b1",
        newEndDate: calendarDate(0),
      }),
      code("permission-denied"),
    );

    await assert.rejects(
      run(db, orgAdmin, "ShortenApprovedLeaveRequest", {
        id: "lv-1",
        newEndDate: calendarDate(0),
      }),
      code("permission-denied"),
    );
  });

  it("falls back to 00:00 on startDate when no shift schedule exists", async () => {
    const startDate = calendarDate(0);
    const endDate = calendarDate(2);
    const db = makeDb({ startDate, endDate, shiftHours: null });

    const listed = (await run(db, employee, "ListMyLeaveRequests", {
      limit: 20,
      offset: 0,
    })) as {
      leaveRequests: Array<{ shiftStartAt?: string }>;
    };
    assert.equal(
      listed.leaveRequests[0].shiftStartAt,
      workDateStart(startDate).toISOString(),
    );

    await assert.rejects(
      run(db, employee, "DeleteMyFutureLeaveRequest", { id: "lv-1" }),
      code("failed-precondition"),
    );
  });
});

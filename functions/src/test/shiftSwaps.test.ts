import assert from "node:assert/strict";
import { describe, it } from "node:test";
import type { Actor } from "../auth/roles";
import { loadScheduleSpans } from "../attendance/attendanceStore";
import { resolveShift } from "../attendance/shiftWindow";
import { runOperation } from "../data/dispatch";
import type { ShiftSwapPolicy } from "../data/operation";
import { operations } from "../data/registry";
import { FakeDb } from "./fakeDb";

const code = (expected: string) => (e: unknown) =>
  (e as { code?: string }).code === expected;

const employeeA: Actor = {
  uid: "emp-a",
  role: "employee",
  organizationId: "o1",
  branchIds: ["b1"],
};
const employeeB: Actor = {
  uid: "emp-b",
  role: "employee",
  organizationId: "o1",
  branchIds: ["b2"],
};
const managerB1: Actor = {
  uid: "bm-1",
  role: "branchManager",
  organizationId: "o1",
  branchIds: ["b1"],
};

const sqlOf = (c: { sql: string }) => c.sql.replace(/\s+/g, " ").toLowerCase();

function futureDate(daysAhead = 2): string {
  return new Date(Date.now() + daysAhead * 86_400_000).toISOString().slice(0, 10);
}

interface Setup {
  peerRole?: "employee" | "branchManager";
  peerShiftHours?: string;
  requesterBranches?: Array<{ id: string; name: string }>;
  peerBranches?: Array<{ id: string; name: string }>;
  extraPeers?: Array<{
    memberId: string;
    uid: string;
    fullName: string;
    role: "employee" | "branchManager";
    branches: Array<{ id: string; name: string }>;
  }>;
  leaveConflict?: boolean;
  overtimeConflict?: boolean;
  storedSwap?: Record<string, unknown>;
}

function makeDb(setup: Setup = {}): FakeDb {
  const peerRole = setup.peerRole ?? "employee";
  const peerShift = setup.peerShiftHours ?? "02:00 PM - 10:00 PM";
  const requesterBranches = setup.requesterBranches ?? [
    { id: "b1", name: "South Branch" },
  ];
  const peerBranches = setup.peerBranches ?? [
    { id: "b1", name: "South Branch" },
  ];
  const extraPeers = setup.extraPeers ?? [];
  return new FakeDb().whenCall((c) => {
    const sql = sqlOf(c);
    if (sql.includes("from organization_member m join user_branch_assignment")) {
      if (sql.includes("and m.id <> $3")) {
        return [
          ...peerBranches.map((b) => ({
            memberId: "m-b",
            uid: "emp-b",
            fullName: "Diya",
            role: peerRole,
            branchId: b.id,
            branchName: b.name,
          })),
          ...extraPeers.flatMap((p) =>
            p.branches.map((b) => ({
              memberId: p.memberId,
              uid: p.uid,
              fullName: p.fullName,
              role: p.role,
              branchId: b.id,
              branchName: b.name,
            })),
          ),
        ];
      }
      const key = String(c.params[1] ?? "");
      if (key === "emp-a" || key === "m-a") {
        return requesterBranches.map((b) => ({
          memberId: "m-a",
          uid: "emp-a",
          fullName: "Aarav",
          role: "employee",
          branchId: b.id,
          branchName: b.name,
          shiftHours: "06:00 AM - 02:00 PM",
          dailyWorkHours: 8,
        }));
      }
      if (key === "emp-b" || key === "m-b") {
        return peerBranches.map((b) => ({
          memberId: "m-b",
          uid: "emp-b",
          fullName: "Diya",
          role: peerRole,
          branchId: b.id,
          branchName: b.name,
          shiftHours: peerShift,
          dailyWorkHours: 8,
        }));
      }
      const extra = extraPeers.find((p) => p.uid === key || p.memberId === key);
      if (extra) {
        return extra.branches.map((b) => ({
          memberId: extra.memberId,
          uid: extra.uid,
          fullName: extra.fullName,
          role: extra.role,
          branchId: b.id,
          branchName: b.name,
          shiftHours: peerShift,
          dailyWorkHours: 8,
        }));
      }
      return [];
    }
    if (sql.includes("from employee_schedule_history")) {
      const memberId = String(c.params[0] ?? "");
      return [
        {
          effectiveFrom: "2020-01-01",
          effectiveTo: null,
          shiftHours:
            memberId === "m-b" ? peerShift : "06:00 AM - 02:00 PM",
          dailyWorkHours: 8,
          weeklyDaysOff: [],
        },
      ];
    }
    if (sql.includes("from leave_request")) {
      return setup.leaveConflict ? [{ id: "lv-1" }] : [];
    }
    if (sql.includes("from overtime_request")) {
      return setup.overtimeConflict ? [{ id: "ot-1" }] : [];
    }
    if (sql.includes("from off_site_work_assignment")) return [];
    if (sql.includes("from shift_swap_request r where r.id")) {
      return setup.storedSwap ? [setup.storedSwap] : [];
    }
    if (sql.includes("from shift_swap_request")) return [];
    if (sql.includes("insert into shift_swap_request")) return [{ id: "sw-1" }];
    if (sql.includes("update shift_swap_request")) return [{ id: "sw-1" }];
    if (sql.includes("select full_name")) return [{ fullName: "Manager One" }];
    if (sql.includes("select id, organization_id") && sql.includes("from branch")) {
      return [{ id: "b1", organizationId: "o1" }];
    }
    return [];
  });
}

function run(
  db: FakeDb,
  actor: Actor,
  op: string,
  vars: Record<string, unknown>,
  policy: ShiftSwapPolicy = {
    allowShiftSwaps: true,
    requireManagerApproval: true,
  },
) {
  return runOperation(
    operations,
    {
      db,
      actor,
      requireEmployeeAssetAcknowledgement: async () => false,
      getShiftSwapPolicy: async () => policy,
    },
    { op, vars },
  );
}

describe("shift swaps", () => {
  it("rejects shift swap creation when disabled in organization settings", async () => {
    const db = makeDb();
    await assert.rejects(
      run(
        db,
        employeeA,
        "CreateShiftSwapRequest",
        { workDate: futureDate(), peerMemberId: "m-b", reason: "Doctor visit" },
        { allowShiftSwaps: false, requireManagerApproval: true },
      ),
      code("failed-precondition"),
    );
  });

  it("rejects swapping with a colleague of a different role", async () => {
    const db = makeDb({ peerRole: "branchManager" });
    await assert.rejects(
      run(db, employeeA, "CreateShiftSwapRequest", {
        workDate: futureDate(),
        peerMemberId: "m-b",
        reason: "Family event",
      }),
      code("permission-denied"),
    );
  });

  it("rejects when a member has a leave conflict on the work date", async () => {
    const db = makeDb({ leaveConflict: true });
    await assert.rejects(
      run(db, employeeA, "CreateShiftSwapRequest", {
        workDate: futureDate(),
        peerMemberId: "m-b",
        reason: "Personal errand",
      }),
      code("already-exists"),
    );
  });

  it("allows shared-branch same-role swap creation and peer acceptance without manager approval", async () => {
    const workDate = futureDate();
    const pendingSwap = {
      id: "sw-1",
      organizationId: "o1",
      workDate,
      requesterMemberId: "m-a",
      requesterUid: "emp-a",
      requesterName: "Aarav",
      requesterRole: "employee",
      requesterBranchId: "b1",
      requesterBranchName: "South Branch",
      requesterShiftHours: "06:00 AM - 02:00 PM",
      requesterDailyHours: 8,
      peerMemberId: "m-b",
      peerUid: "emp-b",
      peerName: "Diya",
      peerRole: "employee",
      peerBranchId: "b2",
      peerBranchName: "North Branch",
      peerShiftHours: "02:00 PM - 10:00 PM",
      peerDailyHours: 8,
      reason: "Morning appointment",
      status: "pending_peer",
    };

    const createDb = makeDb({ storedSwap: pendingSwap });
    const created = (await run(createDb, employeeA, "CreateShiftSwapRequest", {
      workDate,
      peerMemberId: "m-b",
      reason: "Morning appointment",
    })) as { shiftSwap: { id: string; status: string } };
    assert.equal(created.shiftSwap.status, "pending_peer");

    const respondDb = makeDb({ storedSwap: pendingSwap });
    await run(
      respondDb,
      employeeB,
      "RespondShiftSwapByPeer",
      { id: "sw-1", decision: "accept" },
      { allowShiftSwaps: true, requireManagerApproval: false },
    );
    const updateCall = respondDb.calls.find((c) =>
      sqlOf(c).includes("update shift_swap_request"),
    )!;
    assert.equal(updateCall.params[1], "approved");
  });

  it("moves to pending_manager when manager approval is required and allows manager approval", async () => {
    const workDate = futureDate();
    const pendingPeer = {
      id: "sw-1",
      organizationId: "o1",
      workDate,
      requesterMemberId: "m-a",
      requesterUid: "emp-a",
      requesterName: "Aarav",
      requesterRole: "employee",
      requesterBranchId: "b1",
      requesterBranchName: "South Branch",
      requesterShiftHours: "06:00 AM - 02:00 PM",
      requesterDailyHours: 8,
      peerMemberId: "m-b",
      peerUid: "emp-b",
      peerName: "Diya",
      peerRole: "employee",
      peerBranchId: "b2",
      peerBranchName: "North Branch",
      peerShiftHours: "02:00 PM - 10:00 PM",
      peerDailyHours: 8,
      reason: "Morning appointment",
      status: "pending_peer",
    };

    const peerDb = makeDb({ storedSwap: pendingPeer });
    await run(
      peerDb,
      employeeB,
      "RespondShiftSwapByPeer",
      { id: "sw-1", decision: "accept" },
      { allowShiftSwaps: true, requireManagerApproval: true },
    );
    const peerUpdate = peerDb.calls.find((c) =>
      sqlOf(c).includes("update shift_swap_request"),
    )!;
    assert.equal(peerUpdate.params[1], "pending_manager");

    const managerDb = makeDb({
      storedSwap: { ...pendingPeer, status: "pending_manager" },
    });
    await run(managerDb, managerB1, "ReviewShiftSwapByManager", {
      id: "sw-1",
      decision: "approve",
      activeBranchId: "b1",
    });
    const managerUpdate = managerDb.calls.find((c) =>
      sqlOf(c).includes("update shift_swap_request"),
    )!;
    assert.match(managerUpdate.sql, /status = 'approved'/);
  });

  it("rejects swapping with a colleague who does not share an active branch", async () => {
    const workDate = futureDate();
    const db = makeDb({
      requesterBranches: [{ id: "b1", name: "South Branch" }],
      peerBranches: [{ id: "b2", name: "North Branch" }],
    });
    const listResult = (await run(db, employeeA, "ListShiftSwapPeers", {
      workDate,
    })) as { peers: Array<Record<string, unknown>> };
    assert.equal(listResult.peers.length, 0);

    await assert.rejects(
      run(db, employeeA, "CreateShiftSwapRequest", {
        workDate,
        peerMemberId: "m-b",
        reason: "Different branch",
      }),
      code("permission-denied"),
    );
  });

  it("allows swapping when requester has [b1, b2] and peer has [b1], while excluding [b3]", async () => {
    const workDate = futureDate();
    const db = makeDb({
      requesterBranches: [
        { id: "b1", name: "South Branch" },
        { id: "b2", name: "North Branch" },
      ],
      peerBranches: [{ id: "b1", name: "South Branch" }],
      extraPeers: [
        {
          memberId: "m-c",
          uid: "emp-c",
          fullName: "Kabir",
          role: "employee",
          branches: [{ id: "b3", name: "East Branch" }],
        },
      ],
      storedSwap: {
        id: "sw-1",
        requesterBranchId: "b1",
        requesterBranchName: "South Branch",
        peerBranchId: "b1",
        peerBranchName: "South Branch",
      },
    });
    const listResult = (await run(db, employeeA, "ListShiftSwapPeers", {
      workDate,
    })) as { peers: Array<Record<string, unknown>> };
    assert.equal(listResult.peers.length, 1);
    assert.equal(listResult.peers[0].memberId, "m-b");
    assert.equal(listResult.peers[0].branchId, "b1");

    const created = (await run(db, employeeA, "CreateShiftSwapRequest", {
      workDate,
      peerMemberId: "m-b",
      reason: "Shared branch swap",
    })) as { shiftSwap: Record<string, unknown> };
    assert.equal(created.shiftSwap.id, "sw-1");

    await assert.rejects(
      run(db, employeeA, "CreateShiftSwapRequest", {
        workDate,
        peerMemberId: "m-c",
        reason: "No shared branch",
      }),
      code("permission-denied"),
    );
  });

  it("applies approved shift swap overrides in loadScheduleSpans and resolveShift", async () => {
    const workDate = "2026-12-15";
    const db = new FakeDb().whenCall((c) => {
      const sql = sqlOf(c);
      if (sql.includes("from employee_schedule_history")) {
        return [
          {
            effectiveFrom: "2026-01-01",
            effectiveTo: null,
            shiftHours: "06:00 AM - 02:00 PM",
            dailyWorkHours: 8,
            weeklyDaysOff: [],
          },
        ];
      }
      if (sql.includes("from shift_swap_request")) {
        return [
          {
            workDate,
            requesterMemberId: "m-a",
            requesterShiftHours: "06:00 AM - 02:00 PM",
            requesterDailyHours: 8,
            peerShiftHours: "02:00 PM - 10:00 PM",
            peerDailyHours: 8,
          },
        ];
      }
      return [];
    });

    const spans = await loadScheduleSpans(db, "m-a", workDate);
    const punchAt = new Date("2026-12-15T14:05:00+05:30");
    const resolved = resolveShift(punchAt, spans, 60);
    assert.equal(resolved.shiftDate, workDate);
    assert.equal(
      resolved.window?.startAt.toISOString(),
      new Date("2026-12-15T14:00:00+05:30").toISOString(),
    );
  });
});

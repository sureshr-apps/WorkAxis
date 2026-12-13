import { conflict, denied, invalid, precondition } from "../../errors";
import type { Actor } from "../../auth/roles";
import type { SqlExecutor } from "../../db/executor";
import { loadScheduleSpans } from "../../attendance/attendanceStore";
import { addDays, parseShiftHours, scheduleOn, shiftOn, type ShiftWindow } from "../../attendance/shiftWindow";
import { workDateStart, workDateString } from "../../time/workDate";
import { requireManagedBranch, requireRole } from "../authz";
import { creationKey, idempotentCreate } from "../idempotency";
import type { OperationContext, OperationRegistry, ShiftSwapPolicy } from "../operation";
import { insertReturningId, paged, Query, raw, selectOne } from "../sql";
import { reqEnum } from "../../util/input";
import { optEnum, optText, pageVars, reqId } from "../vars";
import * as msg from "../../notifications/messages";
import { pushTo } from "../../notifications/notify";
import { managersOf, recipientFor } from "../../notifications/recipients";

type Row = Record<string, unknown>;

const MINUTE_MS = 60_000;
const PEER_DECISIONS = ["accept", "decline"] as const;
const MANAGER_DECISIONS = ["approve", "reject"] as const;
const STATUSES = [
  "pending_peer",
  "pending_manager",
  "approved",
  "declined_peer",
  "rejected_manager",
  "cancelled",
  "expired",
] as const;

/** A pending request whose work_date has already passed can no longer be answered. */
const STATUS = `CASE
  WHEN r.status IN ('pending_peer', 'pending_manager')
   AND r.work_date < CURRENT_DATE THEN 'expired'
  ELSE r.status
END`;

const COLUMNS = `r.id, r.organization_id AS "organizationId",
  to_char(r.work_date, 'YYYY-MM-DD') AS "workDate",
  r.requester_member_id AS "requesterMemberId", r.requester_uid AS "requesterUid",
  r.requester_name AS "requesterName", r.requester_role AS "requesterRole",
  r.requester_branch_id AS "requesterBranchId", r.requester_branch_name AS "requesterBranchName",
  r.requester_shift_hours AS "requesterShiftHours", r.requester_daily_hours AS "requesterDailyHours",
  r.peer_member_id AS "peerMemberId", r.peer_uid AS "peerUid",
  r.peer_name AS "peerName", r.peer_role AS "peerRole",
  r.peer_branch_id AS "peerBranchId", r.peer_branch_name AS "peerBranchName",
  r.peer_shift_hours AS "peerShiftHours", r.peer_daily_hours AS "peerDailyHours",
  r.reason, ${STATUS} AS status,
  r.peer_responded_at AS "peerRespondedAt", r.peer_response_note AS "peerResponseNote",
  r.manager_uid AS "managerUid", r.manager_name AS "managerName",
  r.manager_responded_at AS "managerRespondedAt", r.manager_response_note AS "managerResponseNote",
  r.cancelled_by_uid AS "cancelledByUid", r.cancelled_at AS "cancelledAt",
  r.created_at AS "createdAt", r.updated_at AS "updatedAt"`;

interface SwapRow extends Row {
  id: string;
  organizationId: string;
  workDate: string;
  requesterMemberId: string;
  requesterUid: string;
  requesterName: string;
  requesterRole: "employee" | "branchManager";
  requesterBranchId: string;
  requesterBranchName: string;
  requesterShiftHours: string;
  requesterDailyHours: number | string;
  peerMemberId: string;
  peerUid: string;
  peerName: string;
  peerRole: "employee" | "branchManager";
  peerBranchId: string;
  peerBranchName: string;
  peerShiftHours: string;
  peerDailyHours: number | string;
  status: string;
}

interface BranchRef {
  id: string;
  name: string;
}

interface MemberProfile {
  memberId: string;
  uid: string;
  fullName: string;
  role: "employee" | "branchManager";
  branchId: string;
  branchName: string;
}

interface MemberWithBranches {
  memberId: string;
  uid: string;
  fullName: string;
  role: "employee" | "branchManager";
  branches: BranchRef[];
}

function sharedBranchOf(
  a: MemberWithBranches,
  b: MemberWithBranches,
): BranchRef | undefined {
  return a.branches.find((ab) => b.branches.some((bb) => bb.id === ab.id));
}

function organizationOf(actor: Actor): string {
  if (!actor.organizationId) throw denied("Organization context is required.");
  return actor.organizationId;
}

function reqWorkDate(value: unknown): string {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value.trim())) {
    throw invalid("Work date must be formatted as YYYY-MM-DD.");
  }
  const date = value.trim();
  if (Number.isNaN(Date.parse(`${date}T00:00:00.000Z`))) {
    throw invalid("Work date is invalid.");
  }
  return date;
}

function reqReason(value: unknown): string {
  if (typeof value !== "string" || value.trim().length === 0) {
    throw invalid("Please enter a reason for the shift swap.");
  }
  const trimmed = value.trim();
  if (trimmed.length > 500) throw invalid("Reason must be 500 characters or fewer.");
  return trimmed;
}

async function policyOf(ctx: OperationContext, organizationId: string): Promise<ShiftSwapPolicy> {
  if (!ctx.getShiftSwapPolicy) {
    return { allowShiftSwaps: false, requireManagerApproval: true };
  }
  return ctx.getShiftSwapPolicy(organizationId);
}

async function loadSwap(db: SqlExecutor, id: string): Promise<SwapRow | null> {
  return selectOne<SwapRow>(db, `SELECT ${COLUMNS} FROM shift_swap_request r WHERE r.id = $1`, [id]);
}

async function priorSwap(db: SqlExecutor, key: string) {
  const prior = await selectOne<{ id: string; fingerprint: string | null }>(
    db,
    `SELECT id, creation_fingerprint AS fingerprint FROM shift_swap_request WHERE creation_request_key = $1`,
    [key],
  );
  if (!prior) return null;
  const shiftSwap = await loadSwap(db, prior.id);
  return shiftSwap ? { fingerprint: prior.fingerprint, result: { shiftSwap } } : null;
}

async function findMemberWithBranches(
  db: SqlExecutor,
  organizationId: string,
  by: { uid?: string; memberId?: string },
): Promise<MemberWithBranches | null> {
  const filter = by.uid ? "m.auth_uid = $2" : "m.id = $2";
  const value = by.uid ?? by.memberId ?? "";
  const rows = await db.query<MemberProfile>(
    `SELECT m.id AS "memberId", m.auth_uid AS uid, m.full_name AS "fullName",
            m.role, b.id AS "branchId", b.name AS "branchName"
       FROM organization_member m
       JOIN user_branch_assignment uba ON uba.member_id = m.id
       JOIN branch b ON b.id = uba.branch_id
      WHERE m.organization_id = $1 AND ${filter} AND m.status = 'active'
        AND m.role IN ('employee', 'branchManager')
        AND b.status = 'active'
      ORDER BY b.name ASC`,
    [organizationId, value],
  );
  if (rows.length === 0) return null;
  const first = rows[0];
  return {
    memberId: first.memberId,
    uid: first.uid,
    fullName: first.fullName,
    role: first.role,
    branches: rows.map((r) => ({ id: r.branchId, name: r.branchName })),
  };
}

function windowFromShiftHours(date: string, shiftHours: string, dailyHours: number): ShiftWindow {
  const { startMinutes, durationMinutes } = parseShiftHours(shiftHours);
  const startAt = new Date(workDateStart(date).getTime() + startMinutes * MINUTE_MS);
  return {
    shiftDate: date,
    startAt,
    endAt: new Date(startAt.getTime() + durationMinutes * MINUTE_MS),
    scheduledHours: dailyHours,
  };
}

async function checkMemberConflicts(
  db: SqlExecutor,
  organizationId: string,
  member: { memberId: string; uid: string; fullName: string },
  workDate: string,
  incomingWindow: ShiftWindow,
  excludeSwapId?: string,
): Promise<void> {
  const [existingSwap, leave, overtime, offSite, spans] = await Promise.all([
    selectOne<{ id: string }>(
      db,
      `SELECT id FROM shift_swap_request
        WHERE organization_id = $1 AND work_date = $2::date
          AND status = 'approved'
          AND (requester_member_id = $3 OR peer_member_id = $3)
          AND ($4::text IS NULL OR id <> $4)
        LIMIT 1`,
      [organizationId, workDate, member.memberId, excludeSwapId ?? null],
    ),
    selectOne<{ id: string }>(
      db,
      `SELECT id FROM leave_request
        WHERE organization_id = $1 AND applicant_uid = $2
          AND status IN ('approved', 'pending')
          AND start_date <= $3::date AND end_date >= $3::date
        LIMIT 1`,
      [organizationId, member.uid, workDate],
    ),
    selectOne<{ id: string }>(
      db,
      `SELECT id FROM overtime_request
        WHERE organization_id = $1 AND employee_uid = $2
          AND status = 'accepted'
          AND start_at < ($3::date + interval '1 day')
          AND end_at > $3::date
        LIMIT 1`,
      [organizationId, member.uid, workDate],
    ),
    selectOne<{ id: string }>(
      db,
      `SELECT id FROM off_site_work_assignment
        WHERE organization_id = $1 AND employee_uid = $2
          AND status IN ('assigned', 'in_progress', 'arrived')
          AND due_at IS NOT NULL
          AND due_at >= $3::date AND due_at < ($3::date + interval '1 day')
        LIMIT 1`,
      [organizationId, member.uid, workDate],
    ),
    loadScheduleSpans(db, member.memberId, workDate),
  ]);

  if (existingSwap) {
    throw conflict(`${member.fullName} already has an approved shift swap on ${workDate}.`);
  }
  if (leave) {
    throw conflict(`${member.fullName} has a pending or approved leave request on ${workDate}.`);
  }
  if (overtime) {
    throw conflict(`${member.fullName} has accepted overtime on ${workDate}.`);
  }
  if (offSite) {
    throw conflict(`${member.fullName} is assigned to off-site work on ${workDate}.`);
  }

  const prevShift = shiftOn(spans, addDays(workDate, -1));
  if (prevShift && prevShift.endAt.getTime() > incomingWindow.startAt.getTime()) {
    throw conflict(
      `This swap would overlap ${member.fullName}'s previous shift ending on ${workDate}.`,
    );
  }
  const nextShift = shiftOn(spans, addDays(workDate, 1));
  if (nextShift && incomingWindow.endAt.getTime() > nextShift.startAt.getTime()) {
    throw conflict(
      `This swap would overlap ${member.fullName}'s next shift starting after ${workDate}.`,
    );
  }
}

async function resolveScheduledShift(
  db: SqlExecutor,
  member: { memberId: string; fullName: string },
  workDate: string,
): Promise<{ shiftHours: string; dailyHours: number; window: ShiftWindow }> {
  const spans = await loadScheduleSpans(db, member.memberId, workDate);
  const window = shiftOn(spans, workDate);
  if (!window) {
    throw precondition(`${member.fullName} is not scheduled to work on ${workDate}.`);
  }
  const activeSpan = scheduleOn(spans, workDate);
  const shiftHours = activeSpan?.shiftHours ?? null;
  if (!shiftHours) {
    throw precondition(`${member.fullName} has no configured shift hours.`);
  }
  return { shiftHours, dailyHours: window.scheduledHours, window };
}

/**
 * ListShiftSwapRequests:
 * - employees see swaps where they are requester or peer
 * - branch managers see swaps involving their active branch (or themselves)
 * - org admins see all swaps in the organization (optionally filtered by branchId)
 */
const listShiftSwapRequests = async (ctx: OperationContext, vars: Row) => {
  requireRole(ctx.actor, ["employee", "branchManager", "orgAdmin"]);
  const orgId = organizationOf(ctx.actor);
  const policy = await policyOf(ctx, orgId);
  const status = optEnum(vars, "status", STATUSES);
  const branchId = vars.branchId == null ? undefined : reqId(vars, "branchId");
  const workDate = vars.workDate !== undefined ? reqWorkDate(vars.workDate) : null;
  const { limit, offset } = pageVars(vars);

  const q = new Query().eq("r.organization_id", orgId);
  if (ctx.actor.role === "employee") {
    const p = q.bind(ctx.actor.uid);
    q.and(`(r.requester_uid = ${p} OR r.peer_uid = ${p})`);
  } else if (ctx.actor.role === "branchManager") {
    const activeBranchId = reqId(vars, "activeBranchId");
    await requireManagedBranch(ctx.db, ctx.actor, activeBranchId);
    const pb = q.bind(activeBranchId);
    const pu = q.bind(ctx.actor.uid);
    q.and(`(r.requester_branch_id = ${pb} OR r.peer_branch_id = ${pb} OR r.requester_uid = ${pu} OR r.peer_uid = ${pu})`);
  } else if (branchId) {
    const pb = q.bind(branchId);
    q.and(`(r.requester_branch_id = ${pb} OR r.peer_branch_id = ${pb})`);
  }
  if (status) q.and(`${STATUS} = ${q.bind(status)}`);
  if (workDate) q.and(`r.work_date = ${q.bind(workDate)}::date`);

  const { rows, total } = await paged<SwapRow>(ctx.db, {
    columns: COLUMNS,
    from: "shift_swap_request r",
    q,
    orderBy: `(${STATUS} IN ('pending_peer', 'pending_manager')) DESC, r.created_at DESC, r.id DESC`,
    limit,
    offset,
  });
  return {
    shiftSwapRequests: rows,
    total,
    allowShiftSwaps: policy.allowShiftSwaps,
    requireManagerApproval: policy.requireManagerApproval,
  };
};

/**
 * ListShiftSwapPeers:
 * Lists active colleagues in the organization with the SAME role as the actor,
 * across all branches, along with their scheduled shift for [workDate].
 */
const listShiftSwapPeers = async (ctx: OperationContext, vars: Row) => {
  requireRole(ctx.actor, ["employee", "branchManager"]);
  const orgId = organizationOf(ctx.actor);
  const policy = await policyOf(ctx, orgId);
  if (!policy.allowShiftSwaps) {
    throw precondition("Shift swaps are not enabled for this organization.");
  }
  const workDate = reqWorkDate(vars.workDate);
  const me = await findMemberWithBranches(ctx.db, orgId, { uid: ctx.actor.uid });
  if (!me) throw denied("Your organization profile could not be found.");

  const mySchedule = await resolveScheduledShift(ctx.db, me, workDate);

  const rows = await ctx.db.query<MemberProfile>(
    `SELECT m.id AS "memberId", m.auth_uid AS uid, m.full_name AS "fullName",
            m.role, b.id AS "branchId", b.name AS "branchName"
       FROM organization_member m
       JOIN user_branch_assignment uba ON uba.member_id = m.id
       JOIN branch b ON b.id = uba.branch_id
      WHERE m.organization_id = $1
        AND m.role = $2
        AND m.status = 'active'
        AND m.id <> $3
        AND b.status = 'active'
      ORDER BY m.id, b.name ASC`,
    [orgId, me.role, me.memberId],
  );

  const candidatesById = new Map<string, MemberWithBranches>();
  for (const r of rows) {
    const existing = candidatesById.get(r.memberId);
    if (existing) {
      existing.branches.push({ id: r.branchId, name: r.branchName });
    } else {
      candidatesById.set(r.memberId, {
        memberId: r.memberId,
        uid: r.uid,
        fullName: r.fullName,
        role: r.role,
        branches: [{ id: r.branchId, name: r.branchName }],
      });
    }
  }

  const peers: Row[] = [];
  for (const candidate of candidatesById.values()) {
    const shared = sharedBranchOf(me, candidate);
    if (!shared) continue;
    const spans = await loadScheduleSpans(ctx.db, candidate.memberId, workDate);
    const window = shiftOn(spans, workDate);
    if (!window) continue;
    const shiftHours = scheduleOn(spans, workDate)?.shiftHours ?? null;
    if (!shiftHours || shiftHours === mySchedule.shiftHours) continue;
    peers.push({
      memberId: candidate.memberId,
      uid: candidate.uid,
      fullName: candidate.fullName,
      role: candidate.role,
      branchId: shared.id,
      branchName: shared.name,
      shiftHours,
      dailyHours: window.scheduledHours,
    });
  }
  peers.sort((a, b) => String(a.fullName).localeCompare(String(b.fullName)));
  return { peers };
};

/**
 * CreateShiftSwapRequest:
 * Initiated by an employee or branch manager to swap shifts on [workDate]
 * with a same-role peer (possibly in another branch).
 */
const createShiftSwapRequest = async (ctx: OperationContext, vars: Row) => {
  requireRole(ctx.actor, ["employee", "branchManager"]);
  const orgId = organizationOf(ctx.actor);
  const policy = await policyOf(ctx, orgId);
  if (!policy.allowShiftSwaps) {
    throw precondition("Shift swaps are not enabled for this organization.");
  }

  const workDate = reqWorkDate(vars.workDate);
  if (workDate < workDateString(new Date())) {
    throw invalid("Shift swaps can only be requested for today or a future date.");
  }
  const peerMemberId = reqId(vars, "peerMemberId");
  const reason = reqReason(vars.reason);

  const requester = await findMemberWithBranches(ctx.db, orgId, { uid: ctx.actor.uid });
  if (!requester) throw denied("Your organization profile could not be found.");
  if (requester.memberId === peerMemberId) {
    throw invalid("You cannot swap a shift with yourself.");
  }

  const peer = await findMemberWithBranches(ctx.db, orgId, { memberId: peerMemberId });
  if (!peer) throw invalid("Selected colleague is not active in this organization.");
  if (peer.role !== requester.role) {
    throw denied("Shift swaps are only allowed between members with the same role.");
  }
  const sharedBranch = sharedBranchOf(requester, peer);
  if (!sharedBranch) {
    throw denied("Shift swaps are only allowed between colleagues who share access to the same branch.");
  }

  const [reqShift, peerShift] = await Promise.all([
    resolveScheduledShift(ctx.db, requester, workDate),
    resolveScheduledShift(ctx.db, peer, workDate),
  ]);
  if (reqShift.shiftHours === peerShift.shiftHours) {
    throw invalid("Both shifts already have the same hours on this date.");
  }

  const duplicatePending = await selectOne<{ id: string }>(
    ctx.db,
    `SELECT id FROM shift_swap_request
      WHERE organization_id = $1 AND work_date = $2::date
        AND status IN ('pending_peer', 'pending_manager')
        AND ((requester_member_id = $3 AND peer_member_id = $4)
          OR (requester_member_id = $4 AND peer_member_id = $3))
      LIMIT 1`,
    [orgId, workDate, requester.memberId, peer.memberId],
  );
  if (duplicatePending) {
    throw conflict("A pending shift swap request already exists for this date and colleague.");
  }

  await Promise.all([
    checkMemberConflicts(ctx.db, orgId, requester, workDate, peerShift.window),
    checkMemberConflicts(ctx.db, orgId, peer, workDate, reqShift.window),
  ]);

  const creation = creationKey(ctx.actor, vars, {
    orgId,
    workDate,
    requesterMemberId: requester.memberId,
    peerMemberId: peer.memberId,
    reason,
  });

  let created = false;
  const submitted = await idempotentCreate(
    ctx.db,
    creation,
    priorSwap,
    () =>
      ctx.db.transaction(async (tx) => {
        const { id } = await insertReturningId(tx, "shift_swap_request", [
          ["organization_id", orgId],
          ["work_date", workDate, "date"],
          ["requester_member_id", requester.memberId],
          ["requester_uid", requester.uid],
          ["requester_name", requester.fullName],
          ["requester_role", requester.role],
          ["requester_branch_id", sharedBranch.id],
          ["requester_branch_name", sharedBranch.name],
          ["requester_shift_hours", reqShift.shiftHours],
          ["requester_daily_hours", reqShift.dailyHours],
          ["peer_member_id", peer.memberId],
          ["peer_uid", peer.uid],
          ["peer_name", peer.fullName],
          ["peer_role", peer.role],
          ["peer_branch_id", sharedBranch.id],
          ["peer_branch_name", sharedBranch.name],
          ["peer_shift_hours", peerShift.shiftHours],
          ["peer_daily_hours", peerShift.dailyHours],
          ["reason", reason],
          ["status", "pending_peer"],
          ["creation_request_key", creation?.key ?? null],
          ["creation_fingerprint", creation?.fingerprint ?? null],
          ["created_at", raw("now()")],
          ["updated_at", raw("now()")],
        ]);
        const shiftSwap = (await loadSwap(tx, id))!;
        created = true;
        return { shiftSwap };
      }),
  );

  if (created) {
    const swap = (submitted as { shiftSwap: SwapRow }).shiftSwap;
    await pushTo(
      { db: ctx.db, notifier: ctx.notifier },
      () => recipientFor(ctx.db, peer.uid),
      msg.shiftSwapRequested(
        requester.fullName,
        workDate,
        reqShift.shiftHours,
        peerShift.shiftHours,
        swap.id,
      ),
    );
  }
  return submitted;
};

/**
 * RespondShiftSwapByPeer:
 * The requested peer accepts or declines while status is `pending_peer`.
 * If accepted and manager approval is NOT required, it transitions directly to `approved`.
 */
const respondShiftSwapByPeer = async (ctx: OperationContext, vars: Row) => {
  requireRole(ctx.actor, ["employee", "branchManager"]);
  const orgId = organizationOf(ctx.actor);
  const policy = await policyOf(ctx, orgId);
  if (!policy.allowShiftSwaps) {
    throw precondition("Shift swaps are not enabled for this organization.");
  }

  const id = reqId(vars, "id");
  const decision = reqEnum(vars, "decision", PEER_DECISIONS);
  const note = optText(vars, "note", 300)?.trim() || null;

  const existing = await loadSwap(ctx.db, id);
  if (!existing || existing.organizationId !== orgId) {
    throw invalid("Shift swap request was not found.");
  }
  if (existing.peerUid !== ctx.actor.uid) {
    throw denied("Only the requested colleague can respond to this shift swap.");
  }
  if (existing.status === "expired") {
    throw precondition("This shift swap request has expired.");
  }
  if (existing.status !== "pending_peer") {
    throw precondition("This shift swap request is no longer awaiting your response.");
  }

  if (decision === "decline") {
    await ctx.db.query(
      `UPDATE shift_swap_request
          SET status = 'declined_peer',
              peer_responded_at = now(),
              peer_response_note = $2,
              updated_at = now()
        WHERE id = $1`,
      [id, note],
    );
    await pushTo(
      { db: ctx.db, notifier: ctx.notifier },
      () => recipientFor(ctx.db, existing.requesterUid),
      msg.shiftSwapPeerDeclined(existing.peerName, existing.workDate, id),
    );
    return { shiftSwap: (await loadSwap(ctx.db, id))! };
  }

  const [requesterProfile, peerProfile] = await Promise.all([
    findMemberWithBranches(ctx.db, orgId, { memberId: existing.requesterMemberId }),
    findMemberWithBranches(ctx.db, orgId, { memberId: existing.peerMemberId }),
  ]);
  if (!requesterProfile || !peerProfile || !sharedBranchOf(requesterProfile, peerProfile)) {
    throw denied("Shift swaps are only allowed between colleagues who share access to the same branch.");
  }

  const peerWindow = windowFromShiftHours(
    existing.workDate,
    existing.peerShiftHours,
    Number(existing.peerDailyHours),
  );
  const requesterWindow = windowFromShiftHours(
    existing.workDate,
    existing.requesterShiftHours,
    Number(existing.requesterDailyHours),
  );
  await Promise.all([
    checkMemberConflicts(
      ctx.db,
      orgId,
      {
        memberId: existing.requesterMemberId,
        uid: existing.requesterUid,
        fullName: existing.requesterName,
      },
      existing.workDate,
      peerWindow,
      id,
    ),
    checkMemberConflicts(
      ctx.db,
      orgId,
      {
        memberId: existing.peerMemberId,
        uid: existing.peerUid,
        fullName: existing.peerName,
      },
      existing.workDate,
      requesterWindow,
      id,
    ),
  ]);

  const nextStatus = policy.requireManagerApproval ? "pending_manager" : "approved";
  await ctx.db.query(
    `UPDATE shift_swap_request
        SET status = $2,
            peer_responded_at = now(),
            peer_response_note = $3,
            updated_at = now()
      WHERE id = $1`,
    [id, nextStatus, note],
  );

  if (nextStatus === "approved") {
    await Promise.all([
      pushTo(
        { db: ctx.db, notifier: ctx.notifier },
        () => recipientFor(ctx.db, existing.requesterUid),
        msg.shiftSwapApproved(existing.workDate, id),
      ),
      pushTo(
        { db: ctx.db, notifier: ctx.notifier },
        () => recipientFor(ctx.db, existing.peerUid),
        msg.shiftSwapApproved(existing.workDate, id),
      ),
    ]);
  } else {
    const branchIds = Array.from(
      new Set([existing.requesterBranchId, existing.peerBranchId]),
    );
    await pushTo(
      { db: ctx.db, notifier: ctx.notifier },
      async () => {
        const groups = await Promise.all(
          branchIds.map((branchId) => managersOf(ctx.db, orgId, branchId)),
        );
        const seen = new Set<string>();
        return groups.flat().filter((r) => {
          if (seen.has(r.uid)) return false;
          seen.add(r.uid);
          return true;
        });
      },
      msg.shiftSwapAwaitingManager(
        existing.requesterName,
        existing.peerName,
        existing.workDate,
        id,
      ),
    );
  }

  return { shiftSwap: (await loadSwap(ctx.db, id))! };
};

/**
 * ReviewShiftSwapByManager:
 * A branch manager (of either branch) or org admin approves or rejects while
 * status is `pending_manager`.
 */
const reviewShiftSwapByManager = async (ctx: OperationContext, vars: Row) => {
  requireRole(ctx.actor, ["branchManager", "orgAdmin"]);
  const orgId = organizationOf(ctx.actor);
  const policy = await policyOf(ctx, orgId);
  if (!policy.allowShiftSwaps) {
    throw precondition("Shift swaps are not enabled for this organization.");
  }

  const id = reqId(vars, "id");
  const decision = reqEnum(vars, "decision", MANAGER_DECISIONS);
  const note = optText(vars, "note", 300)?.trim() || null;

  const existing = await loadSwap(ctx.db, id);
  if (!existing || existing.organizationId !== orgId) {
    throw invalid("Shift swap request was not found.");
  }
  if (ctx.actor.role === "branchManager") {
    const activeBranchId = reqId(vars, "activeBranchId");
    await requireManagedBranch(ctx.db, ctx.actor, activeBranchId);
    if (
      activeBranchId !== existing.requesterBranchId &&
      activeBranchId !== existing.peerBranchId
    ) {
      throw denied("You can only review shift swaps involving your active branch.");
    }
    if (
      existing.requesterUid === ctx.actor.uid ||
      existing.peerUid === ctx.actor.uid
    ) {
      throw denied("You cannot approve or reject your own shift swap.");
    }
  }
  if (existing.status === "expired") {
    throw precondition("This shift swap request has expired.");
  }
  if (existing.status !== "pending_manager") {
    throw precondition("This shift swap request is not awaiting manager approval.");
  }

  const reviewer = await selectOne<{ fullName: string }>(
    ctx.db,
    `SELECT full_name AS "fullName" FROM organization_member
      WHERE auth_uid = $1 AND organization_id = $2 LIMIT 1`,
    [ctx.actor.uid, orgId],
  );
  const managerName = reviewer?.fullName ?? ctx.actor.uid;

  if (decision === "reject") {
    await ctx.db.query(
      `UPDATE shift_swap_request
          SET status = 'rejected_manager',
              manager_uid = $2,
              manager_name = $3,
              manager_responded_at = now(),
              manager_response_note = $4,
              updated_at = now()
        WHERE id = $1`,
      [id, ctx.actor.uid, managerName, note],
    );
    await Promise.all([
      pushTo(
        { db: ctx.db, notifier: ctx.notifier },
        () => recipientFor(ctx.db, existing.requesterUid),
        msg.shiftSwapRejectedByManager(existing.workDate, id),
      ),
      pushTo(
        { db: ctx.db, notifier: ctx.notifier },
        () => recipientFor(ctx.db, existing.peerUid),
        msg.shiftSwapRejectedByManager(existing.workDate, id),
      ),
    ]);
    return { shiftSwap: (await loadSwap(ctx.db, id))! };
  }

  const [requesterProfile, peerProfile] = await Promise.all([
    findMemberWithBranches(ctx.db, orgId, { memberId: existing.requesterMemberId }),
    findMemberWithBranches(ctx.db, orgId, { memberId: existing.peerMemberId }),
  ]);
  if (!requesterProfile || !peerProfile || !sharedBranchOf(requesterProfile, peerProfile)) {
    throw denied("Shift swaps are only allowed between colleagues who share access to the same branch.");
  }

  const peerWindow = windowFromShiftHours(
    existing.workDate,
    existing.peerShiftHours,
    Number(existing.peerDailyHours),
  );
  const requesterWindow = windowFromShiftHours(
    existing.workDate,
    existing.requesterShiftHours,
    Number(existing.requesterDailyHours),
  );
  await Promise.all([
    checkMemberConflicts(
      ctx.db,
      orgId,
      {
        memberId: existing.requesterMemberId,
        uid: existing.requesterUid,
        fullName: existing.requesterName,
      },
      existing.workDate,
      peerWindow,
      id,
    ),
    checkMemberConflicts(
      ctx.db,
      orgId,
      {
        memberId: existing.peerMemberId,
        uid: existing.peerUid,
        fullName: existing.peerName,
      },
      existing.workDate,
      requesterWindow,
      id,
    ),
  ]);

  await ctx.db.query(
    `UPDATE shift_swap_request
        SET status = 'approved',
            manager_uid = $2,
            manager_name = $3,
            manager_responded_at = now(),
            manager_response_note = $4,
            updated_at = now()
      WHERE id = $1`,
    [id, ctx.actor.uid, managerName, note],
  );
  await Promise.all([
    pushTo(
      { db: ctx.db, notifier: ctx.notifier },
      () => recipientFor(ctx.db, existing.requesterUid),
      msg.shiftSwapApproved(existing.workDate, id),
    ),
    pushTo(
      { db: ctx.db, notifier: ctx.notifier },
      () => recipientFor(ctx.db, existing.peerUid),
      msg.shiftSwapApproved(existing.workDate, id),
    ),
  ]);
  return { shiftSwap: (await loadSwap(ctx.db, id))! };
};

/**
 * CancelShiftSwapRequest:
 * Requester may cancel while status is `pending_peer` or `pending_manager`.
 */
const cancelShiftSwapRequest = async (ctx: OperationContext, vars: Row) => {
  requireRole(ctx.actor, ["employee", "branchManager"]);
  const orgId = organizationOf(ctx.actor);
  const id = reqId(vars, "id");

  const existing = await loadSwap(ctx.db, id);
  if (!existing || existing.organizationId !== orgId) {
    throw invalid("Shift swap request was not found.");
  }
  if (existing.requesterUid !== ctx.actor.uid) {
    throw denied("Only the requester can cancel this shift swap.");
  }
  if (existing.status !== "pending_peer" && existing.status !== "pending_manager") {
    throw precondition("Only pending shift swap requests can be cancelled.");
  }

  await ctx.db.query(
    `UPDATE shift_swap_request
        SET status = 'cancelled',
            cancelled_by_uid = $2,
            cancelled_at = now(),
            updated_at = now()
      WHERE id = $1`,
    [id, ctx.actor.uid],
  );
  await pushTo(
    { db: ctx.db, notifier: ctx.notifier },
    () => recipientFor(ctx.db, existing.peerUid),
    msg.shiftSwapCancelled(existing.requesterName, existing.workDate, id),
  );
  return { shiftSwap: (await loadSwap(ctx.db, id))! };
};

export const shiftSwapOps: OperationRegistry = {
  ListShiftSwapRequests: listShiftSwapRequests,
  ListShiftSwapPeers: listShiftSwapPeers,
  CreateShiftSwapRequest: createShiftSwapRequest,
  RespondShiftSwapByPeer: respondShiftSwapByPeer,
  ReviewShiftSwapByManager: reviewShiftSwapByManager,
  CancelShiftSwapRequest: cancelShiftSwapRequest,
};

import { denied, invalid, precondition, conflict } from "../../errors";
import type { Actor } from "../../auth/roles";
import type { SqlExecutor } from "../../db/executor";
import { loadScheduleSpans } from "../../attendance/attendanceStore";
import { addDays, shiftOn } from "../../attendance/shiftWindow";
import { workDateString } from "../../time/workDate";
import { requireActiveBranch, requireBranchManagerContext, requireManagedBranch, requireRole } from "../authz";
import { creationKey, idempotentCreate } from "../idempotency";
import type { OperationContext, OperationRegistry } from "../operation";
import { insertReturningId, paged, Query, raw, selectOne } from "../sql";
import { reqEnum } from "../../util/input";
import { optEnum, optText, pageVars, reqId } from "../vars";
import { reqInstant } from "./attendanceReview";
import * as msg from "../../notifications/messages";
import { pushTo } from "../../notifications/notify";
import { managersOf, recipientFor } from "../../notifications/recipients";

type Row = Record<string, unknown>;

/** Shortest and longest overtime window. */
const MIN_WINDOW_MINUTES = 15;
const MAX_WINDOW_MINUTES = 16 * 60;
const MINUTE_MS = 60_000;

const DECISIONS = ["accept", "decline"] as const;
const STATUSES = ["pending", "accepted", "declined", "cancelled", "expired"] as const;

/** A pending request whose window has started can no longer be answered: it shows as expired. */
const STATUS = `CASE WHEN r.status = 'pending' AND r.start_at <= now() THEN 'expired' ELSE r.status END`;

const COLUMNS = `r.id, r.organization_id AS "organizationId", r.branch_id AS "branchId",
  r.branch_name AS "branchName", r.employee_member_id AS "employeeMemberId",
  r.employee_uid AS "employeeUid", r.employee_name AS "employeeName",
  r.start_at AS "startAt", r.end_at AS "endAt", r.reason, ${STATUS} AS status,
  r.initiated_by AS "initiatedBy", r.requested_by_uid AS "requestedByUid",
  r.requested_by_name AS "requestedByName", r.requested_by_role AS "requestedByRole",
  r.responded_by_uid AS "respondedByUid", r.responded_by_name AS "respondedByName",
  r.responded_at AS "respondedAt", r.response_note AS "responseNote",
  r.created_at AS "createdAt", r.updated_at AS "updatedAt"`;

interface RequestRow extends Row {
  id: string;
  organizationId: string;
  branchId: string;
  employeeUid: string;
  employeeName: string;
  startAt: string;
  endAt: string;
  status: string;
  initiatedBy: "employee" | "manager";
  requestedByUid: string;
}

interface Member {
  id: string;
  uid: string;
  fullName: string;
}

async function loadRequest(db: SqlExecutor, id: string): Promise<RequestRow | null> {
  return selectOne<RequestRow>(db, `SELECT ${COLUMNS} FROM overtime_request r WHERE r.id = $1`, [id]);
}

async function priorRequest(db: SqlExecutor, key: string) {
  const prior = await selectOne<{ id: string; fingerprint: string | null }>(
    db,
    `SELECT id, creation_fingerprint AS fingerprint FROM overtime_request WHERE creation_request_key = $1`,
    [key],
  );
  if (!prior) return null;
  const overtimeRequest = await loadRequest(db, prior.id);
  return overtimeRequest ? { fingerprint: prior.fingerprint, result: { overtimeRequest } } : null;
}

function organizationOf(actor: Actor): string {
  if (!actor.organizationId) throw denied("Organization context is required.");
  return actor.organizationId;
}

/** The actor's own member row (their name for the record). */
async function findMe(db: SqlExecutor, actor: Actor): Promise<Member> {
  const me = await selectOne<Member>(
    db,
    `SELECT id, auth_uid AS uid, full_name AS "fullName" FROM organization_member
      WHERE auth_uid = $1 AND organization_id = $2 LIMIT 1`,
    [actor.uid, organizationOf(actor)],
  );
  if (!me) throw denied("Your organization profile could not be found.");
  return me;
}

/** A manager's scope on a branch: the branch they manage, active, and (Branch Managers) the active one. */
async function requireManagerBranch(
  db: SqlExecutor,
  actor: Actor,
  vars: Row,
  branchId: string,
): Promise<string> {
  const branch = await requireManagedBranch(db, actor, branchId);
  if (branch.organizationId !== organizationOf(actor)) throw denied();
  requireBranchManagerContext(actor, vars, branchId, "Use an active branch you manage.");
  return (await requireActiveBranch(db, branchId, actor.organizationId, () => denied("Branch is not active."))).name;
}

/** An active employee assigned to [branchId]. */
async function requireBranchEmployee(
  db: SqlExecutor,
  organizationId: string,
  branchId: string,
  memberId: string,
): Promise<Member> {
  const employee = await selectOne<Member>(
    db,
    `SELECT m.id, m.auth_uid AS uid, m.full_name AS "fullName"
       FROM organization_member m
       JOIN user_branch_assignment a ON a.member_id = m.id
      WHERE m.id = $1 AND m.organization_id = $2 AND a.branch_id = $3
        AND m.role = 'employee' AND m.status = 'active' AND m.auth_uid IS NOT NULL
      LIMIT 1`,
    [memberId, organizationId, branchId],
  );
  if (!employee) throw invalid("Choose an active employee of this branch.");
  return employee;
}

/** The window must be in the future, a sensible length and clear of the employee's shift. */
async function validateWindow(
  db: SqlExecutor,
  employee: Member,
  startAt: Date,
  endAt: Date,
  now: Date,
): Promise<void> {
  if (startAt.getTime() <= now.getTime()) throw invalid("Overtime must be agreed before it starts.");
  const minutes = (endAt.getTime() - startAt.getTime()) / MINUTE_MS;
  if (minutes < MIN_WINDOW_MINUTES) throw invalid(`Overtime must be at least ${MIN_WINDOW_MINUTES} minutes.`);
  if (minutes > MAX_WINDOW_MINUTES) throw invalid(`Overtime cannot be longer than ${MAX_WINDOW_MINUTES / 60} hours.`);
  // Overtime is time beyond the shift, so it cannot overlap the scheduled shift
  // of any day it touches (the day before too: a night shift runs past midnight).
  const first = workDateString(startAt);
  const last = workDateString(endAt);
  const spans = [
    ...await loadScheduleSpans(db, employee.id, first),
    ...(last === first ? [] : await loadScheduleSpans(db, employee.id, last)),
  ];
  for (let date = addDays(first, -1); date <= last; date = addDays(date, 1)) {
    const shift = shiftOn(spans, date);
    if (shift && shift.startAt < endAt && shift.endAt > startAt) {
      throw invalid("Overtime cannot overlap the employee's scheduled shift.");
    }
  }
}

/** Another live request of the employee already covers part of the window. */
async function assertNoOverlap(db: SqlExecutor, employeeUid: string, startAt: Date, endAt: Date): Promise<void> {
  const clash = await selectOne<{ id: string }>(
    db,
    `SELECT id FROM overtime_request r
      WHERE r.employee_uid = $1 AND r.status IN ('pending', 'accepted')
        AND NOT (r.status = 'pending' AND r.start_at <= now())
        AND r.start_at < $3::timestamptz AND r.end_at > $2::timestamptz
      LIMIT 1`,
    [employeeUid, startAt.toISOString(), endAt.toISOString()],
  );
  if (clash) throw conflict("The employee already has an overtime request in this period.");
}

/** Whether [actor] may decide or cancel on the manager side of [request]. */
function assertManagesRequest(actor: Actor, vars: Row, request: RequestRow): void {
  if (actor.role === "orgAdmin" && actor.organizationId === request.organizationId) return;
  if (
    actor.role === "branchManager" &&
    actor.organizationId === request.organizationId &&
    actor.branchIds.includes(request.branchId)
  ) {
    requireBranchManagerContext(actor, vars, request.branchId, "Use an active branch you manage.");
    return;
  }
  throw denied("Overtime request not found or access denied.");
}

const isEmployeeOf = (actor: Actor, request: RequestRow): boolean =>
  actor.role === "employee" && request.employeeUid === actor.uid &&
  request.organizationId === actor.organizationId;

async function listRequests(db: SqlExecutor, actor: Actor, vars: Row): Promise<unknown> {
  const { limit, offset } = pageVars(vars);
  const q = new Query();
  if (actor.role === "employee") {
    q.eq("r.employee_uid", actor.uid).eq("r.organization_id", organizationOf(actor));
  } else if (actor.role === "orgAdmin") {
    q.eq("r.organization_id", organizationOf(actor));
    const branchId = vars.branchId == null ? undefined : reqId(vars, "branchId");
    if (branchId) {
      const branch = await requireManagedBranch(db, actor, branchId);
      if (branch.organizationId !== actor.organizationId) throw denied();
    }
    q.eq("r.branch_id", branchId);
  } else if (actor.role === "branchManager") {
    const branchId = reqId(vars, "activeBranchId");
    await requireManagerBranch(db, actor, vars, branchId);
    q.eq("r.branch_id", branchId);
  } else {
    throw denied();
  }
  const status = optEnum(vars, "status", STATUSES);
  if (status) q.and(`${STATUS} = ${q.bind(status)}`);
  const { rows, total } = await paged<RequestRow>(db, {
    columns: COLUMNS,
    from: "overtime_request r",
    q,
    orderBy: `(${STATUS} = 'pending') DESC, r.start_at DESC, r.id DESC`,
    limit,
    offset,
  });
  return { overtimeRequests: rows, total };
}

async function createRequest({ db, actor, notifier }: OperationContext, vars: Row): Promise<unknown> {
  requireRole(actor, ["employee", "orgAdmin", "branchManager"]);
  const organizationId = organizationOf(actor);
  const branchId = reqId(vars, "branchId");
  const startAt = reqInstant(vars, "startAt");
  const endAt = reqInstant(vars, "endAt");
  if (endAt.getTime() <= startAt.getTime()) throw invalid("Overtime must end after it starts.");
  const reason = (optText(vars, "reason", 500) ?? "").trim();
  if (!reason) throw invalid("Say why the overtime is needed.");
  const fromEmployee = actor.role === "employee";
  const employeeMemberId = fromEmployee ? undefined : reqId(vars, "employeeMemberId");
  const creation = creationKey(actor, vars, {
    branchId, employeeMemberId, startAt: startAt.toISOString(), endAt: endAt.toISOString(), reason,
  });
  let created = false;
  const submitted = await idempotentCreate(db, creation, priorRequest, () => db.transaction(async (tx) => {
    let branchName: string;
    let employee: Member;
    const me = await findMe(tx, actor);
    if (fromEmployee) {
      if (!actor.branchIds.includes(branchId)) throw denied("Branch not found or access denied.");
      branchName = (await requireActiveBranch(tx, branchId, organizationId)).name;
      employee = me;
    } else {
      branchName = await requireManagerBranch(tx, actor, vars, branchId);
      employee = await requireBranchEmployee(tx, organizationId, branchId, employeeMemberId!);
    }
    await tx.query(`SELECT pg_advisory_xact_lock(hashtext($1))`, [`overtime:${employee.uid}`]);
    await validateWindow(tx, employee, startAt, endAt, new Date());
    await assertNoOverlap(tx, employee.uid, startAt, endAt);
    const { id } = await insertReturningId(tx, "overtime_request", [
      ["organization_id", organizationId],
      ["branch_id", branchId],
      ["branch_name", branchName],
      ["employee_member_id", employee.id],
      ["employee_uid", employee.uid],
      ["employee_name", employee.fullName],
      ["start_at", startAt.toISOString(), "timestamptz"],
      ["end_at", endAt.toISOString(), "timestamptz"],
      ["reason", reason],
      ["initiated_by", fromEmployee ? "employee" : "manager"],
      ["requested_by_uid", actor.uid],
      ["requested_by_name", me.fullName],
      ["requested_by_role", actor.role],
      ["creation_request_key", creation?.key],
      ["creation_fingerprint", creation?.fingerprint],
      ["created_at", raw("now()")],
      ["updated_at", raw("now()")],
    ]);
    const overtimeRequest = await loadRequest(tx, id);
    if (!overtimeRequest) throw denied("Overtime request could not be loaded.");
    created = true;
    return { overtimeRequest };
  }));
  if (created) {
    const request = (submitted as { overtimeRequest: RequestRow }).overtimeRequest;
    const when = msg.formatOvertimeWindow(new Date(request.startAt), new Date(request.endAt));
    if (fromEmployee) {
      await pushTo({ db, notifier },
        () => managersOf(db, organizationId, branchId, { excludeUid: actor.uid }),
        msg.overtimeAskedByEmployee(request.employeeName, when, request.id));
    } else {
      await pushTo({ db, notifier }, () => recipientFor(db, request.employeeUid),
        msg.overtimeAskedOfEmployee(request.requestedByName as string, when, request.id));
    }
  }
  return submitted;
}

async function respond({ db, actor, notifier }: OperationContext, vars: Row): Promise<unknown> {
  requireRole(actor, ["employee", "orgAdmin", "branchManager"]);
  const id = reqId(vars, "id");
  const decision = reqEnum(vars, "decision", DECISIONS);
  const note = optText(vars, "note", 500)?.trim() || null;
  const request = await loadRequest(db, id);
  if (!request) throw denied("Overtime request not found or access denied.");
  // The side that did not ask answers: the employee for a manager's request,
  // a manager of the branch for the employee's.
  if (request.initiatedBy === "manager") {
    if (!isEmployeeOf(actor, request)) throw denied("Overtime request not found or access denied.");
  } else {
    assertManagesRequest(actor, vars, request);
  }
  const me = await findMe(db, actor);
  const rows = await db.query<{ id: string }>(
    `UPDATE overtime_request
        SET status = $2, responded_by_uid = $3, responded_by_name = $4,
            responded_at = now(), response_note = $5, updated_at = now()
      WHERE id = $1 AND status = 'pending' AND start_at > now()
      RETURNING id`,
    [id, decision === "accept" ? "accepted" : "declined", actor.uid, me.fullName, note],
  );
  if (!rows[0]) {
    throw precondition(
      request.status === "expired"
        ? "This overtime has already started, so it can no longer be answered."
        : "This overtime request has already been answered or cancelled.",
    );
  }
  const overtimeRequest = (await loadRequest(db, id))!;
  await pushTo({ db, notifier }, () => recipientFor(db, request.requestedByUid),
    msg.overtimeDecided(
      decision === "accept",
      me.fullName,
      msg.formatOvertimeWindow(new Date(request.startAt), new Date(request.endAt)),
      id,
    ));
  return { overtimeRequest };
}

async function cancel({ db, actor, notifier }: OperationContext, vars: Row): Promise<unknown> {
  requireRole(actor, ["employee", "orgAdmin", "branchManager"]);
  const id = reqId(vars, "id");
  const request = await loadRequest(db, id);
  if (!request) throw denied("Overtime request not found or access denied.");
  const byEmployee = isEmployeeOf(actor, request);
  if (!byEmployee) assertManagesRequest(actor, vars, request);
  const me = await findMe(db, actor);
  const rows = await db.query<{ id: string }>(
    `UPDATE overtime_request
        SET status = 'cancelled', responded_by_uid = $2, responded_by_name = $3,
            responded_at = now(), updated_at = now()
      WHERE id = $1 AND status IN ('pending', 'accepted') AND start_at > now()
      RETURNING id`,
    [id, actor.uid, me.fullName],
  );
  if (!rows[0]) {
    throw precondition(
      request.status === "expired" || new Date(request.startAt).getTime() <= Date.now()
        ? "This overtime has already started, so it can no longer be cancelled."
        : "This overtime request is already closed.",
    );
  }
  const overtimeRequest = (await loadRequest(db, id))!;
  const when = msg.formatOvertimeWindow(new Date(request.startAt), new Date(request.endAt));
  const message = msg.overtimeCancelled(me.fullName, when, id);
  if (byEmployee) {
    await pushTo({ db, notifier },
      () => managersOf(db, request.organizationId, request.branchId, { excludeUid: actor.uid }), message);
  } else {
    await pushTo({ db, notifier }, () => recipientFor(db, request.employeeUid), message);
  }
  return { overtimeRequest };
}

/**
 * Overtime agreed beforehand. A manager asks an employee (the employee
 * accepts or declines) or an employee asks (a manager of the branch decides),
 * always before the window starts. Accepted windows are what attendance counts
 * as paid overtime when a session is closed (see recomputeDayOvertime).
 */
export const overtimeRequestOps: OperationRegistry = {
  ListOvertimeRequests: ({ db, actor }, vars) => listRequests(db, actor, vars),
  CreateOvertimeRequest: createRequest,
  RespondToOvertimeRequest: respond,
  CancelOvertimeRequest: cancel,
};


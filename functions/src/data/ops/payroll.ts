import { getFirestore, type DocumentData, type Query } from "firebase-admin/firestore";
import { denied, invalid, notFound } from "../../errors";
import type { Actor } from "../../auth/roles";
import type { SqlExecutor } from "../../db/executor";
import { loadEmploymentDates, loadLeaveHistory, loadLeavePolicy, ledgerInput } from "../../leave/leavePolicyStore";
import { leaveLedger } from "../../payroll/leaveLedger";
import { calculatePayroll, type PayrollLeaveDay, type CompensationVersion, type PayrollAttendanceSession, type PayrollCalculation, type ScheduleVersion } from "../../payroll/calculatePayroll";
import { findActiveBranch, requireActiveBranch, requireRole } from "../authz";
import type { OperationRegistry } from "../operation";
import { reqId } from "../vars";
import { reqString } from "../../util/input";
import { weeklyDaysOffFrom } from "../../util/weeklyDaysOff";
import { DEFAULT_ATTENDANCE_TIMING } from "../../attendance/sessionPolicy";

type Row = Record<string, unknown>;
interface MemberRow extends Row {
  id: string;
  authUid: string;
  fullName: string;
  role: string;
  employeeCode?: string | null;
}
interface PayrollSummaryRow {
  employeeCount: number;
  availableCount: number;
  scheduledHours: number;
  payableHours: number;
  actualHours: number;
  scheduledWorkdays: number;
  payableWorkdays: number;
  paidLeaveDays: number;
  unpaidLeaveDays: number;
  unpaidLeaveImpact: number;
  overtimeHours: number;
  approvedOvertimeHours: number;
  overtimePay: number;
  dayBasedPay: number;
  hourBasedPay: number;
  basePay: number;
  grossPay: number;
}
interface ScheduleRow extends Row {
  memberId: string;
  effectiveFrom: string | Date;
  effectiveTo: string | Date | null;
  dailyWorkHours: number | string;
  weeklyDaysOff: number[];
}
interface CompensationRow extends Row {
  memberId: string;
  effectiveFrom: string | Date;
  effectiveTo: string | Date | null;
  monthlySalary: number | string;
}
/** Roles an Org Admin pays: employees and Branch Managers. */
const PAID_STAFF_ROLES: readonly string[] = ["employee", "branchManager"];

export type PayrollViewName = "self" | "employee" | "branchSummary" | "organizationSummary";

/**
 * The members a payslip view covers, from the caller's scoped members:
 * - self: the caller;
 * - employee: one selected payslip. Org Admins may pick employees and Branch
 *   Managers; a Branch Manager only employees of their active branch;
 * - branchSummary (Branch Manager): the branch's employees;
 * - organizationSummary (Org Admin): employees and Branch Managers.
 */
export function membersForView<T extends { id: string; authUid: string; role: string }>(
  actor: Actor,
  view: PayrollViewName,
  members: readonly T[],
  selectedMemberId?: string,
): T[] {
  switch (view) {
    case "self":
      return members.filter((member) => member.authUid === actor.uid);
    case "employee": {
      if (actor.role !== "orgAdmin" && actor.role !== "branchManager") throw denied();
      const visibleRoles = actor.role === "orgAdmin" ? PAID_STAFF_ROLES : ["employee"];
      const selected = members.find((member) =>
        member.id === selectedMemberId && visibleRoles.includes(member.role));
      if (!selected) throw denied("Employee payslip is outside your authorized scope.");
      return [selected];
    }
    case "branchSummary":
      if (actor.role !== "branchManager") throw denied();
      return members.filter((member) => member.role === "employee");
    case "organizationSummary":
      if (actor.role !== "orgAdmin") throw denied();
      return members.filter((member) => PAID_STAFF_ROLES.includes(member.role));
  }
}

export const payrollOps: OperationRegistry = {
  GetMonthlyPayroll: async ({ db, actor }, vars) => {
    const month = reqString(vars, "month", 7, 7);
    if (!/^\d{4}-(0[1-9]|1[0-2])$/.test(month)) {
      throw invalid("month must use YYYY-MM format.");
    }
    const { monthStart, nextMonth } = monthBounds(month);
    const view = typeof vars.view === "string" ? vars.view : "self";
    if (!["self", "employee", "branchSummary", "organizationSummary"].includes(view)) {
      throw invalid("Unknown payslip view.");
    }
    const selectedMemberId = view === "employee" ? reqId(vars, "selectedMemberId") : undefined;
    const members = membersForView(actor, view as PayrollViewName,
      await payrollMembers(db, actor, view as PayrollViewName, vars, selectedMemberId), selectedMemberId);
    const isSummaryView =
      view === "branchSummary" || view === "organizationSummary";
    if (members.length === 0) {
      const settings = await getFirestore().collection("organization_settings")
        .doc(actor.organizationId!).get();
      const basis = settings.get("payCalculationBasis");
      let branchSummaries: (PayrollSummaryRow & { branchId: string; branchName: string })[] = [];
      if (view === "branchSummary") {
        const branch = await findActiveBranch(
          db,
          reqId(vars, "activeBranchId"),
          actor.organizationId,
        );
        branchSummaries = (branch ? [branch] : []).map((branch) => ({
          branchId: branch.id,
          branchName: branch.name,
          ...emptySummary(),
        }));
      } else if (view === "organizationSummary") {
        const branches = await db.query<{ id: string; name: string }>(
          `SELECT id, name FROM branch
            WHERE organization_id = $1 AND status = 'active'
            ORDER BY name`,
          [actor.organizationId],
        );
        branchSummaries = branches.map((branch) => ({
          branchId: branch.id,
          branchName: branch.name,
          ...emptySummary(),
        }));
      }
      return {
        month,
        basis: basis === "workdays" ? "workdays" : "hours",
        overtimeEnabled: settings.get("overtimeEnabled") === true,
        paySlips: [],
        summary: isSummaryView ? emptySummary() : null,
        branchSummaries,
      };
    }

    const memberIds = members.map((member) => member.id);
    const monthEnd = lastDayOf(month);
    const [schedules, compensations, policy, leaveHistory, employment, attendance, settings] = await Promise.all([
      db.query<ScheduleRow>(
        `SELECT member_id AS "memberId", to_char(effective_from, 'YYYY-MM-DD') AS "effectiveFrom",
                CASE WHEN effective_to IS NULL THEN NULL ELSE to_char(effective_to, 'YYYY-MM-DD') END AS "effectiveTo",
                daily_work_hours AS "dailyWorkHours",
                weekly_days_off AS "weeklyDaysOff"
           FROM employee_schedule_history
          WHERE member_id = ANY($1::text[]) AND effective_from < $3::date
            AND (effective_to IS NULL OR effective_to > $2::date)
          ORDER BY member_id, effective_from`,
        [memberIds, monthStart, nextMonth],
      ),
      db.query<CompensationRow>(
        `SELECT member_id AS "memberId", to_char(effective_from, 'YYYY-MM-DD') AS "effectiveFrom",
                CASE WHEN effective_to IS NULL THEN NULL ELSE to_char(effective_to, 'YYYY-MM-DD') END AS "effectiveTo",
                monthly_salary AS "monthlySalary"
           FROM employee_compensation_history
          WHERE member_id = ANY($1::text[]) AND effective_from < $3::date
            AND (effective_to IS NULL OR effective_to > $2::date)
          ORDER BY member_id, effective_from`,
        [memberIds, monthStart, nextMonth],
      ),
      loadLeavePolicy(db, actor.organizationId!),
      loadLeaveHistory(db, actor.organizationId!, memberIds, monthEnd),
      loadEmploymentDates(members.map((member) => member.authUid)),
      attendanceForScope(actor, members, monthStart, nextMonth),
      getFirestore().collection("organization_settings").doc(actor.organizationId!).get(),
    ]);
    const basis = settings.get("payCalculationBasis") === "workdays" ? "workdays" : "hours";
    const overtimeEnabled = settings.get("overtimeEnabled") === true;

    const schedulesByMember = new Map<string, ReturnType<typeof scheduleVersion>[]>();
    for (const row of schedules) {
      const list = schedulesByMember.get(row.memberId) ?? [];
      list.push(scheduleVersion(row));
      schedulesByMember.set(row.memberId, list);
    }
    const compensationsByMember = new Map<string, ReturnType<typeof compensationVersion>[]>();
    for (const row of compensations) {
      const list = compensationsByMember.get(row.memberId) ?? [];
      list.push(compensationVersion(row));
      compensationsByMember.set(row.memberId, list);
    }

    const paySlips = members.map((member) => {
      const memberAttendance = attendance.get(member.authUid) ?? [];
      const dates = employment.get(member.authUid);
      const leaveDays = leaveLedger(ledgerInput(policy, leaveHistory.get(member.id), dates), monthEnd)
        .filter((day) => day.date >= monthStart)
        .map((day): PayrollLeaveDay => ({ date: day.date, paid: day.paid }));
      const calculation = calculatePayroll({
        month,
        basis,
        overtimeEnabled,
        schedules: schedulesByMember.get(member.id) ?? [],
        compensations: compensationsByMember.get(member.id) ?? [],
        attendance: memberAttendance,
        leaveDays,
        employmentStart: dates?.joiningDate,
        employmentEnd: dates?.relievingDate,
      });
      return {
        memberId: member.id,
        authUid: member.authUid,
        fullName: member.fullName,
        role: member.role,
        employeeCode: member.employeeCode ?? null,
        calculation,
      };
    });
    if (view === "branchSummary") {
      const branchId = reqId(vars, "activeBranchId");
      const branch = await findActiveBranch(db, branchId, actor.organizationId);
      const assignments = await db.query<{ memberId: string; branchCount: number }>(
        `SELECT a.member_id AS "memberId", count(*)::int AS "branchCount"
           FROM user_branch_assignment a
           JOIN branch b ON b.id = a.branch_id
          WHERE b.organization_id = $1 AND b.status = 'active'
            AND a.member_id = ANY($2::text[])
          GROUP BY a.member_id`,
        [actor.organizationId, memberIds],
      );
      const branchCountByMember = new Map(
        assignments.map((row) => [row.memberId, row.branchCount]),
      );
      const allocatedSlips = paySlips.map((slip) => ({
        ...slip,
        calculation: scaleCalculation(
          slip.calculation,
          1 / Math.max(1, branchCountByMember.get(slip.memberId) ?? 1),
        ),
      }));
      const summary = sumCalculations(allocatedSlips);
      return {
        month,
        basis,
        overtimeEnabled,
        paySlips: [],
        summary,
        branchSummaries: branch ? [{ branchId, branchName: branch.name, ...summary }] : [],
      };
    }
    if (view === "organizationSummary") {
      const branches = await db.query<{ id: string; name: string }>(
        `SELECT id, name FROM branch
          WHERE organization_id = $1 AND status = 'active'
          ORDER BY name`,
        [actor.organizationId],
      );
      const assignments = await db.query<{ memberId: string; branchId: string; branchName: string }>(
        `SELECT a.member_id AS "memberId", a.branch_id AS "branchId", b.name AS "branchName"
           FROM user_branch_assignment a
           JOIN branch b ON b.id = a.branch_id
          WHERE b.organization_id = $1 AND b.status = 'active'
            AND a.member_id = ANY($2::text[])
          ORDER BY b.name, a.member_id`,
        [actor.organizationId, memberIds],
      );
      const memberBranches = new Map<string, { branchId: string; branchName: string }[]>();
      for (const assignment of assignments) {
        const list = memberBranches.get(assignment.memberId) ?? [];
        list.push({ branchId: assignment.branchId, branchName: assignment.branchName });
        memberBranches.set(assignment.memberId, list);
      }
      const groups = new Map<string, { branchId: string; branchName: string; rows: typeof paySlips }>(
        branches.map((branch) => [branch.id, {
          branchId: branch.id,
          branchName: branch.name,
          rows: [],
        }]),
      );
      for (const slip of paySlips) {
        const branches = memberBranches.get(slip.memberId) ?? [];
        if (branches.length === 0) continue;
        const share = 1 / branches.length;
        for (const branch of branches) {
          const group = groups.get(branch.branchId) ?? { ...branch, rows: [] };
          group.rows.push({ ...slip, calculation: scaleCalculation(slip.calculation, share) });
          groups.set(branch.branchId, group);
        }
      }
      return {
        month,
        basis,
        overtimeEnabled,
        paySlips: [],
        summary: sumCalculations(paySlips),
        branchSummaries: [...groups.values()].map((group) => ({
          branchId: group.branchId,
          branchName: group.branchName,
          ...sumCalculations(group.rows),
        })),
      };
    }
    return { month, basis, overtimeEnabled, paySlips, summary: null, branchSummaries: [] };
  },
};

function emptySummary(): PayrollSummaryRow {
  return {
    employeeCount: 0, availableCount: 0, scheduledHours: 0, payableHours: 0,
    actualHours: 0, scheduledWorkdays: 0, payableWorkdays: 0, paidLeaveDays: 0, unpaidLeaveDays: 0,
    unpaidLeaveImpact: 0, overtimeHours: 0, approvedOvertimeHours: 0, overtimePay: 0, dayBasedPay: 0, hourBasedPay: 0, basePay: 0, grossPay: 0,
  };
}

function sumCalculations(rows: readonly { calculation: PayrollCalculation }[]): PayrollSummaryRow {
  const summary = emptySummary();
  summary.employeeCount = rows.length;
  for (const { calculation } of rows) {
    if (calculation.available === true) summary.availableCount++;
    for (const key of ["scheduledHours", "payableHours", "actualHours", "scheduledWorkdays", "payableWorkdays", "paidLeaveDays", "unpaidLeaveDays", "unpaidLeaveImpact", "overtimeHours", "approvedOvertimeHours", "overtimePay", "dayBasedPay", "hourBasedPay", "basePay", "grossPay"] as const) {
      summary[key] += calculation[key];
    }
  }
  return summary;
}

function scaleCalculation(calculation: PayrollCalculation, share: number): PayrollCalculation {
  const scale = (value: number) => Math.round(value * share * 100) / 100;
  return {
    ...calculation,
    scheduledHours: scale(calculation.scheduledHours),
    payableHours: scale(calculation.payableHours),
    actualHours: scale(calculation.actualHours),
    scheduledWorkdays: scale(calculation.scheduledWorkdays),
    payableWorkdays: scale(calculation.payableWorkdays),
    paidLeaveDays: scale(calculation.paidLeaveDays),
    unpaidLeaveDays: scale(calculation.unpaidLeaveDays),
    unpaidLeaveImpact: scale(calculation.unpaidLeaveImpact),
    overtimeHours: scale(calculation.overtimeHours),
    approvedOvertimeHours: scale(calculation.approvedOvertimeHours),
    overtimePay: scale(calculation.overtimePay),
    dayBasedPay: scale(calculation.dayBasedPay),
    hourBasedPay: scale(calculation.hourBasedPay),
    basePay: scale(calculation.basePay),
    grossPay: scale(calculation.grossPay),
  };
}

export async function payrollMembers(
  db: SqlExecutor,
  actor: Actor,
  view: PayrollViewName,
  vars: Row,
  selectedMemberId?: string,
): Promise<MemberRow[]> {
  const orgId = actor.organizationId;
  if (!orgId) throw denied("Organization context is required.");
  const columns = `m.id, m.auth_uid AS "authUid", m.full_name AS "fullName",
    m.role, m.employee_code AS "employeeCode"`;
  let branchId: string | undefined;
  if (actor.role === "branchManager") {
    branchId = reqId(vars, "activeBranchId");
    if (!actor.branchIds.includes(branchId)) throw denied("Use an assigned active branch.");
    await requireActiveBranch(db, branchId, orgId, () => notFound("Branch not found."));
  }
  if (view === "self") {
    requireRole(actor, ["employee", "branchManager", "orgAdmin"]);
    return db.query<MemberRow>(
      `SELECT ${columns} FROM organization_member m WHERE m.organization_id = $1 AND m.auth_uid = $2`,
      [orgId, actor.uid],
    );
  }
  if (view === "employee") requireRole(actor, ["branchManager", "orgAdmin"]);
  if (view === "organizationSummary") requireRole(actor, ["orgAdmin"]);
  if (view === "branchSummary") requireRole(actor, ["branchManager"]);
  const args: unknown[] = [orgId];
  let where = branchId == null
    ? "m.role IN ('employee', 'branchManager')"
    : `m.role = 'employee' AND EXISTS (
        SELECT 1 FROM user_branch_assignment a
         WHERE a.member_id = m.id AND a.branch_id = $${args.push(branchId)}
      )`;
  if (view === "employee") where += ` AND m.id = $${args.push(selectedMemberId)}`;
  return db.query<MemberRow>(
    `SELECT ${columns} FROM organization_member m
      WHERE m.organization_id = $1 AND ${where} ORDER BY m.full_name, m.id`,
    args,
  );
}

async function attendanceForScope(
  actor: Actor,
  members: MemberRow[],
  monthStart: string,
  nextMonth: string,
): Promise<Map<string, PayrollAttendanceSession[]>> {
  const collection = getFirestore().collection("attendance_entries");
  const base = collection
    .where("organizationId", "==", actor.organizationId)
    .where("workDateString", ">=", monthStart)
    .where("workDateString", "<", nextMonth)
    .select("employeeId", "workDateString", "checkInAt", "checkOutAt", "breaks",
      "status", "open", "sessionClosure", "sessionExpiresAt", "overtimeStatus",
      "approvedOvertimeHours", "overtimeRequestIds");
  let queries: Query<DocumentData>[];
  if (members.length === 1) {
    queries = [base.where("employeeId", "==", members[0].authUid)];
  } else if (actor.role === "branchManager") {
    const ids = members.map((member) => member.authUid);
    const chunks: string[][] = [];
    for (let index = 0; index < ids.length; index += 30) {
      chunks.push(ids.slice(index, index + 30));
    }
    queries = chunks.map((chunk) => base.where("employeeId", "in", chunk));
  } else {
    queries = [base];
  }
  const uidSet = new Set(members.map((member) => member.authUid));
  const byUid = new Map<string, PayrollAttendanceSession[]>();
  const seen = new Set<string>();
  const now = new Date();
  for (let offset = 0; offset < queries.length; offset += 5) {
    const snapshots = await Promise.all(queries.slice(offset, offset + 5).map((query) => query.get()));
    for (const snapshot of snapshots) {
    for (const document of snapshot.docs) {
      if (seen.has(document.id)) continue;
      seen.add(document.id);
      const data = document.data();
      const uid = typeof data.employeeId === "string" ? data.employeeId : "";
      if (!uidSet.has(uid)) continue;
      const workDate = typeof data.workDateString === "string" ? data.workDateString : "";
      const checkInAt = timestampDate(data.checkInAt);
      const checkOutAt = timestampDate(data.checkOutAt);
      const breaks = Array.isArray(data.breaks) ? data.breaks.flatMap((item) => {
        if (typeof item !== "object" || item === null) return [];
        const value = item as Record<string, unknown>;
        const startAt = timestampDate(value.startAt);
        return startAt ? [{ startAt, endAt: timestampDate(value.endAt) }] : [];
      }) : [];
      const record: PayrollAttendanceSession = {
        workDate,
        checkInAt,
        checkOutAt,
        breaks,
        // An open session past its limit is incomplete until corrected,
        // even before the sweep flags it.
        status: expiredOpenSession(data, checkInAt, checkOutAt, now)
          ? "incomplete"
          : typeof data.status === "string" ? data.status : undefined,
        openUntil: openSessionEnd(data, checkInAt, checkOutAt, now),
        approvedOvertimeHours: data.overtimeStatus === "approved"
          ? Math.max(0, Number(data.approvedOvertimeHours ?? 0))
          : 0,
        overtimeRequestIds: Array.isArray(data.overtimeRequestIds)
          ? data.overtimeRequestIds.filter((id): id is string => typeof id === "string" && id.length > 0)
          : undefined,
      };
      const items = byUid.get(uid) ?? [];
      items.push(record);
      byUid.set(uid, items);
    }
    }
  }
  return byUid;
}

/**
 * Until when an open session counts: now, while it is within its limit (16
 * hours after check-in when the entry has none). Past the limit it counts
 * nothing until the employee's correction is approved; closed sessions null.
 */
function openSessionEnd(
  data: DocumentData,
  checkInAt: Date | undefined,
  checkOutAt: Date | undefined,
  now: Date,
): Date | null {
  if (!checkInAt || checkOutAt || data.open === false || data.sessionClosure) return null;
  return now.getTime() > sessionExpiry(data, checkInAt).getTime() ? null : now;
}

function expiredOpenSession(
  data: DocumentData,
  checkInAt: Date | undefined,
  checkOutAt: Date | undefined,
  now: Date,
): boolean {
  if (!checkInAt || checkOutAt || data.open === false || data.sessionClosure) return false;
  return now.getTime() > sessionExpiry(data, checkInAt).getTime();
}

function sessionExpiry(data: DocumentData, checkInAt: Date): Date {
  return timestampDate(data.sessionExpiresAt) ??
    new Date(checkInAt.getTime() + DEFAULT_ATTENDANCE_TIMING.maxSessionHours * 60 * 60 * 1000);
}

function timestampDate(value: unknown): Date | undefined {
  if (value instanceof Date) return value;
  if (typeof value === "object" && value !== null && "toDate" in value) {
    const toDate = (value as { toDate?: unknown }).toDate;
    if (typeof toDate === "function") {
      const date = toDate.call(value);
      if (date instanceof Date && Number.isFinite(date.getTime())) return date;
    }
  }
  return undefined;
}

function scheduleVersion(row: ScheduleRow): ScheduleVersion {
  return {
    effectiveFrom: dateOnly(row.effectiveFrom),
    effectiveTo: row.effectiveTo ? dateOnly(row.effectiveTo) : null,
    dailyWorkHours: Number(row.dailyWorkHours),
    weeklyDaysOff: weeklyDaysOffFrom(row.weeklyDaysOff),
  };
}

function compensationVersion(row: CompensationRow): CompensationVersion {
  return {
    effectiveFrom: dateOnly(row.effectiveFrom),
    effectiveTo: row.effectiveTo ? dateOnly(row.effectiveTo) : null,
    monthlySalary: Number(row.monthlySalary),
  };
}

function dateOnly(value: string | Date): string {
  return value instanceof Date ? value.toISOString().slice(0, 10) : value.slice(0, 10);
}

/** Last calendar day of a `YYYY-MM` month. */
function lastDayOf(month: string): string {
  const [year, monthNumber] = month.split("-").map(Number);
  const last = new Date(Date.UTC(year, monthNumber, 0));
  return last.toISOString().slice(0, 10);
}

function monthBounds(month: string): { monthStart: string; nextMonth: string } {
  const [year, monthNumber] = month.split("-").map(Number);
  const next = new Date(Date.UTC(year, monthNumber, 1));
  return {
    monthStart: `${month}-01`,
    nextMonth: `${next.getUTCFullYear()}-${String(next.getUTCMonth() + 1).padStart(2, "0")}-01`,
  };
}

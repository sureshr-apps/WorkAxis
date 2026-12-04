export type PayBasis = "hours" | "workdays";

export interface ScheduleVersion {
  effectiveFrom: string;
  effectiveTo?: string | null;
  dailyWorkHours: number;
  /** Recurring days off, Sunday = 0. Empty means none. */
  weeklyDaysOff: readonly number[];
}

export interface CompensationVersion {
  effectiveFrom: string;
  effectiveTo?: string | null;
  monthlySalary: number;
}

export interface PayrollBreak {
  startAt: Date;
  endAt?: Date | null;
}

export interface PayrollAttendanceSession {
  workDate: string;
  checkInAt?: Date | null;
  checkOutAt?: Date | null;
  breaks?: readonly PayrollBreak[];
  status?: string;
  /**
   * For a session still open: the time it counts until (now, but never past
   * its expiry). Closed or administratively closed sessions leave it unset.
   */
  openUntil?: Date | null;
  /** Overtime a manager approved on this session; only approved hours are paid. */
  approvedOvertimeHours?: number;
}

/** One approved leave day, already decided by the leave ledger. */
export interface PayrollLeaveDay {
  date: string;
  /** Covered by the leave type's allowance (paid like a worked day). */
  paid: boolean;
}

export interface PayrollCalculationInput {
  month: string;
  basis: PayBasis;
  overtimeEnabled: boolean;
  schedules: readonly ScheduleVersion[];
  compensations: readonly CompensationVersion[];
  attendance: readonly PayrollAttendanceSession[];
  leaveDays: readonly PayrollLeaveDay[];
  /**
   * First and last employed day (joining / relieving date). Days outside are
   * still part of the month when the monthly salary is divided, but earn
   * nothing, so a mid-month joiner or leaver is paid only for their days.
   * Without a joining date the earliest schedule or salary version is used.
   */
  employmentStart?: string | null;
  employmentEnd?: string | null;
  asOf?: Date;
}

export interface PayrollCalculation {
  available: boolean;
  unavailableReason?: "scheduleMissing" | "salaryMissing" | "noScheduledHours";
  scheduledHours: number;
  payableHours: number;
  actualHours: number;
  scheduledWorkdays: number;
  payableWorkdays: number;
  /** Approved leave days covered by an allowance (included in base pay). */
  paidLeaveDays: number;
  unpaidLeaveDays: number;
  unpaidLeaveImpact: number;
  /** Scheduled days of the month before joining or after relieving. */
  outsideEmploymentDays: number;
  /** Hours worked beyond the schedule (potential overtime, approved or not). */
  overtimeHours: number;
  /** The part of [overtimeHours] a manager approved; only this is paid. */
  approvedOvertimeHours: number;
  overtimePay: number;
  /** What the month earns counting whole attended days (leave included). */
  dayBasedPay: number;
  /** What the month earns counting attended hours (leave included). */
  hourBasedPay: number;
  /** [dayBasedPay] or [hourBasedPay], whichever the organization's basis selects. */
  basePay: number;
  /** [basePay] plus the approved overtime pay. */
  grossPay: number;
}

interface DayRecord {
  date: string;
  scheduled: boolean;
  scheduledHours: number;
  /** False before joining / after relieving: counted, never paid. */
  employed: boolean;
  paidLeave: boolean;
  unpaidLeave: boolean;
  hasValidPunch: boolean;
  actualHours: number;
  approvedOvertimeHours: number;
  salary?: number;
}

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const HOUR_MS = 60 * 60 * 1000;

/** Calculates gross pay for a calendar month using effective-dated history. */
export function calculatePayroll(input: PayrollCalculationInput): PayrollCalculation {
  if (!/^\d{4}-\d{2}$/.test(input.month)) {
    throw new Error("month must use YYYY-MM format.");
  }
  const [year, month] = input.month.split("-").map(Number);
  const days: DayRecord[] = [];
  const attendanceByDate = groupAttendance(input.attendance, input.asOf ?? new Date());
  const employmentStart = input.employmentStart ?? [
    ...input.schedules.map((version) => version.effectiveFrom),
    ...input.compensations.map((version) => version.effectiveFrom),
  ].sort()[0];
  const employmentEnd = input.employmentEnd ?? undefined;
  const leaveByDate = new Map(input.leaveDays.map((day) => [day.date, day.paid]));
  let missingSchedule = false;
  let missingSalary = false;

  for (let d = 1; d <= new Date(Date.UTC(year, month, 0)).getUTCDate(); d++) {
    const date = `${input.month}-${String(d).padStart(2, "0")}`;
    const employed =
      (!employmentStart || date >= employmentStart) && (!employmentEnd || date <= employmentEnd);
    // Outside employment the nearest version still shapes the month, so the
    // salary is divided over the whole month's scheduled days.
    const schedule = effectiveAt(input.schedules, date) ??
      (employed ? undefined : nearest(input.schedules, date));
    const compensation = effectiveAt(input.compensations, date) ??
      (employed ? undefined : nearest(input.compensations, date));
    if (!schedule && employed) missingSchedule = true;
    if (!compensation && employed) missingSalary = true;
    const weekday = new Date(`${date}T00:00:00.000Z`).getUTCDay();
    const scheduled = schedule !== undefined && !schedule.weeklyDaysOff.includes(weekday);
    const leave = employed ? leaveByDate.get(date) : undefined;
    const sessions = employed ? attendanceByDate.get(date) ?? [] : [];
    days.push({
      date,
      scheduled,
      scheduledHours: scheduled ? schedule!.dailyWorkHours : 0,
      employed,
      paidLeave: leave === true,
      unpaidLeave: leave === false,
      hasValidPunch: sessions.some((session) => session.hasValidPunch),
      actualHours: sessions.reduce((sum, session) => sum + session.hours, 0),
      approvedOvertimeHours: sessions.reduce((sum, session) => sum + session.approvedOvertimeHours, 0),
      salary: compensation?.monthlySalary,
    });
  }

  const scheduledDays = days.filter((d) => d.scheduled);
  const scheduledHours = scheduledDays.reduce((sum, d) => sum + d.scheduledHours, 0);
  const scheduledWorkdays = scheduledDays.length;
  if (missingSchedule) {
    return emptyCalculation("scheduleMissing", scheduledHours, scheduledWorkdays);
  }
  if (missingSalary) {
    return emptyCalculation("salaryMissing", scheduledHours, scheduledWorkdays);
  }
  // A month wholly before joining or after relieving has nothing to pay.
  if (scheduledHours <= 0 || scheduledWorkdays <= 0 || !scheduledDays.some((d) => d.employed)) {
    return emptyCalculation("noScheduledHours", scheduledHours, scheduledWorkdays);
  }

  let payableHours = 0;
  let actualHours = 0;
  let payableWorkdays = 0;
  let paidLeaveDays = 0;
  let outsideEmploymentDays = 0;
  let unpaidLeaveDays = 0;
  let unpaidLeaveImpact = 0;
  let overtimeHours = 0;
  let approvedOvertimeHours = 0;
  let overtimePay = 0;
  // Both bases are worked out every time so a payslip can show each of them;
  // the organization's basis only selects which one is paid.
  let dayBasedPay = 0;
  let hourBasedPay = 0;

  for (const day of scheduledDays) {
    const salary = day.salary ?? 0;
    if (!day.employed) {
      outsideEmploymentDays++;
      continue;
    }
    if (day.paidLeave) {
      // Covered by the allowance: paid as a full scheduled day.
      paidLeaveDays++;
      payableHours += day.scheduledHours;
      hourBasedPay += salary * day.scheduledHours / scheduledHours;
      payableWorkdays++;
      dayBasedPay += salary / scheduledWorkdays;
      continue;
    }
    const attendedHours = day.unpaidLeave ? 0 : day.actualHours;
    const dayBaseHours = Math.min(attendedHours, day.scheduledHours);
    const dayOvertimeHours = Math.max(0, attendedHours - day.scheduledHours);
    const attendedDay = !day.unpaidLeave && day.hasValidPunch;

    actualHours += day.unpaidLeave ? 0 : day.actualHours;
    if (day.unpaidLeave) {
      unpaidLeaveDays++;
      unpaidLeaveImpact += input.basis === "hours"
        ? salary * day.scheduledHours / scheduledHours
        : salary / scheduledWorkdays;
      continue;
    }

    payableHours += dayBaseHours;
    hourBasedPay += salary * dayBaseHours / scheduledHours;
    if (attendedDay) {
      payableWorkdays++;
      dayBasedPay += salary / scheduledWorkdays;
    }

    // Overtime is paid only once approved, and never beyond what was worked.
    const dayApprovedHours = Math.min(dayOvertimeHours, day.approvedOvertimeHours);
    overtimeHours += dayOvertimeHours;
    approvedOvertimeHours += dayApprovedHours;
    if (input.overtimeEnabled) {
      overtimePay += salary * dayApprovedHours / scheduledHours;
    }
  }

  dayBasedPay = roundCurrency(dayBasedPay);
  hourBasedPay = roundCurrency(hourBasedPay);
  const basePay = input.basis === "hours" ? hourBasedPay : dayBasedPay;
  overtimePay = roundCurrency(overtimePay);
  return {
    available: true,
    scheduledHours: roundHours(scheduledHours),
    payableHours: roundHours(payableHours),
    actualHours: roundHours(actualHours),
    scheduledWorkdays,
    payableWorkdays,
    paidLeaveDays,
    unpaidLeaveDays,
    unpaidLeaveImpact: roundCurrency(unpaidLeaveImpact),
    outsideEmploymentDays,
    overtimeHours: roundHours(overtimeHours),
    approvedOvertimeHours: roundHours(approvedOvertimeHours),
    overtimePay,
    dayBasedPay,
    hourBasedPay,
    basePay,
    grossPay: roundCurrency(basePay + overtimePay),
  };
}

function emptyCalculation(
  unavailableReason: PayrollCalculation["unavailableReason"],
  scheduledHours: number,
  scheduledWorkdays: number,
): PayrollCalculation {
  return {
    available: false,
    unavailableReason,
    scheduledHours: roundHours(scheduledHours),
    payableHours: 0,
    actualHours: 0,
    scheduledWorkdays,
    payableWorkdays: 0,
    paidLeaveDays: 0,
    unpaidLeaveDays: 0,
    unpaidLeaveImpact: 0,
    outsideEmploymentDays: 0,
    overtimeHours: 0,
    approvedOvertimeHours: 0,
    overtimePay: 0,
    dayBasedPay: 0,
    hourBasedPay: 0,
    basePay: 0,
    grossPay: 0,
  };
}

/** The version closest to [date]: the first one after it, else the last one before it. */
function nearest<T extends { effectiveFrom: string; effectiveTo?: string | null }>(
  versions: readonly T[],
  date: string,
): T | undefined {
  const sorted = [...versions].sort((a, b) => a.effectiveFrom.localeCompare(b.effectiveFrom));
  return sorted.find((v) => v.effectiveFrom > date) ?? sorted.at(-1);
}

function effectiveAt<T extends { effectiveFrom: string; effectiveTo?: string | null }>(
  versions: readonly T[],
  date: string,
): T | undefined {
  return versions.find(
    (v) => v.effectiveFrom <= date && (!v.effectiveTo || date < v.effectiveTo),
  );
}

function groupAttendance(
  sessions: readonly PayrollAttendanceSession[],
  asOf: Date,
): Map<string, { hasValidPunch: boolean; hours: number; approvedOvertimeHours: number }[]> {
  const grouped = new Map<string, { hasValidPunch: boolean; hours: number; approvedOvertimeHours: number }[]>();
  for (const session of sessions) {
    if (!DATE_RE.test(session.workDate) || !session.checkInAt) continue;
    const hasValidPunch = session.status !== "absent" && session.status !== "incomplete";
    // A session counts to its check-out; one still open counts until now,
    // capped at its expiry. A missing check-out counts nothing until corrected.
    const openEnd = session.openUntil
      ? new Date(Math.min(session.openUntil.getTime(), asOf.getTime()))
      : null;
    const end = session.checkOutAt ?? openEnd;
    let ms = end ? Math.max(0, end.getTime() - session.checkInAt.getTime()) : 0;
    for (const pause of session.breaks ?? []) {
      const pauseEnd = pause.endAt ?? end;
      if (pauseEnd) {
        const clampedEnd = new Date(Math.min(pauseEnd.getTime(), end?.getTime() ?? pauseEnd.getTime()));
        ms -= Math.max(0, clampedEnd.getTime() - pause.startAt.getTime());
      }
    }
    const item = {
      hasValidPunch,
      hours: Math.max(0, ms) / HOUR_MS,
      approvedOvertimeHours: Math.max(0, Number(session.approvedOvertimeHours ?? 0)),
    };
    const list = grouped.get(session.workDate) ?? [];
    list.push(item);
    grouped.set(session.workDate, list);
  }
  return grouped;
}

function roundHours(value: number): number {
  return Math.round(value * 100) / 100;
}

function roundCurrency(value: number): number {
  return Math.round(value * 100) / 100;
}

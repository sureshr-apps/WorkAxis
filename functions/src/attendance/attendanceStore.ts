import {
  FieldValue,
  Timestamp,
  type DocumentData,
  type Firestore,
  type Transaction,
} from "firebase-admin/firestore";
import type { SqlExecutor } from "../db/executor";
import { weeklyDaysOffFrom } from "../util/weeklyDaysOff";
import { potentialOvertimeBySession, type ClosedSession, type TimedBreak } from "./overtime";
import { windowOvertimeBySession, type OvertimeWindow } from "./overtimeWindows";
import type { SessionDeadlines, AttendanceTiming } from "./sessionPolicy";
import { addDays, type ScheduleSpan, type ShiftWindow } from "./shiftWindow";

export const ENTRIES = "attendance_entries";
/** One document per employee while a session is open: `attendance_session_state/{uid}`. */
export const SESSION_STATE = "attendance_session_state";
export const CORRECTIONS = "attendance_corrections";

/** Schedule versions of [memberId] in force anywhere from the day before [date] to the day after. */
export async function loadScheduleSpans(
  db: SqlExecutor,
  memberId: string,
  date: string,
): Promise<ScheduleSpan[]> {
  const fromDate = addDays(date, -1);
  const toDate = addDays(date, 1);
  const [rows, swapRows] = await Promise.all([
    db.query<{
      effectiveFrom: string;
      effectiveTo: string | null;
      shiftHours: string;
      dailyWorkHours: number | string;
      weeklyDaysOff: number[];
    }>(
      `SELECT to_char(effective_from, 'YYYY-MM-DD') AS "effectiveFrom",
              CASE WHEN effective_to IS NULL THEN NULL
                   ELSE to_char(effective_to, 'YYYY-MM-DD') END AS "effectiveTo",
              shift_hours AS "shiftHours", daily_work_hours AS "dailyWorkHours",
              weekly_days_off AS "weeklyDaysOff"
         FROM employee_schedule_history
        WHERE member_id = $1 AND effective_from <= $3::date
          AND (effective_to IS NULL OR effective_to > $2::date)`,
      [memberId, fromDate, toDate],
    ),
    db.query<{
      workDate: string;
      requesterMemberId: string;
      requesterShiftHours: string;
      requesterDailyHours: number | string;
      peerShiftHours: string;
      peerDailyHours: number | string;
    }>(
      `SELECT to_char(work_date, 'YYYY-MM-DD') AS "workDate",
              requester_member_id AS "requesterMemberId",
              requester_shift_hours AS "requesterShiftHours",
              requester_daily_hours AS "requesterDailyHours",
              peer_shift_hours AS "peerShiftHours",
              peer_daily_hours AS "peerDailyHours"
         FROM shift_swap_request
        WHERE status = 'approved'
          AND work_date BETWEEN $2::date AND $3::date
          AND (requester_member_id = $1 OR peer_member_id = $1)`,
      [memberId, fromDate, toDate],
    ),
  ]);
  const overrides: ScheduleSpan[] = swapRows.map((swap) => {
    const isRequester = swap.requesterMemberId === memberId;
    return {
      effectiveFrom: swap.workDate,
      effectiveTo: addDays(swap.workDate, 1),
      shiftHours: isRequester ? swap.peerShiftHours : swap.requesterShiftHours,
      dailyWorkHours: Number(
        isRequester ? swap.peerDailyHours : swap.requesterDailyHours,
      ),
      weeklyDaysOff: [],
      isOverride: true,
    };
  });
  const base: ScheduleSpan[] = rows.map((row) => ({
    effectiveFrom: row.effectiveFrom,
    effectiveTo: row.effectiveTo,
    shiftHours: row.shiftHours,
    dailyWorkHours: Number(row.dailyWorkHours),
    weeklyDaysOff: weeklyDaysOffFrom(row.weeklyDaysOff),
  }));
  return [...overrides, ...base];
}

/** Entry fields describing the scheduled shift and the open session's deadlines. */
export function shiftFields(window: ShiftWindow | null, deadlines: SessionDeadlines): DocumentData {
  const stamp = (value: Date | null) => (value ? Timestamp.fromDate(value) : null);
  return {
    scheduledStartAt: stamp(window?.startAt ?? null),
    scheduledEndAt: stamp(window?.endAt ?? null),
    scheduledHours: window?.scheduledHours ?? null,
    checkoutReminderAt: stamp(deadlines.reminderAt),
    checkoutOverdueAt: stamp(deadlines.overdueAt),
    sessionExpiresAt: stamp(deadlines.expiresAt),
    checkoutStatus: "none",
    open: true,
    overtimeStatus: "none",
    potentialOvertimeHours: 0,
  };
}

/** The per-employee open-session document the sweep uses. */
export function sessionStateData(input: {
  employeeId: string;
  organizationId: string;
  branchId: string;
  entryId: string;
  workDate: string;
  checkInAt: Date;
  deadlines: SessionDeadlines;
  /**
   * The phone is expected to report tracking from check-in (self check-in in
   * an organization that tracks). A manager-recorded check-in expects none
   * until the employee's phone reports.
   */
  trackingExpected?: boolean;
}): DocumentData {
  return {
    employeeId: input.employeeId,
    organizationId: input.organizationId,
    branchId: input.branchId,
    activeEntryId: input.entryId,
    workDateString: input.workDate,
    checkInAt: Timestamp.fromDate(input.checkInAt),
    checkoutReminderAt: input.deadlines.reminderAt ? Timestamp.fromDate(input.deadlines.reminderAt) : null,
    // Sessions without a reminder time never need the reminder.
    reminderSent: input.deadlines.reminderAt === null,
    checkoutOverdueAt: input.deadlines.overdueAt ? Timestamp.fromDate(input.deadlines.overdueAt) : null,
    // Sessions without an overdue time never need the overdue flag.
    overdueFlagged: input.deadlines.overdueAt === null,
    sessionExpiresAt: Timestamp.fromDate(input.deadlines.expiresAt),
    limitFlagged: false,
    trackingExpected: input.trackingExpected === true,
    lastTrackedAt: Timestamp.fromDate(input.checkInAt),
    trackingStatus: "unknown",
    gapFlagged: false,
    updatedAt: FieldValue.serverTimestamp(),
  };
}

export function entryBreaks(data: DocumentData | undefined): TimedBreak[] {
  const stored = Array.isArray(data?.breaks) ? data!.breaks : [];
  return stored.flatMap((item: unknown) => {
    const value = item as { startAt?: unknown; endAt?: unknown };
    return value?.startAt instanceof Timestamp
      ? [{
          startAt: value.startAt.toDate(),
          endAt: value.endAt instanceof Timestamp ? value.endAt.toDate() : null,
        }]
      : [];
  });
}

/** The pending session's overtime after a recompute. */
export interface SessionOvertime {
  /** Hours worked beyond the scheduled hours (paid only inside accepted windows). */
  potentialOvertimeHours: number;
  /** "approved" when worked time fell inside accepted windows, else "none". */
  overtimeStatus: "none" | "approved";
  approvedOvertimeHours: number | null;
}

/**
 * Recomputes the overtime of every closed session of one employee's shift date
 * and writes it. [pending] supplies a check-out being written in the same
 * transaction. Overtime is agreed beforehand: a session's approved hours are the
 * time it worked inside the employee's accepted [windows] (breaks excluded);
 * work beyond the schedule outside a window stays as potential hours, shown as
 * extra time and not paid. The result is derived, so recomputing is idempotent.
 * All reads happen before writes.
 */
export async function recomputeDayOvertime(
  firestore: Firestore,
  tx: Transaction,
  employeeId: string,
  organizationId: string,
  workDate: string,
  windows: readonly OvertimeWindow[],
  pending: {
    id: string;
    checkOutAt: Date;
    extra?: DocumentData;
    /** Creates the pending session (it does not exist yet) with its overtime. */
    create?: { data: DocumentData; checkInAt: Date; breaks?: TimedBreak[] };
  },
): Promise<SessionOvertime> {
  const snapshot = await tx.get(
    firestore.collection(ENTRIES)
      .where("organizationId", "==", organizationId)
      .where("employeeId", "==", employeeId)
      .where("workDateString", "==", workDate),
  );
  const sessions: ClosedSession[] = [];
  let scheduledHours: number | null = null;
  for (const doc of snapshot.docs) {
    const data = doc.data();
    if (typeof data.scheduledHours === "number") scheduledHours ??= data.scheduledHours;
    const checkInAt = data.checkInAt instanceof Timestamp ? data.checkInAt.toDate() : null;
    const checkOutAt = doc.id === pending.id
      ? pending.checkOutAt
      : data.checkOutAt instanceof Timestamp ? data.checkOutAt.toDate() : null;
    if (checkInAt && checkOutAt) {
      sessions.push({ id: doc.id, checkInAt, checkOutAt, breaks: entryBreaks(data) });
    }
  }
  const creating = pending.create && !snapshot.docs.some((doc) => doc.id === pending.id)
    ? pending.create
    : null;
  if (creating) {
    if (typeof creating.data.scheduledHours === "number") scheduledHours ??= creating.data.scheduledHours;
    sessions.push({
      id: pending.id,
      checkInAt: creating.checkInAt,
      checkOutAt: pending.checkOutAt,
      breaks: creating.breaks ?? [],
    });
  }
  // Extra time beyond the schedule exists only for scheduled shifts.
  const beyondSchedule = scheduledHours === null
    ? new Map<string, number>()
    : potentialOvertimeBySession(sessions, scheduledHours);
  const inWindows = windowOvertimeBySession(sessions, windows);
  const outcome = (id: string) => {
    const counted = inWindows.get(id) ?? { hours: 0, windowIds: [] };
    return {
      potential: beyondSchedule.get(id) ?? 0,
      approved: counted.hours,
      windowIds: counted.hours > 0 ? counted.windowIds : [],
    };
  };
  const overtimeFields = (id: string): DocumentData => {
    const { potential, approved, windowIds } = outcome(id);
    return {
      potentialOvertimeHours: potential,
      overtimeStatus: approved > 0 ? "approved" : "none",
      approvedOvertimeHours: approved > 0 ? approved : FieldValue.delete(),
      overtimeRequestIds: approved > 0 ? windowIds : FieldValue.delete(),
    };
  };
  const summary = (id: string): SessionOvertime => {
    const { potential, approved } = outcome(id);
    return {
      potentialOvertimeHours: potential,
      overtimeStatus: approved > 0 ? "approved" : "none",
      approvedOvertimeHours: approved > 0 ? approved : null,
    };
  };
  let result: SessionOvertime = { potentialOvertimeHours: 0, overtimeStatus: "none", approvedOvertimeHours: null };
  for (const doc of snapshot.docs) {
    const data = doc.data();
    const isPending = doc.id === pending.id;
    const { potential, approved } = outcome(doc.id);
    if (isPending) result = summary(doc.id);
    const unchanged = data.potentialOvertimeHours === potential &&
      (approved > 0
        ? data.overtimeStatus === "approved" && data.approvedOvertimeHours === approved
        : data.overtimeStatus === "none" && data.approvedOvertimeHours === undefined);
    if (isPending || !unchanged) {
      tx.update(doc.ref, { ...(isPending ? pending.extra ?? {} : {}), ...overtimeFields(doc.id) });
    }
  }
  if (creating) {
    tx.set(firestore.collection(ENTRIES).doc(pending.id), {
      ...creating.data,
      ...(pending.extra ?? {}),
      ...stripDeletes(overtimeFields(pending.id)),
    });
    result = summary(pending.id);
  }
  return result;
}

/** A new document cannot hold field deletions: leave those fields out. */
function stripDeletes(fields: DocumentData): DocumentData {
  return Object.fromEntries(
    Object.entries(fields).filter(([, value]) => !(value instanceof FieldValue)),
  );
}

export type { AttendanceTiming };

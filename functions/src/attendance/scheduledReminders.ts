import { Timestamp, type Firestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions/v2";
import { select } from "../data/sql";
import type { SqlExecutor } from "../db/executor";
import * as msg from "../notifications/messages";
import type { Notifier } from "../notifications/push";
import { recipientFor, type Recipient } from "../notifications/recipients";
import { workDateString } from "../time/workDate";
import { weeklyDaysOffFrom } from "../util/weeklyDaysOff";
import { ENTRIES, SESSION_STATE } from "./attendanceStore";
import { DEFAULT_ATTENDANCE_TIMING } from "./sessionPolicy";
import { addDays, shiftOn, type ScheduleSpan } from "./shiftWindow";

const MINUTE_MS = 60_000;

/**
 * How far back a start time can be and still be announced. Longer than the
 * sweep's interval so a skipped run does not lose a reminder; the ledger keeps
 * the overlap from announcing twice.
 */
export const REMINDER_LOOKBACK_MINUTES = 15;

/** The reminders that exist: a shift starting, and an accepted overtime window starting. */
export type ScheduledReminder =
  | { kind: "shiftStart"; employeeUid: string; startAt: Date; shiftDate: string }
  | { kind: "overtimeStart"; employeeUid: string; startAt: Date; endAt: Date; requestId: string };

/** What makes one reminder the same as another, so it is only ever sent once. */
export function reminderKey(reminder: ScheduledReminder): string {
  return reminder.kind === "shiftStart"
    ? `shiftStart_${reminder.employeeUid}_${reminder.shiftDate}`
    : `overtimeStart_${reminder.employeeUid}_${reminder.requestId}`;
}

/** An employee with the schedule versions that could put a shift near [now]. */
export interface ScheduledEmployee {
  uid: string;
  spans: readonly ScheduleSpan[];
}

/**
 * Shifts that started within the lookback. A night shift that started late
 * yesterday is still found just after midnight, so yesterday is looked at too.
 */
export function shiftStartsDue(
  employees: readonly ScheduledEmployee[],
  now: Date,
  lookbackMinutes = REMINDER_LOOKBACK_MINUTES,
): ScheduledReminder[] {
  const since = now.getTime() - lookbackMinutes * MINUTE_MS;
  const today = workDateString(now);
  const dates = [addDays(today, -1), today];
  const due: ScheduledReminder[] = [];
  for (const employee of employees) {
    for (const date of dates) {
      const window = shiftOn(employee.spans, date);
      if (!window) continue;
      const start = window.startAt.getTime();
      if (start > since && start <= now.getTime()) {
        due.push({ kind: "shiftStart", employeeUid: employee.uid, startAt: window.startAt, shiftDate: date });
      }
    }
  }
  return due;
}

/** Why a reminder is not sent. The employee has to be able to act on it. */
export interface ReminderChecks {
  /** The employee is already checked in, or has been for this shift or window. */
  alreadyCheckedIn(reminder: ScheduledReminder): Promise<boolean>;
  /** The employee is on approved leave on the shift's date. */
  onLeave(reminder: ScheduledReminder): Promise<boolean>;
}

/** Remembers which reminders went out. `claim` is true only the first time for [id]. */
export interface ReminderLedger {
  claim(id: string): Promise<boolean>;
}

export interface ReminderDelivery {
  checks: ReminderChecks;
  ledger: ReminderLedger;
  notifier: Notifier;
  recipients(uid: string): Promise<Recipient[]>;
}

/** Sends each due reminder once, to employees who can still act on it. Returns how many went out. */
export async function deliverReminders(
  reminders: readonly ScheduledReminder[],
  delivery: ReminderDelivery,
): Promise<number> {
  let sent = 0;
  const BATCH_SIZE = 20;
  for (let i = 0; i < reminders.length; i += BATCH_SIZE) {
    const chunk = reminders.slice(i, i + BATCH_SIZE);
    const eligible = await Promise.all(
      chunk.map(async (reminder) => {
        try {
          const [checkedIn, onLeave] = await Promise.all([
            delivery.checks.alreadyCheckedIn(reminder),
            reminder.kind === "shiftStart" ? delivery.checks.onLeave(reminder) : Promise.resolve(false),
          ]);
          if (checkedIn || onLeave) return null;
          if (!(await delivery.ledger.claim(reminderKey(reminder)))) return null;
          const recipients = await delivery.recipients(reminder.employeeUid);
          return { reminder, recipients };
        } catch (error) {
          logger.error("Scheduled reminder failed", { kind: reminder.kind, error: String(error) });
          return null;
        }
      }),
    );
    for (const item of eligible) {
      if (!item) continue;
      try {
        const message = item.reminder.kind === "shiftStart"
          ? msg.shiftStarting(item.reminder.startAt)
          : msg.overtimeStarting(item.reminder.startAt, item.reminder.endAt, item.reminder.requestId);
        await delivery.notifier.notify(item.recipients, message);
        sent++;
      } catch (error) {
        logger.error("Scheduled reminder failed", { kind: item.reminder.kind, error: String(error) });
      }
    }
  }
  return sent;
}

// ------------------------------------------------------------ real sources

/** Ledger in Firestore: one document per reminder, created once. */
export const SCHEDULED_REMINDERS = "scheduled_reminders";

export function firestoreLedger(firestore: Firestore, now: Date): ReminderLedger {
  return {
    async claim(id) {
      try {
        await firestore.collection(SCHEDULED_REMINDERS).doc(id).create({ sentAt: Timestamp.fromDate(now) });
        return true;
      } catch (error) {
        // 6 is gRPC ALREADY_EXISTS: an earlier run announced it.
        if ((error as { code?: number }).code === 6) return false;
        throw error;
      }
    },
  };
}

/** Active employees (and Branch Managers whose organization takes their attendance) with schedules near [now]. */
async function loadScheduledEmployees(
  db: SqlExecutor,
  firestore: Firestore,
  now: Date,
): Promise<ScheduledEmployee[]> {
  const today = workDateString(now);
  const rows = await select<{
    uid: string;
    role: string;
    organizationId: string;
    effectiveFrom: string;
    effectiveTo: string | null;
    shiftHours: string;
    dailyWorkHours: number | string;
    weeklyDaysOff: number[];
  }>(
    db,
    `SELECT m.auth_uid AS uid, m.role, m.organization_id AS "organizationId",
            to_char(h.effective_from, 'YYYY-MM-DD') AS "effectiveFrom",
            CASE WHEN h.effective_to IS NULL THEN NULL
                 ELSE to_char(h.effective_to, 'YYYY-MM-DD') END AS "effectiveTo",
            h.shift_hours AS "shiftHours", h.daily_work_hours AS "dailyWorkHours",
            h.weekly_days_off AS "weeklyDaysOff"
       FROM organization_member m
       JOIN organization o ON o.id = m.organization_id AND o.status = 'active'
       JOIN employee_schedule_history h ON h.member_id = m.id
      WHERE m.status = 'active' AND m.auth_uid IS NOT NULL
        AND m.role IN ('employee', 'branchManager')
        AND h.effective_from <= $2::date
        AND (h.effective_to IS NULL OR h.effective_to > $1::date)`,
    [addDays(today, -1), today],
  );

  const managerAttendance = new Map<string, boolean>();
  const managerOrgIds = [...new Set(rows.filter((r) => r.role === "branchManager").map((r) => r.organizationId))];
  if (managerOrgIds.length > 0) {
    const refs = managerOrgIds.map((id) => firestore.collection("organization_settings").doc(id));
    const snaps = await firestore.getAll(...refs);
    for (let i = 0; i < managerOrgIds.length; i++) {
      managerAttendance.set(managerOrgIds[i], snaps[i].get("requireBranchManagerAttendance") === true);
    }
  }

  const byUid = new Map<string, ScheduleSpan[]>();
  for (const row of rows) {
    if (row.role === "branchManager" && managerAttendance.get(row.organizationId) !== true) continue;
    const spans = byUid.get(row.uid) ?? [];
    spans.push({
      effectiveFrom: row.effectiveFrom,
      effectiveTo: row.effectiveTo,
      shiftHours: row.shiftHours,
      dailyWorkHours: Number(row.dailyWorkHours),
      weeklyDaysOff: weeklyDaysOffFrom(row.weeklyDaysOff),
    });
    byUid.set(row.uid, spans);
  }
  return [...byUid].map(([uid, spans]) => ({ uid, spans }));
}

/** Accepted overtime windows that started within the lookback. */
async function loadOvertimeStarts(db: SqlExecutor, now: Date): Promise<ScheduledReminder[]> {
  const rows = await select<{ id: string; uid: string; startAt: Date | string; endAt: Date | string }>(
    db,
    `SELECT r.id, r.employee_uid AS uid, r.start_at AS "startAt", r.end_at AS "endAt"
       FROM overtime_request r
       JOIN organization_member m
         ON m.auth_uid = r.employee_uid AND m.organization_id = r.organization_id AND m.status = 'active'
      WHERE r.status = 'accepted'
        AND r.start_at > $1::timestamptz AND r.start_at <= $2::timestamptz`,
    [new Date(now.getTime() - REMINDER_LOOKBACK_MINUTES * MINUTE_MS).toISOString(), now.toISOString()],
  );
  return rows.map((row) => ({
    kind: "overtimeStart" as const,
    employeeUid: row.uid,
    startAt: new Date(row.startAt),
    endAt: new Date(row.endAt),
    requestId: row.id,
  }));
}

function realChecks(db: SqlExecutor, firestore: Firestore): ReminderChecks {
  return {
    async alreadyCheckedIn(reminder) {
      const earliest = reminder.startAt.getTime() - DEFAULT_ATTENDANCE_TIMING.earlyCheckInMinutes * MINUTE_MS;
      const dates = [
        ...new Set([
          workDateString(reminder.startAt),
          addDays(workDateString(reminder.startAt), -1),
        ]),
      ];
      const [open, ...entrySnaps] = await Promise.all([
        firestore.collection(SESSION_STATE).doc(reminder.employeeUid).get(),
        ...dates.map((date) =>
          firestore
            .collection(ENTRIES)
            .where("employeeId", "==", reminder.employeeUid)
            .where("workDateString", "==", date)
            .get(),
        ),
      ]);
      if (open.exists && typeof open.get("activeEntryId") === "string") return true;
      // A session already closed since the reminder's time (checked in early, or
      // came and went) counts too.
      for (const entries of entrySnaps) {
        for (const entry of entries.docs) {
          const checkInAt = entry.get("checkInAt");
          if (checkInAt instanceof Timestamp && checkInAt.toMillis() >= earliest) return true;
        }
      }
      return false;
    },
    async onLeave(reminder) {
      if (reminder.kind !== "shiftStart") return false;
      const rows = await select<{ id: string }>(
        db,
        `SELECT id FROM leave_request
          WHERE applicant_uid = $1 AND status = 'approved'
            AND start_date <= $2::date AND end_date >= $2::date
          LIMIT 1`,
        [reminder.employeeUid, reminder.shiftDate],
      );
      return rows.length > 0;
    },
  };
}

/**
 * Tells employees their shift has started and their accepted overtime has
 * started, when they have not checked in. Called by the sweep; each reminder
 * goes out once however often the sweep runs.
 */
export async function sendScheduledReminders(
  db: SqlExecutor,
  firestore: Firestore,
  notifier: Notifier,
  now: Date,
): Promise<number> {
  const [employees, overtime] = await Promise.all([
    loadScheduledEmployees(db, firestore, now),
    loadOvertimeStarts(db, now),
  ]);
  return deliverReminders([...shiftStartsDue(employees, now), ...overtime], {
    checks: realChecks(db, firestore),
    ledger: firestoreLedger(firestore, now),
    notifier,
    recipients: (uid) => recipientFor(db, uid),
  });
}

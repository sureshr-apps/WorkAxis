import { Timestamp, type Firestore } from "firebase-admin/firestore";
import { FieldValue } from "firebase-admin/firestore";
import { logger } from "firebase-functions/v2";
import { ENTRIES, SESSION_STATE } from "./attendanceStore";
import { extendDeadlinesForOvertime, type WindowsFor } from "./overtimeDeadlines";
import { forEachQuietSessionPage } from "./quietSessionPages";
import { queueSweepReminder } from "../notifications/reminderOutbox";
import {
  GAP_REASON,
  HEARTBEAT_MINUTES,
  LOCATION_ALERTS,
  gapAlertId,
  locationTracking,
  type LocationTrackingSettings,
} from "./locationTracking";

const BATCH = 200;

function isDueForSameSession(
  candidate: FirebaseFirestore.QueryDocumentSnapshot,
  fresh: FirebaseFirestore.DocumentSnapshot,
  deadlineField: string,
  flagField: string,
  now: Date,
): boolean {
  const entryId = fresh.get("activeEntryId");
  const deadline = fresh.get(deadlineField);
  return fresh.exists && typeof entryId === "string" &&
    entryId === candidate.get("activeEntryId") && fresh.get(flagField) !== true &&
    deadline instanceof Timestamp && deadline.toMillis() <= now.getTime();
}

export interface SweepResult {
  flaggedOverdue: number;
  flaggedLimit: number;
  openedGapAlerts: number;
  sentReminders: number;
}

/** Whose session a sweep event is about. */
export interface SweepSubject {
  employeeUid: string;
  organizationId: string;
  branchId: string;
  name: string | null;
}

/**
 * What the sweep found, so the caller can send notifications. Each is raised
 * once per session (the flags on the session state make the sweep idempotent).
 */
export type SweepEvent =
  | ({ kind: "reminder" } & SweepSubject)
  | ({ kind: "overdue"; audience?: "employee" | "managers" } & SweepSubject)
  | ({ kind: "limit"; audience?: "employee" | "managers" } & SweepSubject)
  | ({ kind: "gap" } & SweepSubject & { employeeRole: string });

/** Receives sweep events; errors are the receiver's to handle (the sweep ignores them). */
export type SweepListener = (event: SweepEvent) => Promise<void>;

function subjectOf(
  entry: FirebaseFirestore.DocumentSnapshot,
  state: FirebaseFirestore.DocumentSnapshot,
): SweepSubject {
  return {
    employeeUid: String(state.get("employeeId")),
    organizationId: String(entry.get("organizationId") ?? state.get("organizationId")),
    branchId: String(entry.get("branchId") ?? state.get("branchId")),
    name: (entry.get("employeeName") as string | null | undefined) ?? null,
  };
}

async function emit(listener: SweepListener | undefined, event: SweepEvent): Promise<void> {
  if (!listener) return;
  try {
    await listener(event);
  } catch (error) {
    logger.error("Sweep notification failed", { kind: event.kind, error: String(error) });
  }
}

/**
 * Flags open sessions past their deadlines. It never closes a session: the
 * employee keeps seeing Check Out, and a check-out after the limit asks them
 * when they left (see CloseSessionWithCorrection).
 * - overdue: the shift ended and the overtime allowance passed without a
 *   check-out (the employee may still be working);
 * - limit exceeded: the maximum session length passed. The entry counts no
 *   hours until the employee's correction is approved.
 * Each change runs in a transaction that re-checks the session, so a
 * check-out racing the sweep wins.
 */
export async function sweepAttendanceSessions(
  firestore: Firestore,
  now: Date,
  listener?: SweepListener,
  windowsFor?: WindowsFor,
): Promise<SweepResult> {
  const states = firestore.collection(SESSION_STATE);
  const nowStamp = Timestamp.fromDate(now);
  let flaggedLimit = 0;
  let flaggedOverdue = 0;
  // Overtime accepted after check-in moves the times about to act, so this
  // runs before they do.
  if (windowsFor) {
    try {
      await extendDeadlinesForOvertime(firestore, now, windowsFor);
    } catch (error) {
      logger.error("Overtime deadline extension failed", { error: String(error) });
    }
  }
  const openedGapAlerts = await openSilentGapAlerts(firestore, now, listener);
  const sentReminders = await sendCheckoutReminders(firestore, now, listener);

  const expired = await states
    .where("limitFlagged", "==", false)
    .where("sessionExpiresAt", "<=", nowStamp)
    .limit(BATCH)
    .get();
  const TX_CONCURRENCY = 15;
  for (let i = 0; i < expired.docs.length; i += TX_CONCURRENCY) {
    const chunk = expired.docs.slice(i, i + TX_CONCURRENCY);
    await Promise.all(
      chunk.map(async (state) => {
        try {
          let subject: SweepSubject | null = null;
          const flagged = await firestore.runTransaction(async (tx) => {
            subject = null;
            const fresh = await tx.get(state.ref);
            const entryId = fresh.get("activeEntryId");
            if (!isDueForSameSession(state, fresh, "sessionExpiresAt", "limitFlagged", now)) {
              return false;
            }
            const entryRef = firestore.collection(ENTRIES).doc(entryId);
            const entry = await tx.get(entryRef);
            if (entry.exists && !entry.get("checkOutAt")) {
              tx.update(entryRef, {
                status: "incomplete",
                checkoutStatus: "limitExceeded",
                reviewStatus: "needsReview",
              });
            }
            // Past the limit the overdue flag is moot.
            tx.update(state.ref, { limitFlagged: true, overdueFlagged: true });
            if (entry.exists && !entry.get("checkOutAt")) {
              subject = subjectOf(entry, fresh);
              queueSweepReminder(firestore, tx, `limit_${entryId}_emp`, { kind: "limit", audience: "employee", ...subject }, now);
              queueSweepReminder(firestore, tx, `limit_${entryId}_mgr`, { kind: "limit", audience: "managers", ...subject }, now);
            }
            return true;
          });
          if (flagged) flaggedLimit++;
          const limited = subject as SweepSubject | null;
          if (limited) await emit(listener, { kind: "limit", ...limited });
        } catch (error) {
          logger.error("Attendance session limit flag failed", { stateId: state.id, error: String(error) });
        }
      }),
    );
  }

  const overdue = await states
    .where("overdueFlagged", "==", false)
    .where("checkoutOverdueAt", "<=", nowStamp)
    .limit(BATCH)
    .get();
  for (let i = 0; i < overdue.docs.length; i += TX_CONCURRENCY) {
    const chunk = overdue.docs.slice(i, i + TX_CONCURRENCY);
    await Promise.all(
      chunk.map(async (state) => {
        try {
          let subject: SweepSubject | null = null;
          const flagged = await firestore.runTransaction(async (tx) => {
            subject = null;
            const fresh = await tx.get(state.ref);
            const entryId = fresh.get("activeEntryId");
            if (!isDueForSameSession(state, fresh, "checkoutOverdueAt", "overdueFlagged", now)) {
              return false;
            }
            const entryRef = firestore.collection(ENTRIES).doc(entryId);
            const entry = await tx.get(entryRef);
            if (entry.exists && !entry.get("checkOutAt") && entry.get("checkoutStatus") !== "limitExceeded") {
              tx.update(entryRef, { checkoutStatus: "overdue", reviewStatus: "needsReview" });
            }
            tx.update(state.ref, { overdueFlagged: true });
            if (entry.exists && !entry.get("checkOutAt") && entry.get("checkoutStatus") !== "limitExceeded") {
              subject = subjectOf(entry, fresh);
              queueSweepReminder(firestore, tx, `overdue_${entryId}_emp`, { kind: "overdue", audience: "employee", ...subject }, now);
              queueSweepReminder(firestore, tx, `overdue_${entryId}_mgr`, { kind: "overdue", audience: "managers", ...subject }, now);
            }
            return true;
          });
          if (flagged) flaggedOverdue++;
          const lapsed = subject as SweepSubject | null;
          if (lapsed) await emit(listener, { kind: "overdue", ...lapsed });
        } catch (error) {
          logger.error("Attendance overdue flag failed", { stateId: state.id, error: String(error) });
        }
      }),
    );
  }
  return { flaggedOverdue, flaggedLimit, openedGapAlerts, sentReminders };
}

/**
 * Raises the check-out reminder once per session, after the shift has ended by
 * the organization's reminder time. Sessions that started before reminders were
 * stored have no `checkoutReminderAt` and simply get none.
 */
async function sendCheckoutReminders(
  firestore: Firestore,
  now: Date,
  listener: SweepListener | undefined,
): Promise<number> {
  const due = await firestore
    .collection(SESSION_STATE)
    .where("reminderSent", "==", false)
    .where("checkoutReminderAt", "<=", Timestamp.fromDate(now))
    .limit(BATCH)
    .get();
  let sent = 0;
  const TX_CONCURRENCY = 15;
  for (let i = 0; i < due.docs.length; i += TX_CONCURRENCY) {
    const chunk = due.docs.slice(i, i + TX_CONCURRENCY);
    await Promise.all(
      chunk.map(async (state) => {
        try {
          let subject: SweepSubject | null = null;
          const marked = await firestore.runTransaction(async (tx) => {
            subject = null;
            const fresh = await tx.get(state.ref);
            const entryId = fresh.get("activeEntryId");
            if (!isDueForSameSession(state, fresh, "checkoutReminderAt", "reminderSent", now)) return false;
            const entry = await tx.get(firestore.collection(ENTRIES).doc(entryId));
            tx.update(state.ref, { reminderSent: true });
            // Only a session still open needs the reminder.
            if (entry.exists && !entry.get("checkOutAt")) {
              subject = subjectOf(entry, fresh);
              queueSweepReminder(firestore, tx, `reminder_${entryId}`, { kind: "reminder", ...subject }, now);
            }
            return true;
          });
          const reminded = subject as SweepSubject | null;
          if (marked && reminded) {
            sent++;
            await emit(listener, { kind: "reminder", ...reminded });
          }
        } catch (error) {
          logger.error("Check-out reminder failed", { stateId: state.id, error: String(error) });
        }
      }),
    );
  }
  return sent;
}

/** The shortest silence any organization can call a gap: the smallest alert time plus a heartbeat. */
const MIN_SILENCE_MINUTES = 2 + HEARTBEAT_MINUTES;

/**
 * Opens a gap alert for every session whose phone has gone quiet for the
 * organization's silence time (alert time plus one heartbeat). Quiet may just
 * mean no signal: the phone's next heartbeat voids the alert when its tracking
 * run turns out to have been continuous. A session paused for a break or an
 * off-site assignment is not quiet.
 */
async function openSilentGapAlerts(
  firestore: Firestore,
  now: Date,
  listener: SweepListener | undefined,
): Promise<number> {
  const cutoff = Timestamp.fromMillis(now.getTime() - MIN_SILENCE_MINUTES * 60_000);
  const settingsByOrg = new Map<string, LocationTrackingSettings>();
  let opened = 0;
  await forEachQuietSessionPage(firestore, cutoff, async (docs) => {
    const orgIds = [...new Set(docs.map((doc) => doc.get("organizationId")).filter(
      (id): id is string => typeof id === "string" && id.length > 0 && !settingsByOrg.has(id),
    ))];
    if (orgIds.length > 0) {
      const snaps = await firestore.getAll(...orgIds.map((id) => firestore.collection("organization_settings").doc(id)));
      for (let i = 0; i < orgIds.length; i++) {
        settingsByOrg.set(orgIds[i], locationTracking(snaps[i].data()));
      }
    }

    const TX_CONCURRENCY = 15;
    for (let i = 0; i < docs.length; i += TX_CONCURRENCY) {
      const chunk = docs.slice(i, i + TX_CONCURRENCY);
      await Promise.all(
        chunk.map(async (state) => {
          try {
            const organizationId = state.get("organizationId") as string | undefined;
            if (!organizationId) return;
            const tracking = settingsByOrg.get(organizationId);
            const lastSeen = state.get("lastTrackedAt");
            if (!tracking?.enabled || state.get("trackingStatus") === "paused" ||
                !(lastSeen instanceof Timestamp) || now.getTime() - lastSeen.toMillis() < tracking.silenceMinutes * 60_000) return;
            let gapSubject: (SweepSubject & { employeeRole: string }) | null = null;
            const created = await firestore.runTransaction(async (tx) => {
              gapSubject = null;
              const fresh = await tx.get(state.ref);
              const entryId = fresh.get("activeEntryId");
              const last = fresh.get("lastTrackedAt");
              if (!fresh.exists || typeof entryId !== "string" || entryId !== state.get("activeEntryId") ||
                  fresh.get("organizationId") !== organizationId || !(last instanceof Timestamp) ||
                  fresh.get("gapFlagged") === true || fresh.get("trackingExpected") !== true ||
                  fresh.get("trackingStatus") === "paused" ||
                  now.getTime() - last.toMillis() < tracking.silenceMinutes * 60_000) {
                return false;
              }
              const entry = await tx.get(firestore.collection(ENTRIES).doc(entryId));
              const data = entry.data();
              if (!entry.exists || !data || data.checkOutAt) return false;
              const employeeUid = String(fresh.get("employeeId"));
              const id = gapAlertId(employeeUid, entryId, last.toDate());
              const ref = firestore.collection(LOCATION_ALERTS).doc(id);
              if (!(await tx.get(ref)).exists) {
                const role = await roleOf(firestore, tx, employeeUid);
                gapSubject = { ...subjectOf(entry, fresh), employeeRole: role };
                queueSweepReminder(firestore, tx, `gap_${id}`, { kind: "gap", ...gapSubject }, now);
                tx.create(ref, {
                  id,
                  kind: "gap",
                  organizationId: data.organizationId,
                  branchId: data.branchId,
                  employeeId: employeeUid,
                  employeeName: data.employeeName ?? null,
                  employeeRole: role,
                  entryId,
                  workDateString: data.workDateString,
                  reason: GAP_REASON,
                  outsideSince: last,
                  alertedAt: FieldValue.serverTimestamp(),
                  lastLatitude: null,
                  lastLongitude: null,
                  lastAccuracyMeters: null,
                  status: "open",
                  endedAt: null,
                  endEstimated: false,
                  durationSeconds: null,
                  counted: null,
                  authorization: "pending",
                });
              }
              tx.update(state.ref, { gapFlagged: true, gapAlertId: id });
              return true;
            });
            if (created) opened++;
            const quietSubject = gapSubject as (SweepSubject & { employeeRole: string }) | null;
            if (created && quietSubject) await emit(listener, { kind: "gap", ...quietSubject });
          } catch (error) {
            logger.error("Tracking gap alert failed", { stateId: state.id, error: String(error) });
          }
        }),
      );
    }
  });
  return opened;
}

/** The employee's role (employee or branchManager), kept on the alert so rules and queues can scope it. */
async function roleOf(
  firestore: Firestore,
  tx: FirebaseFirestore.Transaction,
  employeeUid: string,
): Promise<string> {
  const user = await tx.get(firestore.collection("users").doc(employeeUid));
  return user.get("role") === "branchManager" ? "branchManager" : "employee";
}

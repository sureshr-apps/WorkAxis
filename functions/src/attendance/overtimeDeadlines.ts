import { Timestamp, type Firestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions/v2";
import { ENTRIES, SESSION_STATE } from "./attendanceStore";
import { extendThroughWindows } from "./overtimeCoverage";
import type { OvertimeWindow } from "./overtimeWindows";
import { attendanceTiming, deadlinesFromEnd, type AttendanceTiming } from "./sessionPolicy";

const BATCH = 200;

/** Accepted overtime windows of one employee that could touch a shift date. */
export type WindowsFor = (
  organizationId: string,
  employeeUid: string,
  workDate: string,
) => Promise<OvertimeWindow[]>;

/**
 * Overtime accepted after check-in still moves the end a session is reminded
 * about. Before the sweep acts on a reminder or overdue time that has come, this
 * looks for accepted windows that run on from the session's scheduled end and,
 * when there are some, moves the end, the reminder and the overdue time to
 * match. A session already flagged overdue or past its limit is left alone.
 * Returns how many sessions were moved.
 */
export async function extendDeadlinesForOvertime(
  firestore: Firestore,
  now: Date,
  windowsFor: WindowsFor,
): Promise<number> {
  const states = firestore.collection(SESSION_STATE);
  const stamp = Timestamp.fromDate(now);
  const due = new Map<string, FirebaseFirestore.QueryDocumentSnapshot>();
  const queries = [
    states.where("reminderSent", "==", false).where("checkoutReminderAt", "<=", stamp).limit(BATCH),
    states.where("overdueFlagged", "==", false).where("checkoutOverdueAt", "<=", stamp).limit(BATCH),
  ];
  for (const query of queries) {
    for (const doc of (await query.get()).docs) due.set(doc.id, doc);
  }

  const timingByOrg = new Map<string, AttendanceTiming>();
  let moved = 0;
  for (const state of due.values()) {
    try {
      const organizationId = state.get("organizationId");
      const employeeUid = state.get("employeeId");
      const workDate = state.get("workDateString");
      const entryId = state.get("activeEntryId");
      const checkInAt = state.get("checkInAt");
      if (
        typeof organizationId !== "string" || typeof employeeUid !== "string" ||
        typeof workDate !== "string" || typeof entryId !== "string" ||
        !(checkInAt instanceof Timestamp) ||
        (state.get("overdueFlagged") === true && state.get("reminderSent") === true) ||
        state.get("limitFlagged") === true
      ) {
        continue;
      }
      const entryRef = firestore.collection(ENTRIES).doc(entryId);
      const entry = await entryRef.get();
      const scheduledEnd = entry.get("scheduledEndAt");
      if (!entry.exists || entry.get("checkOutAt") || !(scheduledEnd instanceof Timestamp)) continue;

      const windows = await windowsFor(organizationId, employeeUid, workDate);
      const newEnd = extendThroughWindows(scheduledEnd.toDate(), windows);
      if (newEnd.getTime() <= scheduledEnd.toDate().getTime()) continue;

      let timing = timingByOrg.get(organizationId);
      if (!timing) {
        const settings = await firestore.collection("organization_settings").doc(organizationId).get();
        timing = attendanceTiming(settings.data());
        timingByOrg.set(organizationId, timing);
      }
      const deadlines = deadlinesFromEnd(checkInAt.toDate(), newEnd, timing);
      const at = (value: Date | null) => (value ? Timestamp.fromDate(value) : null);

      const applied = await firestore.runTransaction(async (tx) => {
        const freshState = await tx.get(state.ref);
        const freshEntry = await tx.get(entryRef);
        if (
          !freshState.exists || freshState.get("activeEntryId") !== entryId ||
          freshState.get("limitFlagged") === true || freshEntry.get("checkOutAt")
        ) {
          return false;
        }
        // Reminders and flags that have not gone out yet start over; ones that
        // have stay as they were.
        const reminderSent = freshState.get("reminderSent") === true;
        const overdueFlagged = freshState.get("overdueFlagged") === true;
        tx.update(state.ref, {
          ...(reminderSent ? {} : {
            checkoutReminderAt: at(deadlines.reminderAt),
            reminderSent: deadlines.reminderAt === null,
          }),
          ...(overdueFlagged ? {} : {
            checkoutOverdueAt: at(deadlines.overdueAt),
            overdueFlagged: deadlines.overdueAt === null,
          }),
        });
        tx.update(entryRef, {
          scheduledEndAt: at(newEnd),
          ...(reminderSent ? {} : { checkoutReminderAt: at(deadlines.reminderAt) }),
          ...(overdueFlagged ? {} : { checkoutOverdueAt: at(deadlines.overdueAt) }),
        });
        return true;
      });
      if (applied) moved++;
    } catch (error) {
      logger.error("Moving a session's deadlines for overtime failed", { stateId: state.id, error: String(error) });
    }
  }
  return moved;
}

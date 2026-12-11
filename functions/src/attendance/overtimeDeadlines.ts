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
  const dueDocs = [...due.values()];
  const orgIds = [...new Set(dueDocs.map((s) => s.get("organizationId")).filter((id): id is string => typeof id === "string"))];
  if (orgIds.length > 0) {
    const snaps = await firestore.getAll(...orgIds.map((id) => firestore.collection("organization_settings").doc(id)));
    for (let i = 0; i < orgIds.length; i++) {
      timingByOrg.set(orgIds[i], attendanceTiming(snaps[i].data()));
    }
  }

  let moved = 0;
  const BATCH_SIZE = 15;
  for (let i = 0; i < dueDocs.length; i += BATCH_SIZE) {
    const chunk = dueDocs.slice(i, i + BATCH_SIZE);
    await Promise.all(
      chunk.map(async (state) => {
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
            return;
          }
          const entryRef = firestore.collection(ENTRIES).doc(entryId);
          const [entry, windows] = await Promise.all([
            entryRef.get(),
            windowsFor(organizationId, employeeUid, workDate),
          ]);
          const scheduledEnd = entry.get("scheduledEndAt");
          if (!entry.exists || entry.get("checkOutAt") || !(scheduledEnd instanceof Timestamp)) return;

          const newEnd = extendThroughWindows(scheduledEnd.toDate(), windows);
          if (newEnd.getTime() <= scheduledEnd.toDate().getTime()) return;

          const timing = timingByOrg.get(organizationId) ?? attendanceTiming(undefined);
          const at = (value: Date | null) => (value ? Timestamp.fromDate(value) : null);

          const applied = await firestore.runTransaction(async (tx) => {
            const freshState = await tx.get(state.ref);
            const freshEntry = await tx.get(entryRef);
            const currentEnd = freshEntry.get("scheduledEndAt");
            const freshCheckIn = freshState.get("checkInAt");
            if (
              !freshState.exists || freshState.get("activeEntryId") !== entryId ||
              freshState.get("limitFlagged") === true || freshEntry.get("checkOutAt") ||
              !(currentEnd instanceof Timestamp) || !(freshCheckIn instanceof Timestamp) ||
              newEnd.getTime() <= currentEnd.toMillis()
            ) {
              return false;
            }
            // Reminders and flags that have not gone out yet start over; ones that
            // have stay as they were.
            const reminderSent = freshState.get("reminderSent") === true;
            const overdueFlagged = freshState.get("overdueFlagged") === true;
            if (reminderSent && overdueFlagged) return false;
            const deadlines = deadlinesFromEnd(freshCheckIn.toDate(), newEnd, timing);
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
      }),
    );
  }
  return moved;
}

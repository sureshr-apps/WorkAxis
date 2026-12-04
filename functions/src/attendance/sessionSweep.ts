import { Timestamp, type Firestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions/v2";
import { ENTRIES, SESSION_STATE } from "./attendanceStore";

const BATCH = 200;

export interface SweepResult {
  flaggedOverdue: number;
  flaggedLimit: number;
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
export async function sweepAttendanceSessions(firestore: Firestore, now: Date): Promise<SweepResult> {
  const states = firestore.collection(SESSION_STATE);
  const nowStamp = Timestamp.fromDate(now);
  let flaggedLimit = 0;
  let flaggedOverdue = 0;

  const expired = await states
    .where("limitFlagged", "==", false)
    .where("sessionExpiresAt", "<=", nowStamp)
    .limit(BATCH)
    .get();
  for (const state of expired.docs) {
    try {
      const flagged = await firestore.runTransaction(async (tx) => {
        const fresh = await tx.get(state.ref);
        const entryId = fresh.get("activeEntryId");
        const expiresAt = fresh.get("sessionExpiresAt");
        if (!fresh.exists || typeof entryId !== "string" || fresh.get("limitFlagged") === true ||
            !(expiresAt instanceof Timestamp) || expiresAt.toMillis() > now.getTime()) {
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
        return true;
      });
      if (flagged) flaggedLimit++;
    } catch (error) {
      logger.error("Attendance session limit flag failed", { stateId: state.id, error });
    }
  }

  const overdue = await states
    .where("overdueFlagged", "==", false)
    .where("checkoutOverdueAt", "<=", nowStamp)
    .limit(BATCH)
    .get();
  for (const state of overdue.docs) {
    try {
      const flagged = await firestore.runTransaction(async (tx) => {
        const fresh = await tx.get(state.ref);
        const entryId = fresh.get("activeEntryId");
        if (!fresh.exists || typeof entryId !== "string" || fresh.get("overdueFlagged") === true) {
          return false;
        }
        const entryRef = firestore.collection(ENTRIES).doc(entryId);
        const entry = await tx.get(entryRef);
        if (entry.exists && !entry.get("checkOutAt") && entry.get("checkoutStatus") !== "limitExceeded") {
          tx.update(entryRef, { checkoutStatus: "overdue", reviewStatus: "needsReview" });
        }
        tx.update(state.ref, { overdueFlagged: true });
        return true;
      });
      if (flagged) flaggedOverdue++;
    } catch (error) {
      logger.error("Attendance overdue flag failed", { stateId: state.id, error });
    }
  }
  return { flaggedOverdue, flaggedLimit };
}

import {
  Timestamp,
  type DocumentData,
  type DocumentReference,
  type Firestore,
  type QueryDocumentSnapshot,
  type Transaction,
} from "firebase-admin/firestore";
import { LOCATION_ALERTS, durationSeconds, unauthorizedTotals } from "./locationTracking";

/** Every location alert of one attendance session, read inside [tx]. */
export async function loadEntryAlerts(
  firestore: Firestore,
  tx: Transaction,
  entryId: string,
): Promise<QueryDocumentSnapshot[]> {
  return (
    await tx.get(firestore.collection(LOCATION_ALERTS).where("entryId", "==", entryId))
  ).docs;
}

export interface AlertClosurePlan {
  /** Writes to apply after every read of the transaction is done. */
  updates: { ref: DocumentReference; data: DocumentData }[];
  totals: { unauthorizedOutsideSeconds: number; outsideAlertCount: number };
}

/**
 * Closes the session's still-open alerts at [endAt] (the phone did not report
 * the return, so the end is marked as estimated) and works out the session's
 * unauthorized total with them closed. Pure: the caller writes `updates`.
 */
export function planAlertClosures(
  alerts: readonly QueryDocumentSnapshot[],
  endAt: Date,
  countGaps = true,
): AlertClosurePlan {
  const updates: AlertClosurePlan["updates"] = [];
  const summaries = alerts.map((doc) => {
    const data = doc.data();
    if (data.status !== "open") {
      return {
        status: String(data.status),
        authorization: String(data.authorization ?? "pending"),
        durationSeconds: data.durationSeconds as number | null | undefined,
        counted: data.counted as boolean | null | undefined,
      };
    }
    const since = data.outsideSince instanceof Timestamp ? data.outsideSince.toDate() : endAt;
    const end = new Date(Math.max(since.getTime(), endAt.getTime()));
    const seconds = durationSeconds(since, end);
    // A gap counts only while the organization counts gaps; an outside period always does.
    const counted = data.kind === "gap" ? countGaps : true;
    updates.push({
      ref: doc.ref,
      data: {
        status: "closed",
        endedAt: Timestamp.fromDate(end),
        endEstimated: true,
        durationSeconds: seconds,
        counted,
      },
    });
    return {
      status: "closed",
      authorization: String(data.authorization ?? "pending"),
      durationSeconds: seconds,
      counted,
    };
  });
  return { updates, totals: unauthorizedTotals(summaries) };
}

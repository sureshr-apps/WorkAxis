import { FieldPath, Timestamp, type Firestore } from "firebase-admin/firestore";
import { SESSION_STATE } from "./attendanceStore";

const PAGE_SIZE = 200;
const MAX_PAGES_PER_SWEEP = 5;

/** Scans past ineligible sessions with a bounded amount of work per sweep. */
export async function forEachQuietSessionPage(
  firestore: Firestore,
  cutoff: Timestamp,
  visit: (docs: readonly FirebaseFirestore.QueryDocumentSnapshot[]) => Promise<void>,
): Promise<void> {
  const cursorRef = firestore.doc("attendance_sweep_cursors/quietSessions");
  const saved = await cursorRef.get();
  const savedTimestamp = saved.get("lastTrackedAt");
  const savedId = saved.get("sessionId");
  let cursor: { lastTrackedAt: Timestamp; sessionId: string } | undefined;
  if (savedTimestamp instanceof Timestamp && typeof savedId === "string") {
    cursor = { lastTrackedAt: savedTimestamp, sessionId: savedId };
  }
  const query = firestore.collection(SESSION_STATE)
    .where("trackingExpected", "==", true)
    .where("gapFlagged", "==", false)
    .where("lastTrackedAt", "<=", cutoff)
    .orderBy("lastTrackedAt")
    .orderBy(FieldPath.documentId())
    .limit(PAGE_SIZE);

  for (let page = 0; page < MAX_PAGES_PER_SWEEP; page++) {
    const snapshot = await (cursor ? query.startAfter(cursor.lastTrackedAt, cursor.sessionId) : query).get();
    if (!snapshot.empty) await visit(snapshot.docs);
    if (snapshot.size < PAGE_SIZE) {
      // Revisit the front next time for sessions that became actionable since
      // our cursor passed them.
      if (saved.exists) await cursorRef.delete();
      return;
    }
    const last = snapshot.docs[snapshot.size - 1];
    cursor = { lastTrackedAt: last.get("lastTrackedAt") as Timestamp, sessionId: last.id };
  }
  if (cursor) await cursorRef.set(cursor);
}

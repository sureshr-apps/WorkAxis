import { getFirestore } from "firebase-admin/firestore";
import { getDb } from "../db";

/** Shown when an account has history; deleting it would orphan or lose that history. */
export const MEMBER_HAS_HISTORY_MESSAGE =
  "This account has attendance, return, leave, overtime or off-site work records, so it cannot be deleted. Suspend it instead.";

/** Whether anything an account has done still exists. */
export interface MemberHistory {
  returnCount: number;
  hasAttendance: boolean;
  leaveRequestCount?: number;
  offSiteWorkCount?: number;
  overtimeRequestCount?: number;
  shiftSwapRequestCount?: number;
}

/** Why the account cannot be deleted, or null when no history refers to it. Pure. */
export function memberDeletionBlocker(history: MemberHistory): string | null {
  return history.returnCount > 0 ||
    (history.leaveRequestCount ?? 0) > 0 ||
    (history.offSiteWorkCount ?? 0) > 0 ||
    (history.overtimeRequestCount ?? 0) > 0 ||
    (history.shiftSwapRequestCount ?? 0) > 0 ||
    history.hasAttendance
    ? MEMBER_HAS_HISTORY_MESSAGE
    : null;
}

/** Reads the history that refers to an account: returns in SQL, attendance in Firestore. */
export async function loadMemberHistory(authUid: string): Promise<MemberHistory> {
  const db = await getDb();
  const firestore = getFirestore();
  const [[returns], [leaves], [offSiteWork], [overtime], [shiftSwaps], entries] = await Promise.all([
    db.query<{ n: number }>(
      `SELECT count(*)::int AS n FROM return_record WHERE employee_uid = $1`,
      [authUid],
    ),
    db.query<{ n: number }>(
      `SELECT count(*)::int AS n FROM leave_request WHERE applicant_uid = $1`,
      [authUid],
    ),
    db.query<{ n: number }>(
      `SELECT count(*)::int AS n FROM off_site_work_assignment WHERE employee_uid = $1`,
      [authUid],
    ),
    db.query<{ n: number }>(
      `SELECT count(*)::int AS n FROM overtime_request
        WHERE employee_uid = $1 OR requested_by_uid = $1 OR responded_by_uid = $1`,
      [authUid],
    ),
    db.query<{ n: number }>(
      `SELECT count(*)::int AS n FROM shift_swap_request
        WHERE requester_uid = $1 OR peer_uid = $1 OR manager_uid = $1`,
      [authUid],
    ),
    firestore
      .collection("attendance_entries")
      .where("employeeId", "==", authUid)
      .limit(1)
      .get(),
  ]);
  return {
    returnCount: returns?.n ?? 0,
    leaveRequestCount: leaves?.n ?? 0,
    offSiteWorkCount: offSiteWork?.n ?? 0,
    overtimeRequestCount: overtime?.n ?? 0,
    shiftSwapRequestCount: shiftSwaps?.n ?? 0,
    hasAttendance: !entries.empty,
  };
}

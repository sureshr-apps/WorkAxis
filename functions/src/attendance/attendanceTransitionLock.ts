import type { SqlExecutor } from "../db/executor";

/** Serializes work that must remain exclusive across PostgreSQL and Firestore. */
export async function lockAttendanceTransitions(
  transaction: SqlExecutor,
  employeeUids: readonly string[],
): Promise<void> {
  await transaction.query(
    `SELECT pg_advisory_xact_lock(lock_key)
       FROM (SELECT DISTINCT hashtextextended('attendance:' || uid, 0) AS lock_key
               FROM unnest($1::text[]) AS employees(uid)
              ORDER BY lock_key) AS locks`,
    [employeeUids],
  );
}

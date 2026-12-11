import { Timestamp, type DocumentData, type Firestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions/v2";
import type { SqlExecutor } from "../db/executor";
import { conflict, precondition } from "../errors";
import { select, selectOne } from "../data/sql";
import { workDateStart, workDateString } from "../time/workDate";
import { ENTRIES, SESSION_STATE, recomputeDayOvertime } from "./attendanceStore";
import { loadWindowsForWorkDate } from "./overtimeWindows";
import { addDays } from "./shiftWindow";

/** `source` of attendance entries created from finished off-site work. */
export const OFF_SITE_SOURCE = "off-site-work";

export const CHECK_OUT_FIRST_MESSAGE =
  "Check out at your workplace before starting this assignment.";

/** A closed attendance session, as read from Firestore. */
export interface ClosedEntry {
  id: string;
  data: DocumentData;
}

/**
 * The session an employee just checked out of at [branchId]: the one with the
 * latest check-out among [entries] (a day or two of their sessions). Sessions
 * without a check-out (still open, or closed as missing) do not count.
 */
export function latestCheckedOutEntry(
  entries: readonly ClosedEntry[],
  organizationId: string,
  branchId: string,
): ClosedEntry | null {
  let best: ClosedEntry | null = null;
  let bestAt = -Infinity;
  for (const entry of entries) {
    const out = entry.data.checkOutAt;
    if (!(out instanceof Timestamp)) continue;
    if (entry.data.organizationId !== organizationId || entry.data.branchId !== branchId) continue;
    if (out.toMillis() > bestAt) {
      best = entry;
      bestAt = out.toMillis();
    }
  }
  return best;
}

/**
 * A flagged assignment starts a continuation of a shift the employee has
 * already worked: they must have no open session and a closed one at this
 * branch from the last day or two. Returns that session.
 */
export async function requireCheckedOutSession(
  firestore: Firestore,
  employeeUid: string,
  organizationId: string,
  branchId: string,
  now: Date,
): Promise<ClosedEntry> {
  if ((await firestore.collection(SESSION_STATE).doc(employeeUid).get()).exists) {
    throw precondition(CHECK_OUT_FIRST_MESSAGE);
  }
  const since = addDays(workDateString(now), -1);
  const snapshot = await firestore
    .collection(ENTRIES)
    .where("employeeId", "==", employeeUid)
    .where("workDateString", ">=", since)
    .get();
  const found = latestCheckedOutEntry(
    snapshot.docs.map((doc) => ({ id: doc.id, data: doc.data() })),
    organizationId,
    branchId,
  );
  if (!found) throw precondition(CHECK_OUT_FIRST_MESSAGE);
  return found;
}

/** Hours between two instants, two decimals. */
export function hoursBetween(from: Date, to: Date): number {
  return Math.round(Math.max(0, to.getTime() - from.getTime()) / 36_000) / 100;
}

export interface OffSiteEntryInput {
  assignmentId: string;
  organizationId: string;
  branchId: string;
  employeeUid: string;
  employeeName: string;
  startedAt: Date;
  finishedAt: Date;
  /** The session the employee checked out of before starting, when known. */
  source: DocumentData | null;
}

/**
 * The attendance entry holding finished off-site work: a closed session from
 * start to finish on the shift date of the session the employee checked out
 * of, with that session's scheduled shift so overtime is worked out against
 * the same schedule.
 */
export function offSiteEntryData(input: OffSiteEntryInput): { id: string; data: DocumentData } {
  const date = typeof input.source?.workDateString === "string"
    ? input.source.workDateString
    : workDateString(input.startedAt);
  const pick = (key: string) => input.source?.[key] ?? null;
  const id = `offsite_${input.assignmentId}`;
  return {
    id,
    data: {
      id,
      organizationId: input.organizationId,
      branchId: input.branchId,
      employeeId: input.employeeUid,
      employeeName: input.employeeName,
      workDate: Timestamp.fromDate(workDateStart(date)),
      workDateString: date,
      status: "present",
      reviewStatus: "none",
      checkInAt: Timestamp.fromDate(input.startedAt),
      checkOutAt: Timestamp.fromDate(input.finishedAt),
      breaks: [],
      kioskEntry: false,
      source: OFF_SITE_SOURCE,
      offSiteAssignmentId: input.assignmentId,
      scheduledStartAt: pick("scheduledStartAt"),
      scheduledEndAt: pick("scheduledEndAt"),
      scheduledHours: pick("scheduledHours"),
      open: false,
      checkoutStatus: "none",
      createdAt: Timestamp.fromDate(input.finishedAt),
    },
  };
}

interface PendingHours {
  id: string;
  organizationId: string;
  branchId: string;
  employeeUid: string;
  employeeName: string;
  sourceEntryId: string | null;
  startedAt: Date | null;
  finishedAt: Date | null;
}

/**
 * Adds the working hours of a finished flagged assignment to attendance, once
 * (the entry id is derived from the assignment, so a retry never doubles it).
 * Does nothing for an unflagged or unfinished assignment. The entry joins its
 * shift date's overtime calculation, so time inside an accepted overtime
 * window counts as overtime and other time beyond the schedule is shown as
 * extra time. Returns the entry id.
 */
export async function recordOffSiteHours(
  db: SqlExecutor,
  firestore: Firestore,
  assignmentId: string,
): Promise<string | null> {
  const row = await selectOne<PendingHours & { attendanceEntryId: string | null }>(
    db,
    `SELECT a.id, a.organization_id AS "organizationId", a.branch_id AS "branchId",
            a.employee_uid AS "employeeUid", a.employee_name AS "employeeName",
            a.attendance_source_entry_id AS "sourceEntryId",
            a.attendance_entry_id AS "attendanceEntryId",
            (SELECT min(e.occurred_at) FROM off_site_work_event e
              WHERE e.assignment_id = a.id AND e.event_type = 'started') AS "startedAt",
            (SELECT max(e.occurred_at) FROM off_site_work_event e
              WHERE e.assignment_id = a.id
                AND e.event_type IN ('completed', 'unable_to_complete')) AS "finishedAt"
       FROM off_site_work_assignment a
      WHERE a.id = $1 AND a.finish_without_return
        AND a.status IN ('completed', 'unable_to_complete')`,
    [assignmentId],
  );
  if (!row) return null;
  if (row.attendanceEntryId) return row.attendanceEntryId;
  if (!row.startedAt || !row.finishedAt) return null;

  const sourceSnap = row.sourceEntryId
    ? await firestore.collection(ENTRIES).doc(row.sourceEntryId).get()
    : null;
  const entry = offSiteEntryData({
    assignmentId: row.id,
    organizationId: row.organizationId,
    branchId: row.branchId,
    employeeUid: row.employeeUid,
    employeeName: row.employeeName,
    startedAt: new Date(row.startedAt),
    finishedAt: new Date(row.finishedAt),
    source: sourceSnap?.exists ? sourceSnap.data() ?? null : null,
  });
  const windows = await loadWindowsForWorkDate(
    db,
    row.organizationId,
    row.employeeUid,
    entry.data.workDateString as string,
  );
  await firestore.runTransaction(async (tx) => {
    const ref = firestore.collection(ENTRIES).doc(entry.id);
    if ((await tx.get(ref)).exists) return;
    await recomputeDayOvertime(
      firestore,
      tx,
      row.employeeUid,
      row.organizationId,
      entry.data.workDateString as string,
      windows,
      {
        id: entry.id,
        checkOutAt: new Date(row.finishedAt!),
        create: { data: entry.data, checkInAt: new Date(row.startedAt!) },
      },
    );
  });
  await db.query(
    `UPDATE off_site_work_assignment SET attendance_entry_id = $2 WHERE id = $1`,
    [assignmentId, entry.id],
  );
  return entry.id;
}

/**
 * Retries hours entries that could not be written when the assignment was
 * finished (attendance is in Firestore, the assignment in SQL, so they cannot
 * commit together). Called by the 15-minute sweep.
 */
export async function healOffSiteHours(db: SqlExecutor, firestore: Firestore): Promise<number> {
  const pending = await select<{ id: string }>(
    db,
    `SELECT id FROM off_site_work_assignment
      WHERE finish_without_return AND attendance_entry_id IS NULL
        AND status IN ('completed', 'unable_to_complete')
        AND latest_milestone_at > now() - interval '14 days'
        AND (attendance_retry_at IS NULL OR attendance_retry_at <= now())
      ORDER BY attendance_retry_at NULLS FIRST, latest_milestone_at, id LIMIT 100`,
    [],
  );
  let healed = 0;
  const BATCH_SIZE = 10;
  for (let i = 0; i < pending.length; i += BATCH_SIZE) {
    const chunk = pending.slice(i, i + BATCH_SIZE);
    const results = await Promise.allSettled(
      chunk.map(async ({ id }) => {
        try {
          const entry = await recordOffSiteHours(db, firestore, id);
          if (entry) return true;
        } catch (error) {
          logger.error("Off-site hours entry failed", { assignmentId: id, error });
        }
        await db.query(
          `UPDATE off_site_work_assignment
              SET attendance_retry_count = attendance_retry_count + 1,
                  attendance_retry_at = now() + LEAST(360, power(2, LEAST(attendance_retry_count, 8))) * interval '5 minutes'
            WHERE id = $1 AND attendance_entry_id IS NULL`,
          [id],
        );
        return false;
      }),
    );
    for (const r of results) {
      if (r.status === "fulfilled" && r.value) healed++;
    }
  }
  return healed;
}

/** Refuses a check-in while a flagged assignment is being worked. */
export async function assertNoActiveOffSiteShift(
  db: SqlExecutor,
  employeeUids: readonly string[],
  message: string,
  asConflict = false,
): Promise<void> {
  if (employeeUids.length === 0) return;
  const active = await selectOne<{ employeeUid: string }>(
    db,
    `SELECT employee_uid AS "employeeUid" FROM off_site_work_assignment
      WHERE employee_uid = ANY($1::text[]) AND finish_without_return
        AND status IN ('in_progress', 'arrived') LIMIT 1`,
    [[...employeeUids]],
  );
  if (!active) return;
  throw asConflict ? conflict(message) : precondition(message);
}

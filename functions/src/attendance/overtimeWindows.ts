import type { SqlExecutor } from "../db/executor";
import { workDateStart } from "../time/workDate";
import type { ClosedSession } from "./overtime";

const HOUR_MS = 60 * 60 * 1000;

/** An accepted overtime window: the only time that counts as paid overtime. */
export interface OvertimeWindow {
  id: string;
  startAt: Date;
  endAt: Date;
}

/** Overtime a closed session earned inside accepted windows. */
export interface WindowOvertime {
  hours: number;
  windowIds: string[];
}

interface Span {
  start: number;
  end: number;
}

/** The time actually worked in a session: check-in to check-out, less breaks. */
function workedSpans(session: ClosedSession): Span[] {
  const start = session.checkInAt.getTime();
  const end = session.checkOutAt.getTime();
  if (end <= start) return [];
  const pauses = session.breaks
    .map((pause) => ({
      start: Math.max(start, pause.startAt.getTime()),
      end: Math.min(end, (pause.endAt ?? session.checkOutAt).getTime()),
    }))
    .filter((pause) => pause.end > pause.start)
    .sort((a, b) => a.start - b.start);
  const spans: Span[] = [];
  let cursor = start;
  for (const pause of pauses) {
    if (pause.start > cursor) spans.push({ start: cursor, end: pause.start });
    cursor = Math.max(cursor, pause.end);
  }
  if (cursor < end) spans.push({ start: cursor, end });
  return spans;
}

/**
 * Hours each session worked inside the accepted windows, two decimals. Time
 * outside every window, and time on break, never counts. Sessions of one
 * employee never overlap and neither do their windows, so nothing counts twice.
 */
export function windowOvertimeBySession(
  sessions: readonly ClosedSession[],
  windows: readonly OvertimeWindow[],
): Map<string, WindowOvertime> {
  const result = new Map<string, WindowOvertime>();
  for (const session of sessions) {
    const spans = workedSpans(session);
    let ms = 0;
    const windowIds: string[] = [];
    for (const window of windows) {
      let overlap = 0;
      for (const span of spans) {
        overlap += Math.max(
          0,
          Math.min(span.end, window.endAt.getTime()) - Math.max(span.start, window.startAt.getTime()),
        );
      }
      if (overlap > 0) {
        ms += overlap;
        windowIds.push(window.id);
      }
    }
    result.set(session.id, { hours: Math.round((ms / HOUR_MS) * 100) / 100, windowIds });
  }
  return result;
}

/**
 * Accepted windows of [employeeUid] that could touch the sessions of one shift
 * date: a day before the date starts to two days after (a night shift runs past
 * midnight). Read before a Firestore transaction, as the schedule is.
 */
export async function loadWindowsForWorkDate(
  db: SqlExecutor,
  organizationId: string,
  employeeUid: string,
  workDate: string,
): Promise<OvertimeWindow[]> {
  const dayStart = workDateStart(workDate).getTime();
  const rows = await db.query<{ id: string; startAt: Date | string; endAt: Date | string }>(
    `SELECT id, start_at AS "startAt", end_at AS "endAt"
       FROM overtime_request
      WHERE organization_id = $1 AND employee_uid = $2 AND status = 'accepted'
        AND start_at < $4::timestamptz AND end_at > $3::timestamptz
      ORDER BY start_at`,
    [
      organizationId,
      employeeUid,
      new Date(dayStart - 24 * HOUR_MS).toISOString(),
      new Date(dayStart + 72 * HOUR_MS).toISOString(),
    ],
  );
  return rows.map((row) => ({
    id: row.id,
    startAt: new Date(row.startAt),
    endAt: new Date(row.endAt),
  }));
}

import type { OvertimeWindow } from "./overtimeWindows";
import type { ShiftWindow } from "./shiftWindow";

const MINUTE_MS = 60_000;

/**
 * [end], moved to the end of every accepted window that is already running by
 * then (it starts at or before the end), repeatedly. Overtime right after a
 * shift therefore pushes the end of the day out; a window that starts later,
 * after a gap, does not (the employee checks out in between and back in).
 */
export function extendThroughWindows(end: Date, windows: readonly OvertimeWindow[]): Date {
  const sorted = [...windows].sort((a, b) => a.startAt.getTime() - b.startAt.getTime());
  let current = end.getTime();
  for (const window of sorted) {
    if (window.startAt.getTime() <= current && window.endAt.getTime() > current) {
      current = window.endAt.getTime();
    }
  }
  return new Date(current);
}

/**
 * The accepted window that covers [at]: from [earlyMinutes] before it starts
 * until it ends. Used to let an employee check in for overtime, including on a
 * day off.
 */
export function windowCovering(
  at: Date,
  windows: readonly OvertimeWindow[],
  earlyMinutes: number,
): OvertimeWindow | null {
  const time = at.getTime();
  return (
    windows.find(
      (window) =>
        time >= window.startAt.getTime() - earlyMinutes * MINUTE_MS && time < window.endAt.getTime(),
    ) ?? null
  );
}

/**
 * What a check-in at [checkInAt] is scheduled for, for its reminder times.
 * - Inside the day's shift: the shift, ending when any overtime that follows it
 *   ends (so no check-out is asked for between the shift and its overtime).
 * - Otherwise inside an accepted overtime window: that window, likewise extended.
 * - Otherwise the shift as it was (null on a day off or without a schedule).
 */
export function scheduleForCheckIn(
  checkInAt: Date,
  shift: ShiftWindow | null,
  windows: readonly OvertimeWindow[],
  earlyMinutes: number,
  shiftDate: string,
): ShiftWindow | null {
  const time = checkInAt.getTime();
  const inShift =
    shift !== null &&
    time >= shift.startAt.getTime() - earlyMinutes * MINUTE_MS &&
    time <= shift.endAt.getTime();
  if (shift && inShift) {
    return { ...shift, endAt: extendThroughWindows(shift.endAt, windows) };
  }
  const covering = windowCovering(checkInAt, windows, earlyMinutes);
  if (!covering) return shift;
  return {
    shiftDate,
    startAt: covering.startAt,
    endAt: extendThroughWindows(covering.endAt, windows),
    scheduledHours: shift?.scheduledHours ?? 0,
  };
}

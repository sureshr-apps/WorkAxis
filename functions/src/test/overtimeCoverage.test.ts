import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { extendThroughWindows, scheduleForCheckIn, windowCovering } from "../attendance/overtimeCoverage";
import type { OvertimeWindow } from "../attendance/overtimeWindows";
import { deadlinesFromEnd, DEFAULT_ATTENDANCE_TIMING, sessionDeadlines } from "../attendance/sessionPolicy";
import { shiftOn, type ScheduleSpan } from "../attendance/shiftWindow";

// Times are Asia/Kolkata (+05:30). 23 Nov 2026 is a Monday.
const ist = (local: string) => new Date(`${local}+05:30`);
const early: ScheduleSpan = {
  effectiveFrom: "2026-01-01",
  shiftHours: "06:00 AM - 02:00 PM",
  dailyWorkHours: 8,
  weeklyDaysOff: [0],
};
const window = (id: string, from: string, to: string): OvertimeWindow => ({
  id,
  startAt: ist(`2026-11-23T${from}:00`),
  endAt: ist(`2026-11-23T${to}:00`),
});
const shift = shiftOn([early], "2026-11-23")!;
const EARLY = DEFAULT_ATTENDANCE_TIMING.earlyCheckInMinutes;

describe("overtime and the end of a session", () => {
  it("case 1: overtime right after the shift moves the end to the overtime's end", () => {
    const overtime = [window("a", "14:00", "16:00")];

    assert.equal(
      extendThroughWindows(shift.endAt, overtime).getTime(),
      ist("2026-11-23T16:00:00").getTime(),
    );
    const scheduled = scheduleForCheckIn(ist("2026-11-23T06:00:00"), shift, overtime, EARLY, "2026-11-23")!;
    assert.equal(scheduled.endAt.getTime(), ist("2026-11-23T16:00:00").getTime());
    // The check-out reminder follows the overtime, not the shift.
    const deadlines = sessionDeadlines(ist("2026-11-23T06:00:00"), scheduled, DEFAULT_ATTENDANCE_TIMING);
    assert.equal(deadlines.reminderAt?.getTime(), ist("2026-11-23T16:30:00").getTime());
  });

  it("chains overtime windows that run on from one another", () => {
    const overtime = [window("b", "16:00", "17:00"), window("a", "14:00", "16:00")];
    assert.equal(
      extendThroughWindows(shift.endAt, overtime).getTime(),
      ist("2026-11-23T17:00:00").getTime(),
    );
  });

  it("case 2: overtime after a gap leaves the shift's end alone", () => {
    const overtime = [window("a", "16:00", "18:00")];

    assert.equal(extendThroughWindows(shift.endAt, overtime).getTime(), shift.endAt.getTime());
    const scheduled = scheduleForCheckIn(ist("2026-11-23T06:00:00"), shift, overtime, EARLY, "2026-11-23")!;
    assert.equal(scheduled.endAt.getTime(), shift.endAt.getTime());
  });

  it("case 2: a check-in for the overtime is scheduled to end with the overtime", () => {
    const overtime = [window("a", "16:00", "18:00")];

    const scheduled = scheduleForCheckIn(ist("2026-11-23T16:00:00"), shift, overtime, EARLY, "2026-11-23")!;

    assert.equal(scheduled.startAt.getTime(), ist("2026-11-23T16:00:00").getTime());
    assert.equal(scheduled.endAt.getTime(), ist("2026-11-23T18:00:00").getTime());
    assert.equal(scheduled.scheduledHours, shift.scheduledHours);
    const deadlines = sessionDeadlines(ist("2026-11-23T16:00:00"), scheduled, DEFAULT_ATTENDANCE_TIMING);
    assert.equal(deadlines.reminderAt?.getTime(), ist("2026-11-23T18:30:00").getTime());
  });

  it("lets an early check-in for overtime count as the overtime", () => {
    const overtime = [window("a", "16:00", "18:00")];
    assert.ok(windowCovering(ist("2026-11-23T15:00:00"), overtime, EARLY));
    assert.equal(windowCovering(ist("2026-11-23T13:00:00"), overtime, EARLY), null);
    assert.equal(windowCovering(ist("2026-11-23T18:00:00"), overtime, EARLY), null);
  });

  it("schedules overtime on a day off even without a shift", () => {
    const overtime = [window("a", "10:00", "12:00")];
    const scheduled = scheduleForCheckIn(ist("2026-11-23T10:00:00"), null, overtime, EARLY, "2026-11-23")!;
    assert.equal(scheduled.endAt.getTime(), ist("2026-11-23T12:00:00").getTime());
    assert.equal(scheduled.scheduledHours, 0);
  });

  it("changes nothing without overtime", () => {
    assert.deepEqual(scheduleForCheckIn(ist("2026-11-23T06:00:00"), shift, [], EARLY, "2026-11-23"), shift);
    assert.equal(scheduleForCheckIn(ist("2026-11-23T20:00:00"), shift, [], EARLY, "2026-11-23"), shift);
    assert.equal(scheduleForCheckIn(ist("2026-11-22T10:00:00"), null, [], EARLY, "2026-11-22"), null);
  });

  it("builds deadlines from an end the same way as from a shift", () => {
    const checkIn = ist("2026-11-23T06:00:00");
    assert.deepEqual(
      deadlinesFromEnd(checkIn, shift.endAt, DEFAULT_ATTENDANCE_TIMING),
      sessionDeadlines(checkIn, shift, DEFAULT_ATTENDANCE_TIMING),
    );
    assert.equal(deadlinesFromEnd(checkIn, null, DEFAULT_ATTENDANCE_TIMING).reminderAt, null);
  });
});

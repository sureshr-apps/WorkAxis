import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { windowOvertimeBySession, type OvertimeWindow } from "../attendance/overtimeWindows";
import type { ClosedSession } from "../attendance/overtime";

const ist = (local: string) => new Date(`2026-12-07T${local}:00+05:30`);
const session = (
  id: string,
  from: string,
  to: string,
  breaks: ClosedSession["breaks"] = [],
): ClosedSession => ({ id, checkInAt: ist(from), checkOutAt: ist(to), breaks });
const window = (id: string, from: string, to: string): OvertimeWindow => ({
  id, startAt: ist(from), endAt: ist(to),
});
const hours = (map: ReturnType<typeof windowOvertimeBySession>, id: string) => map.get(id)?.hours;

describe("overtime inside accepted windows", () => {
  it("counts the overlap of worked time and the window", () => {
    const result = windowOvertimeBySession(
      [session("s", "09:00", "20:00")],
      [window("w", "18:00", "21:00")],
    );
    assert.equal(hours(result, "s"), 2);
    assert.deepEqual(result.get("s")?.windowIds, ["w"]);
  });

  it("counts nothing for work outside every window, or without windows", () => {
    assert.equal(hours(windowOvertimeBySession([session("s", "09:00", "20:00")], []), "s"), 0);
    const outside = windowOvertimeBySession(
      [session("s", "09:00", "17:00")],
      [window("w", "18:00", "20:00")],
    );
    assert.equal(hours(outside, "s"), 0);
    assert.deepEqual(outside.get("s")?.windowIds, []);
  });

  it("leaves breaks out and stops at a corrected check-out", () => {
    const withBreak = windowOvertimeBySession(
      [session("s", "09:00", "20:00", [{ startAt: ist("18:30"), endAt: ist("19:00") }])],
      [window("w", "18:00", "20:00")],
    );
    assert.equal(hours(withBreak, "s"), 1.5);
    const shortened = windowOvertimeBySession(
      [session("s", "09:00", "18:30")],
      [window("w", "18:00", "20:00")],
    );
    assert.equal(hours(shortened, "s"), 0.5);
  });

  it("treats a break left open as lasting until check-out", () => {
    const result = windowOvertimeBySession(
      [session("s", "09:00", "20:00", [{ startAt: ist("19:00"), endAt: null }])],
      [window("w", "18:00", "20:00")],
    );
    assert.equal(hours(result, "s"), 1);
  });

  it("adds several windows and several sessions without counting time twice", () => {
    const result = windowOvertimeBySession(
      [session("a", "17:00", "19:00"), session("b", "19:30", "21:30")],
      [window("w1", "18:00", "19:00"), window("w2", "19:00", "22:00")],
    );
    assert.equal(hours(result, "a"), 1);
    assert.equal(hours(result, "b"), 2);
    assert.deepEqual(result.get("a")?.windowIds, ["w1"]);
    assert.deepEqual(result.get("b")?.windowIds, ["w2"]);
  });

  it("works across midnight", () => {
    const night = (local: string, day: number) => new Date(`2026-12-0${day}T${local}:00+05:30`);
    const result = windowOvertimeBySession(
      [{ id: "n", checkInAt: night("21:00", 7), checkOutAt: night("02:00", 8), breaks: [] }],
      [{ id: "w", startAt: night("23:00", 7), endAt: night("01:00", 8) }],
    );
    assert.equal(hours(result, "n"), 2);
  });
});

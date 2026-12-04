import assert from "node:assert/strict";
import { test } from "node:test";
import { assertPunchAllowed, assertScheduledWorkday, assertWithinSessionLimit } from "../attendance/punchRules";
import { DomainError } from "../errors";

test("weekly days off block every attendance punch by business date", () => {
  assert.throws(() => assertScheduledWorkday("2026-11-22", [0])); // Sunday
  assert.doesNotThrow(() => assertScheduledWorkday("2026-11-23", [0]));
  assert.throws(() => assertScheduledWorkday("2026-11-23", [1])); // Monday
  // Several days off: Saturday and Sunday both blocked, Monday allowed.
  assert.throws(() => assertScheduledWorkday("2026-11-21", [0, 6]));
  assert.throws(() => assertScheduledWorkday("2026-11-22", [0, 6]));
  assert.doesNotThrow(() => assertScheduledWorkday("2026-11-23", [0, 6]));
  // No day off: every day is a workday.
  assert.doesNotThrow(() => assertScheduledWorkday("2026-11-22", []));
});

test("no check-out or break is recorded past the session limit", () => {
  const expiresAt = new Date("2026-11-24T16:30:00Z"); // 10 PM IST
  const before = new Date("2026-11-24T16:29:00Z");
  const after = new Date("2026-11-24T16:31:00Z");
  assert.doesNotThrow(() => assertWithinSessionLimit("checkOut", expiresAt, before));
  for (const kind of ["checkOut", "breakStart", "breakEnd"] as const) {
    assert.throws(
      () => assertWithinSessionLimit(kind, expiresAt, after),
      (e) => e instanceof DomainError && e.code === "failed-precondition" &&
        e.details?.reason === "sessionLimitExceeded",
    );
  }
  // Check-in never hits the limit; sessions without one are unaffected.
  assert.doesNotThrow(() => assertWithinSessionLimit("checkIn", expiresAt, after));
  assert.doesNotThrow(() => assertWithinSessionLimit("checkOut", null, after));
});

test("a new session may start after an earlier session is closed", () => {
  // assertPunchAllowed validates one session. The guard document decides
  // whether another session is currently open for this employee/day.
  assert.doesNotThrow(() =>
    assertPunchAllowed("checkIn", {
      breaks: [],
    }),
  );
});

test("a second check-in is rejected while its session is still open", () => {
  assert.throws(() =>
    assertPunchAllowed("checkIn", {
      checkInAt: new Date("2026-11-22T03:00:00Z"),
      breaks: [],
    }),
  );
});

import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { Timestamp, type QueryDocumentSnapshot } from "firebase-admin/firestore";
import { planAlertClosures } from "../attendance/locationAlertStore";
import {
  alertId,
  assessGap,
  clampEnd,
  durationSeconds,
  gapAlertId,
  locationTracking,
  unauthorizedTotals,
  validateAlertReport,
} from "../attendance/locationTracking";
import { DomainError } from "../errors";

const ist = (local: string) => new Date(`${local}+05:30`);
const code = (expected: string) => (e: unknown) => e instanceof DomainError && e.code === expected;

describe("location tracking settings", () => {
  it("is off by default and needs geolocation", () => {
    assert.deepEqual(locationTracking(undefined), {
      enabled: false, warningMinutes: 10, alertMinutes: 15,
      countGapsAsUnauthorized: true, heartbeatMinutes: 10, silenceMinutes: 25,
    });
    assert.equal(locationTracking({ trackLocationDuringShift: true }).enabled, true);
    assert.equal(locationTracking({ trackLocationDuringShift: true, requireGeolocation: false }).enabled, false);
  });

  it("reads minutes, falling back for bad values and keeping the alert after the warning", () => {
    assert.deepEqual(
      locationTracking({ trackLocationDuringShift: true, locationWarningMinutes: 5, locationAlertMinutes: 20 }),
      {
        enabled: true, warningMinutes: 5, alertMinutes: 20,
        countGapsAsUnauthorized: true, heartbeatMinutes: 10, silenceMinutes: 30,
      },
    );
    // Gaps count unless the organization turns that off.
    assert.equal(locationTracking({ countTrackingGapsAsUnauthorized: false }).countGapsAsUnauthorized, false);
    assert.equal(locationTracking({ countTrackingGapsAsUnauthorized: "no" }).countGapsAsUnauthorized, true);
    const bad = locationTracking({ locationWarningMinutes: 0, locationAlertMinutes: 500 });
    assert.equal(bad.warningMinutes, 10);
    assert.equal(bad.alertMinutes, 15);
    // An alert not after the warning is moved to one minute after it.
    assert.equal(locationTracking({ locationWarningMinutes: 30, locationAlertMinutes: 20 }).alertMinutes, 31);
  });
});

describe("location alert reports", () => {
  const settings = locationTracking({ trackLocationDuringShift: true });
  const checkInAt = ist("2026-11-24T06:00:00");

  it("derives one alert id from the employee, session and start", () => {
    const id = alertId("emp", "entry", ist("2026-11-24T10:00:00"));
    assert.equal(id, alertId("emp", "entry", ist("2026-11-24T10:00:00")));
    assert.notEqual(id, alertId("emp", "entry", ist("2026-11-24T10:01:00")));
    assert.notEqual(id, alertId("other", "entry", ist("2026-11-24T10:00:00")));
    assert.match(id, /^[0-9a-f]{32}$/);
  });

  it("accepts a period that lasted about the alert time", () => {
    const outsideSince = ist("2026-11-24T10:00:00");
    validateAlertReport({ outsideSince, checkInAt, now: ist("2026-11-24T10:15:30"), settings });
    // A minute of clock slack.
    validateAlertReport({ outsideSince, checkInAt, now: ist("2026-11-24T10:14:10"), settings });
  });

  it("rejects impossible periods", () => {
    const base = { checkInAt, settings, now: ist("2026-11-24T10:20:00") };
    assert.throws(
      () => validateAlertReport({ ...base, outsideSince: ist("2026-11-24T05:00:00") }),
      code("invalid-argument"),
    ); // before check-in
    assert.throws(
      () => validateAlertReport({ ...base, outsideSince: ist("2026-11-24T10:30:00") }),
      code("invalid-argument"),
    ); // in the future
    assert.throws(
      () => validateAlertReport({ ...base, outsideSince: ist("2026-11-24T10:10:00") }),
      code("invalid-argument"),
    ); // only 10 minutes: too short for an alert
    assert.throws(
      () => validateAlertReport({ ...base, outsideSince: ist("2026-11-24T10:00:00"), settings: { ...settings, enabled: false } }),
      code("failed-precondition"),
    );
    assert.throws(
      () => validateAlertReport({ ...base, outsideSince: ist("2026-11-24T10:00:00"), checkInAt: null }),
      code("failed-precondition"),
    );
  });

  it("ends a period between its start and now", () => {
    const since = ist("2026-11-24T10:00:00");
    const now = ist("2026-11-24T11:00:00");
    assert.equal(clampEnd(since, ist("2026-11-24T10:40:00"), now).getTime(), ist("2026-11-24T10:40:00").getTime());
    assert.equal(clampEnd(since, ist("2026-11-24T09:00:00"), now).getTime(), since.getTime());
    assert.equal(clampEnd(since, ist("2026-11-24T12:00:00"), now).getTime(), now.getTime());
    assert.equal(durationSeconds(since, ist("2026-11-24T10:40:00")), 2400);
  });
});

describe("tracking gaps", () => {
  const checkInAt = ist("2026-11-24T06:00:00");
  const now = ist("2026-11-24T12:00:00");
  const base = { checkInAt, now, alertMinutes: 15 };

  it("is not a gap when this run began before the last heartbeat (no signal only)", () => {
    const result = assessGap({
      ...base,
      lastTrackedAt: ist("2026-11-24T10:00:00"),
      trackingSince: ist("2026-11-24T06:01:00"),
      previousRunEndedAt: null,
    });
    assert.equal(result.continuous, true);
    assert.equal(result.long, false);
  });

  it("finds the gap between where the previous run ended and where this one began", () => {
    const result = assessGap({
      ...base,
      lastTrackedAt: ist("2026-11-24T10:00:00"),
      trackingSince: ist("2026-11-24T11:00:00"),
      previousRunEndedAt: ist("2026-11-24T10:04:00"),
    });
    assert.equal(result.continuous, false);
    assert.equal(result.long, true);
    assert.equal(result.from.getTime(), ist("2026-11-24T10:04:00").getTime());
    assert.equal(result.to.getTime(), ist("2026-11-24T11:00:00").getTime());
    // Without the phone's own figure, the last heartbeat starts the gap.
    const fromHeartbeat = assessGap({
      ...base,
      lastTrackedAt: ist("2026-11-24T10:00:00"),
      trackingSince: ist("2026-11-24T11:00:00"),
      previousRunEndedAt: null,
    });
    assert.equal(fromHeartbeat.from.getTime(), ist("2026-11-24T10:00:00").getTime());
  });

  it("ignores gaps shorter than the alert time and clamps what the phone claims", () => {
    assert.equal(
      assessGap({
        ...base,
        lastTrackedAt: ist("2026-11-24T10:00:00"),
        trackingSince: ist("2026-11-24T10:10:00"),
        previousRunEndedAt: null,
      }).long,
      false,
    );
    // Claims before check-in or after now are pulled into the session.
    const clamped = assessGap({
      ...base,
      lastTrackedAt: ist("2026-11-24T10:00:00"),
      trackingSince: ist("2026-11-24T13:00:00"),
      previousRunEndedAt: ist("2026-11-24T04:00:00"),
    });
    assert.equal(clamped.from.getTime(), checkInAt.getTime());
    assert.equal(clamped.to.getTime(), now.getTime());
  });

  it("derives one gap id from the employee, session and start", () => {
    const id = gapAlertId("emp", "entry", ist("2026-11-24T10:04:00"));
    assert.equal(id, gapAlertId("emp", "entry", ist("2026-11-24T10:04:00")));
    assert.notEqual(id, alertId("emp", "entry", ist("2026-11-24T10:04:00")));
  });
});

describe("unauthorized time outside", () => {
  it("leaves out gaps the organization does not count", () => {
    assert.deepEqual(
      unauthorizedTotals([
        { status: "closed", authorization: "pending", durationSeconds: 1000, counted: false },
        { status: "closed", authorization: "pending", durationSeconds: 500, counted: true },
        { status: "closed", authorization: "pending", durationSeconds: 300 }, // older alerts count
        { status: "voided", authorization: "pending", durationSeconds: 0, counted: false },
      ]),
      { unauthorizedOutsideSeconds: 800, outsideAlertCount: 2 },
    );
  });

  it("adds closed, unauthorized periods only", () => {
    assert.deepEqual(unauthorizedTotals([]), { unauthorizedOutsideSeconds: 0, outsideAlertCount: 0 });
    assert.deepEqual(
      unauthorizedTotals([
        { status: "closed", authorization: "pending", durationSeconds: 2400 },
        { status: "closed", authorization: "unauthorized", durationSeconds: 1200 },
        { status: "closed", authorization: "authorized", durationSeconds: 3600 }, // excluded
        { status: "open", authorization: "pending", durationSeconds: null }, // not closed yet
      ]),
      { unauthorizedOutsideSeconds: 3600, outsideAlertCount: 2 },
    );
  });

  it("closes open alerts at check-out as estimated and totals them", () => {
    const doc = (id: string, data: Record<string, unknown>) =>
      ({ id, ref: { path: `location_alerts/${id}` }, data: () => data }) as unknown as QueryDocumentSnapshot;
    const plan = planAlertClosures([
      doc("closed", { status: "closed", authorization: "pending", durationSeconds: 1000 }),
      doc("authorized", { status: "closed", authorization: "authorized", durationSeconds: 5000 }),
      doc("open", { status: "open", authorization: "pending", outsideSince: Timestamp.fromDate(ist("2026-11-24T12:00:00")) }),
    ], ist("2026-11-24T12:30:00"));
    assert.equal(plan.updates.length, 1);
    assert.equal(plan.updates[0].data.status, "closed");
    assert.equal(plan.updates[0].data.endEstimated, true);
    assert.equal(plan.updates[0].data.durationSeconds, 1800);
    assert.deepEqual(plan.totals, { unauthorizedOutsideSeconds: 2800, outsideAlertCount: 2 });
    // An open gap counts only when the organization counts gaps.
    const gap = doc("gap", {
      kind: "gap", status: "open", authorization: "pending",
      outsideSince: Timestamp.fromDate(ist("2026-11-24T12:00:00")),
    });
    const counted = planAlertClosures([gap], ist("2026-11-24T12:30:00"), true);
    assert.equal(counted.updates[0].data.counted, true);
    assert.equal(counted.totals.unauthorizedOutsideSeconds, 1800);
    const notCounted = planAlertClosures([gap], ist("2026-11-24T12:30:00"), false);
    assert.equal(notCounted.updates[0].data.counted, false);
    assert.equal(notCounted.totals.unauthorizedOutsideSeconds, 0);
    // Nothing open: no writes.
    assert.equal(planAlertClosures([doc("closed", { status: "closed", authorization: "pending", durationSeconds: 1000 })], ist("2026-11-24T12:30:00")).updates.length, 0);
  });
});

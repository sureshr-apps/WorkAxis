import { createHash } from "node:crypto";
import { invalid, precondition } from "../errors";

/** Collection of out-of-geofence alerts: `location_alerts/{alertId}`. */
export const LOCATION_ALERTS = "location_alerts";

const MINUTE_MS = 60_000;

export const DEFAULT_LOCATION_WARNING_MINUTES = 10;
export const DEFAULT_LOCATION_ALERT_MINUTES = 15;

/**
 * Why the employee counts as outside the geofence (reported by the phone):
 * outside the fence, location services off, or a mock-location app in use.
 */
export const LOCATION_REASONS = ["outside", "locationOff", "mockedLocation"] as const;
export type LocationReason = (typeof LOCATION_REASONS)[number];

/** `reason` of a gap alert: tracking stopped (phone off, app closed or killed). */
export const GAP_REASON = "trackingInterrupted";

/** How often the phone says it is still tracking. */
export const HEARTBEAT_MINUTES = 10;
/** What the phone says it is doing in a heartbeat. */
export const HEARTBEAT_STATUSES = ["inside", "outside", "unavailable", "paused"] as const;

export type AlertAuthorization = "pending" | "authorized" | "unauthorized";

/**
 * Organization location-tracking settings (organization_settings): tracking
 * runs on the employee's phone; it needs the branch geofence, so it is off
 * when geolocation is not required. The warning is shown on the phone only;
 * the alert is the report sent to the server.
 */
export interface LocationTrackingSettings {
  enabled: boolean;
  warningMinutes: number;
  alertMinutes: number;
  /** Whether time with tracking interrupted counts as unauthorized (default). */
  countGapsAsUnauthorized: boolean;
  heartbeatMinutes: number;
  /**
   * Silence after which the server suspects tracking stopped: the alert time
   * plus one heartbeat, so a single missed heartbeat is not enough.
   */
  silenceMinutes: number;
}

export function locationTracking(settings: Record<string, unknown> | undefined): LocationTrackingSettings {
  const minutes = (key: string, fallback: number, min: number, max: number): number => {
    const value = settings?.[key];
    return typeof value === "number" && Number.isInteger(value) && value >= min && value <= max
      ? value
      : fallback;
  };
  const warningMinutes = minutes("locationWarningMinutes", DEFAULT_LOCATION_WARNING_MINUTES, 1, 120);
  let alertMinutes = minutes("locationAlertMinutes", DEFAULT_LOCATION_ALERT_MINUTES, 2, 240);
  // The alert always comes after the warning.
  if (alertMinutes <= warningMinutes) alertMinutes = warningMinutes + 1;
  return {
    enabled: settings?.trackLocationDuringShift === true && settings?.requireGeolocation !== false,
    warningMinutes,
    alertMinutes,
    countGapsAsUnauthorized: settings?.countTrackingGapsAsUnauthorized !== false,
    heartbeatMinutes: HEARTBEAT_MINUTES,
    silenceMinutes: alertMinutes + HEARTBEAT_MINUTES,
  };
}

/** Deterministic alert id: reporting the same outside period twice is one alert. */
export function alertId(employeeUid: string, entryId: string, outsideSince: Date): string {
  return createHash("sha256")
    .update(`${employeeUid}:${entryId}:${outsideSince.toISOString()}`)
    .digest("hex")
    .slice(0, 32);
}

/**
 * Validates an alert report. The phone reports once the employee has been
 * outside for the alert time, so the period must start after check-in, not
 * in the future, and have lasted about that long (a minute of slack for clock
 * differences).
 */
export function validateAlertReport(input: {
  outsideSince: Date;
  checkInAt: Date | null;
  now: Date;
  settings: LocationTrackingSettings;
}): void {
  const { outsideSince, checkInAt, now, settings } = input;
  if (!settings.enabled) throw precondition("Location tracking is off for your organization.");
  if (!checkInAt) throw precondition("You have no open attendance session.");
  if (outsideSince.getTime() < checkInAt.getTime()) {
    throw invalid("The outside period cannot start before check-in.");
  }
  if (outsideSince.getTime() > now.getTime()) throw invalid("The outside period cannot start in the future.");
  const elapsed = now.getTime() - outsideSince.getTime();
  if (elapsed < settings.alertMinutes * MINUTE_MS - MINUTE_MS) {
    throw invalid("The outside period is shorter than the alert time.");
  }
}

/** Deterministic id of a gap alert: one gap, one alert, however it is found. */
export function gapAlertId(employeeUid: string, entryId: string, from: Date): string {
  return createHash("sha256")
    .update(`gap:${employeeUid}:${entryId}:${from.toISOString()}`)
    .digest("hex")
    .slice(0, 32);
}

export interface GapAssessment {
  /** The phone tracked without a break since the last heartbeat. */
  continuous: boolean;
  from: Date;
  to: Date;
  /** The break in tracking lasted at least the alert time. */
  long: boolean;
}

/**
 * Decides, from a heartbeat, whether tracking was interrupted. The phone says
 * when its current run of tracking began ([trackingSince]) and, after a
 * restart, when the previous run ended ([previousRunEndedAt]). A run that
 * began before the last heartbeat covers it even if heartbeats could not be
 * sent (no signal), so being offline is not a gap. Otherwise the gap is from
 * where the previous run ended (else the last heartbeat) to where this run
 * began. Clamped between check-in and [now].
 */
export function assessGap(input: {
  lastTrackedAt: Date;
  trackingSince: Date;
  previousRunEndedAt: Date | null;
  checkInAt: Date;
  now: Date;
  alertMinutes: number;
}): GapAssessment {
  const { lastTrackedAt, trackingSince, previousRunEndedAt, checkInAt, now, alertMinutes } = input;
  const clamp = (value: Date, low: Date, high: Date) =>
    new Date(Math.min(Math.max(value.getTime(), low.getTime()), high.getTime()));
  const from = clamp(previousRunEndedAt ?? lastTrackedAt, checkInAt, now);
  const to = clamp(trackingSince, from, now);
  const continuous = trackingSince.getTime() <= lastTrackedAt.getTime() + MINUTE_MS;
  return {
    continuous,
    from,
    to,
    long: !continuous && to.getTime() - from.getTime() >= alertMinutes * MINUTE_MS,
  };
}

/** When an outside period ended, never before it started or after [now]. */
export function clampEnd(outsideSince: Date, reportedEnd: Date, now: Date): Date {
  return new Date(Math.min(Math.max(reportedEnd.getTime(), outsideSince.getTime()), now.getTime()));
}

export function durationSeconds(from: Date, to: Date): number {
  return Math.max(0, Math.round((to.getTime() - from.getTime()) / 1000));
}

export interface AlertSummary {
  status: string;
  authorization: string;
  durationSeconds?: number | null;
  /** False for time that does not count (a gap while the organization does not count gaps). */
  counted?: boolean | null;
}

/**
 * Unauthorized time outside the geofence for one session: the closed outside
 * periods a manager has not authorized. Open periods count once they close.
 */
export function unauthorizedTotals(alerts: readonly AlertSummary[]): {
  unauthorizedOutsideSeconds: number;
  outsideAlertCount: number;
} {
  let seconds = 0;
  let count = 0;
  for (const alert of alerts) {
    if (alert.status !== "closed" || alert.authorization === "authorized" || alert.counted === false) continue;
    seconds += Math.max(0, Number(alert.durationSeconds ?? 0));
    count++;
  }
  return { unauthorizedOutsideSeconds: seconds, outsideAlertCount: count };
}

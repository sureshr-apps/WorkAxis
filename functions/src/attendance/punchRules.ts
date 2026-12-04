import { MAX_GPS_ACCURACY_METERS } from "../config";
import { DomainError, precondition } from "../errors";
import { SESSION_LIMIT_EXCEEDED } from "./sessionPolicy";
import { evaluateGeofence, type LatLng } from "../geo/distance";

export type PunchKind = "checkIn" | "checkOut" | "breakStart" | "breakEnd";
export const PUNCH_KINDS: readonly PunchKind[] = [
  "checkIn",
  "checkOut",
  "breakStart",
  "breakEnd",
];

/** Rejects punches on any recurring weekly day off. */
export function assertScheduledWorkday(
  workDate: string,
  weeklyDaysOff: readonly number[],
): void {
  if (
    !/^\d{4}-\d{2}-\d{2}$/.test(workDate) ||
    !Array.isArray(weeklyDaysOff) ||
    weeklyDaysOff.some((day) => !Number.isInteger(day) || day < 0 || day > 6)
  ) {
    throw precondition("The employee schedule could not be verified.");
  }
  const day = new Date(`${workDate}T00:00:00.000Z`).getUTCDay();
  if (weeklyDaysOff.includes(day)) {
    throw precondition("Attendance punches are not available on your weekly day off.");
  }
}

/**
 * Past the maximum session length no check-out or break is recorded: the app
 * asks the employee when they left and sends a correction instead
 * (CloseSessionWithCorrection). The result does not depend on whether the
 * background sweep has flagged the session yet.
 */
export function assertWithinSessionLimit(kind: PunchKind, expiresAt: Date | null, now: Date): void {
  if (kind === "checkIn" || !expiresAt) return;
  if (now.getTime() > expiresAt.getTime()) {
    throw new DomainError(
      "failed-precondition",
      "Your session passed the maximum length. Tell us when you left to close it.",
      { reason: SESSION_LIMIT_EXCEEDED },
    );
  }
}

export interface BreakSpan {
  startAt: Date;
  endAt?: Date;
}

export interface DayState {
  checkInAt?: Date;
  checkOutAt?: Date;
  breaks: BreakSpan[];
}

/** Throws unless `kind` is a legal next punch for the day's state. */
export function assertPunchAllowed(
  kind: PunchKind,
  state: DayState,
  allowBreaks = true,
): void {
  const openBreak = state.breaks.some((b) => !b.endAt);
  switch (kind) {
    case "checkIn":
      if (state.checkInAt) throw precondition("You have already checked in today.");
      return;
    case "checkOut":
      if (!state.checkInAt) throw precondition("Check in before checking out.");
      if (state.checkOutAt) throw precondition("You have already checked out today.");
      if (openBreak) throw precondition("End your break before checking out.");
      return;
    case "breakStart":
      if (!allowBreaks) {
        throw precondition("Mid-shift break recording is disabled by your organization.");
      }
      if (!state.checkInAt || state.checkOutAt) throw precondition("You are not on shift.");
      if (openBreak) throw precondition("A break is already in progress.");
      return;
    case "breakEnd":
      if (!openBreak) throw precondition("No break is in progress.");
      return;
  }
}

export interface GeofenceBranch {
  latitude?: number;
  longitude?: number;
  geofenceRadiusMeters?: number;
}

/** Validates the GPS fix against the branch geofence. Returns the distance. */
export function assertInsideGeofence(
  fix: LatLng,
  accuracyMeters: number,
  branch: GeofenceBranch,
  defaultRadiusMeters = 150,
): number {
  const radius =
    branch.geofenceRadiusMeters !== undefined &&
    Number.isFinite(branch.geofenceRadiusMeters) &&
    branch.geofenceRadiusMeters > 0
      ? branch.geofenceRadiusMeters
      : Number.isFinite(defaultRadiusMeters) && defaultRadiusMeters > 0
        ? defaultRadiusMeters
        : 150;
  if (
    branch.latitude === undefined ||
    branch.longitude === undefined ||
    (branch.latitude === 0 && branch.longitude === 0)
  ) {
    throw precondition("This branch has no geofence configured.");
  }
  if (accuracyMeters > MAX_GPS_ACCURACY_METERS) {
    throw precondition("Location accuracy is too low. Move to an open area and retry.");
  }
  const r = evaluateGeofence(
    fix,
    { latitude: branch.latitude, longitude: branch.longitude },
    radius,
  );
  if (!r.inside) throw precondition("You are outside the branch geofence.");
  return r.distanceMeters;
}

/**
 * Push notification content. The title and body never carry coordinates or
 * other sensitive detail, only names, counts and times. The app opens the
 * screen named by the `route` the server picks for each recipient's role.
 */

/** A role that can receive pushes. */
export type PushRole = "employee" | "branchManager" | "orgAdmin";

/** Where in the app a notification leads, before the recipient's role picks the route. */
export type PushArea =
  | "selfAttendance"
  | "attendance"
  | "leaves"
  | "returns"
  | "offSiteWork"
  | "overtime"
  | "shiftSwaps";

export interface PushMessage {
  /** Machine-readable kind, sent as `data.type`. */
  type: string;
  title: string;
  body: string;
  area: PushArea;
  /** Detail id (an off-site assignment, for example). */
  id?: string;
}

/** The app route a notification opens for a recipient with [role]. */
export function routeFor(area: PushArea, role: PushRole, id?: string): string {
  switch (area) {
    case "selfAttendance":
      return role === "branchManager" ? "/branch-manager" : "/employee";
    case "attendance":
      return role === "orgAdmin"
        ? "/organization/attendance"
        : role === "branchManager" ? "/branch-manager/attendance" : "/employee";
    case "leaves":
      return role === "orgAdmin"
        ? "/organization/leaves"
        : role === "branchManager" ? "/branch-manager/leaves" : "/employee/leaves";
    case "returns":
      return role === "orgAdmin"
        ? "/organization/returns"
        : role === "branchManager" ? "/branch-manager/returns" : "/employee/returns";
    case "overtime":
      return role === "orgAdmin"
        ? "/organization/overtime"
        : role === "branchManager" ? "/branch-manager/overtime" : "/employee/overtime";
    case "shiftSwaps":
      return role === "orgAdmin"
        ? "/organization/shift-swaps"
        : role === "branchManager" ? "/branch-manager/shift-swaps" : "/employee/shift-swaps";
    case "offSiteWork": {
      const base = role === "orgAdmin"
        ? "/organization/off-site-work"
        : role === "branchManager" ? "/branch-manager/off-site-work" : "/employee/off-site-work";
      return id ? `${base}/${encodeURIComponent(id)}` : base;
    }
  }
}

const who = (name: string | null | undefined) => (name?.trim() ? name.trim() : "An employee");

// ---------------------------------------------------------------- attendance

export const checkoutReminder = (): PushMessage => ({
  type: "checkoutReminder",
  area: "selfAttendance",
  title: "Time to check out",
  body: "Your shift has ended. Check out when you leave.",
});

/** "6:00 am" in the business timezone. */
export function formatClockTime(at: Date): string {
  return new Intl.DateTimeFormat("en-IN", {
    timeZone: "Asia/Kolkata", hour: "numeric", minute: "2-digit", hour12: true,
  }).format(at);
}

/** The shift has just started and the employee has not checked in. */
export const shiftStarting = (startAt: Date): PushMessage => ({
  type: "shiftStart",
  area: "selfAttendance",
  title: "Your shift has started",
  body: `Your shift started at ${formatClockTime(startAt)}. Check in when you arrive.`,
});

/** An accepted overtime window has just started and the employee is not checked in. */
export const overtimeStarting = (startAt: Date, endAt: Date, id?: string): PushMessage => ({
  type: "overtimeStart",
  area: "selfAttendance",
  id,
  title: "Time to check in for overtime",
  body: `Your overtime runs ${formatClockTime(startAt)} to ${formatClockTime(endAt)}. Check in to start it.`,
});

export const checkoutOverdueForEmployee =(): PushMessage => ({
  type: "checkoutOverdue",
  area: "selfAttendance",
  title: "Check-out overdue",
  body: "You haven't checked out since your shift ended. Check out, or tell us when you left.",
});

export const checkoutOverdueForManagers = (name?: string | null): PushMessage => ({
  type: "checkoutOverdue",
  area: "attendance",
  title: "Check-out overdue",
  body: `${who(name)} hasn't checked out after their shift.`,
});

export const sessionLimitForEmployee = (): PushMessage => ({
  type: "sessionLimit",
  area: "selfAttendance",
  title: "Session limit exceeded",
  body: "Open WorkAxis and tell us when you left. No hours count until your manager approves.",
});

export const sessionLimitForManagers = (name?: string | null): PushMessage => ({
  type: "sessionLimit",
  area: "attendance",
  title: "Session limit exceeded",
  body: `${who(name)} is still checked in past the session limit.`,
});

export const correctionRequested = (name?: string | null): PushMessage => ({
  type: "correctionRequested",
  area: "attendance",
  title: "Check-out correction requested",
  body: `${who(name)} asked you to correct a check-out.`,
});

export const correctionDecided = (approved: boolean): PushMessage => ({
  type: "correctionDecided",
  area: "selfAttendance",
  title: approved ? "Check-out correction approved" : "Check-out correction rejected",
  body: approved
    ? "Your manager approved your check-out time."
    : "Your manager did not approve your check-out time.",
});

// ------------------------------------------------------------------ overtime

const IST = "Asia/Kolkata";

/** "Sat 6 Dec, 6:00 pm to 8:00 pm" in the business timezone (an end on another day names it). */
export function formatOvertimeWindow(start: Date, end: Date): string {
  const day = (d: Date) => new Intl.DateTimeFormat("en-IN", {
    timeZone: IST, weekday: "short", day: "numeric", month: "short",
  }).format(d);
  const time = (d: Date) => new Intl.DateTimeFormat("en-IN", {
    timeZone: IST, hour: "numeric", minute: "2-digit", hour12: true,
  }).format(d);
  const sameDay = day(start) === day(end);
  return `${day(start)}, ${time(start)} to ${sameDay ? "" : `${day(end)}, `}${time(end)}`;
}

/** A manager asks an employee to work overtime. */
export const overtimeAskedOfEmployee = (manager: string | null | undefined, window: string, id?: string): PushMessage => ({
  type: "overtimeRequested",
  area: "overtime",
  id,
  title: "Overtime requested",
  body: `${who(manager) === "An employee" ? "Your manager" : who(manager)} asked you to work overtime on ${window}. Accept or decline before it starts.`,
});

/** An employee asks to work overtime. */
export const overtimeAskedByEmployee = (name: string | null | undefined, window: string, id?: string): PushMessage => ({
  type: "overtimeRequested",
  area: "overtime",
  id,
  title: "Overtime request to review",
  body: `${who(name)} asked to work overtime on ${window}.`,
});

/** The other side accepted or declined; sent to whoever asked. */
export const overtimeDecided = (accepted: boolean, by: string | null | undefined, window: string, id?: string): PushMessage => ({
  type: "overtimeDecided",
  area: "overtime",
  id,
  title: accepted ? "Overtime accepted" : "Overtime declined",
  body: `${by?.trim() || "They"} ${accepted ? "accepted" : "declined"} the overtime on ${window}.`,
});

/** A pending or accepted request was cancelled before it started; sent to the other side. */
export const overtimeCancelled = (by: string | null | undefined, window: string, id?: string): PushMessage => ({
  type: "overtimeCancelled",
  area: "overtime",
  id,
  title: "Overtime cancelled",
  body: `${by?.trim() || "Someone"} cancelled the overtime on ${window}.`,
});

// ------------------------------------------------------------------ location

export type LocationAlertReason = "outside" | "locationOff" | "mockedLocation" | "trackingInterrupted";

export function locationAlert(
  name: string | null | undefined,
  reason: LocationAlertReason,
  minutes?: number,
): PushMessage {
  const person = who(name);
  const duration = minutes && minutes > 0 ? ` for over ${minutes} minutes` : "";
  const text: Record<LocationAlertReason, [string, string]> = {
    outside: ["Employee outside the branch", `${person} has been outside the branch location${duration}.`],
    locationOff: ["Employee location switched off", `${person} has had location switched off${duration}.`],
    mockedLocation: ["Fake location detected", `A fake location was detected for ${person}.`],
    trackingInterrupted: ["Location tracking interrupted", `Tracking stopped for ${person} (phone off or app closed).`],
  };
  const [title, body] = text[reason];
  return { type: "locationAlert", area: "attendance", title, body };
}

// --------------------------------------------------------------------- leave

export const leaveSubmitted = (name?: string | null, from?: string, to?: string): PushMessage => ({
  type: "leaveSubmitted",
  area: "leaves",
  title: "New leave request",
  body: from && to
    ? `${who(name)} requested leave from ${from} to ${to}.`
    : `${who(name)} requested leave.`,
});

export const leaveShortened = (
  name: string | null | undefined,
  newEndDate: string,
): PushMessage => ({
  type: "leaveShortened",
  area: "leaves",
  title: "Leave ended early",
  body: `${who(name)}'s leave now ends on ${newEndDate}.`,
});

export const leaveDecided = (approved: boolean): PushMessage => ({
  type: "leaveDecided",
  area: "leaves",
  title: approved ? "Leave request approved" : "Leave request rejected",
  body: approved ? "Your leave request was approved." : "Your leave request was not approved.",
});

// ------------------------------------------------------------------- returns

export const returnSubmitted = (name?: string | null): PushMessage => ({
  type: "returnSubmitted",
  area: "returns",
  title: "New return to review",
  body: `${who(name)} submitted a return for review.`,
});

export const returnDecided = (approved: boolean): PushMessage => ({
  type: "returnDecided",
  area: "returns",
  title: approved ? "Return approved" : "Return rejected",
  body: approved ? "Your return was approved." : "Your return was not approved.",
});

// ------------------------------------------------------------------ off-site

export const offSiteAssigned = (title: string, id: string): PushMessage => ({
  type: "offSiteAssigned",
  area: "offSiteWork",
  id,
  title: "New off-site assignment",
  body: title,
});

export const offSiteFinished = (
  name: string | null | undefined,
  title: string,
  id: string,
  completed: boolean,
): PushMessage => ({
  type: completed ? "offSiteCompleted" : "offSiteUnable",
  area: "offSiteWork",
  id,
  title: completed ? "Off-site work completed" : "Off-site work could not be completed",
  body: completed
    ? `${who(name)} completed "${title}".`
    : `${who(name)} could not complete "${title}".`,
});

// ------------------------------------------------------------------ shift swaps

export const shiftSwapRequested = (
  requesterName: string | null | undefined,
  workDate: string,
  requesterShiftHours: string,
  peerShiftHours: string,
  id: string,
): PushMessage => ({
  type: "shiftSwapRequested",
  area: "shiftSwaps",
  id,
  title: "Shift swap request",
  body: `${who(requesterName)} wants to swap shifts with you on ${workDate} (${requesterShiftHours} ↔ ${peerShiftHours}).`,
});

export const shiftSwapPeerDeclined = (
  peerName: string | null | undefined,
  workDate: string,
  id: string,
): PushMessage => ({
  type: "shiftSwapPeerDeclined",
  area: "shiftSwaps",
  id,
  title: "Shift swap declined",
  body: `${who(peerName)} declined your shift swap request for ${workDate}.`,
});

export const shiftSwapAwaitingManager = (
  requesterName: string | null | undefined,
  peerName: string | null | undefined,
  workDate: string,
  id: string,
): PushMessage => ({
  type: "shiftSwapAwaitingManager",
  area: "shiftSwaps",
  id,
  title: "Shift swap awaiting approval",
  body: `${who(requesterName)} and ${who(peerName)} agreed to swap shifts on ${workDate}.`,
});

export const shiftSwapApproved = (
  workDate: string,
  id: string,
): PushMessage => ({
  type: "shiftSwapApproved",
  area: "shiftSwaps",
  id,
  title: "Shift swap approved",
  body: `Your shift swap for ${workDate} is approved.`,
});

export const shiftSwapRejectedByManager = (
  workDate: string,
  id: string,
): PushMessage => ({
  type: "shiftSwapRejectedByManager",
  area: "shiftSwaps",
  id,
  title: "Shift swap not approved",
  body: `Your shift swap request for ${workDate} was not approved.`,
});

export const shiftSwapCancelled = (
  requesterName: string | null | undefined,
  workDate: string,
  id: string,
): PushMessage => ({
  type: "shiftSwapCancelled",
  area: "shiftSwaps",
  id,
  title: "Shift swap cancelled",
  body: `${who(requesterName)} cancelled the shift swap request for ${workDate}.`,
});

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
  | "offSiteWork";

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

export const checkoutOverdueForEmployee = (): PushMessage => ({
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

export const overtimePending = (name?: string | null, hours?: number): PushMessage => ({
  type: "overtimePending",
  area: "attendance",
  title: "Overtime waiting for approval",
  body: hours && hours > 0
    ? `${who(name)} has ${formatHours(hours)} of overtime to review.`
    : `${who(name)} has overtime to review.`,
});

export const overtimeDecided = (approved: boolean, approvedHours?: number): PushMessage => ({
  type: "overtimeDecided",
  area: "selfAttendance",
  title: approved ? "Overtime approved" : "Overtime rejected",
  body: approved && approvedHours && approvedHours > 0
    ? `${formatHours(approvedHours)} of overtime was approved.`
    : approved ? "Your overtime was approved." : "Your overtime was not approved.",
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

function formatHours(hours: number): string {
  return `${(Math.round(hours * 100) / 100).toString()} h`;
}

import {
  FieldValue,
  Timestamp,
  getFirestore,
  type DocumentData,
} from "firebase-admin/firestore";
import { ENTRIES, SESSION_STATE } from "../../attendance/attendanceStore";
import { loadEntryAlerts, planAlertClosures } from "../../attendance/locationAlertStore";
import {
  GAP_REASON,
  HEARTBEAT_STATUSES,
  LOCATION_ALERTS,
  LOCATION_REASONS,
  alertId,
  assessGap,
  clampEnd,
  durationSeconds,
  gapAlertId,
  locationTracking,
  unauthorizedTotals,
  validateAlertReport,
} from "../../attendance/locationTracking";
import { denied, invalid, notFound, precondition } from "../../errors";
import { optString, reqEnum, reqNumber } from "../../util/input";
import { requireBranchManagerContext, requireRole } from "../authz";
import type { OperationRegistry } from "../operation";
import { reqId } from "../vars";
import { instant, reqInstant, reviewerName } from "./attendanceReview";
import * as msg from "../../notifications/messages";
import { pushTo } from "../../notifications/notify";
import { managersOf } from "../../notifications/recipients";

const DECISIONS = ["authorize", "unauthorize"] as const;
const NOT_FOUND = "Location alert not found.";

/**
 * Out-of-geofence alerts. The employee's phone does the tracking and reports
 * only when an outside period reaches the organization's alert time
 * (ReportLocationAlert) and when the employee is back (ReportLocationReturn).
 * Closed periods that a manager has not authorized add up as the session's
 * unauthorized time outside, stored on the attendance entry.
 */
export const locationAlertOps: OperationRegistry = {
  /** The phone reports an outside period that reached the alert time. */
  ReportLocationAlert: async ({ db, actor, notifier }, vars) => {
    requireRole(actor, ["employee", "branchManager"]);
    const outsideSince = reqInstant(vars, "outsideSince");
    const reason = reqEnum(vars, "reason", LOCATION_REASONS);
    const hasFix = vars.latitude != null || vars.longitude != null;
    const latitude = hasFix ? reqNumber(vars, "latitude", -90, 90) : null;
    const longitude = hasFix ? reqNumber(vars, "longitude", -180, 180) : null;
    const accuracy = vars.accuracyMeters == null ? null : reqNumber(vars, "accuracyMeters", 0, 100_000);
    const firestore = getFirestore();
    const stateRef = firestore.collection(SESSION_STATE).doc(actor.uid);
    let result = { id: "", status: "open" };
    let created: { organizationId: string; branchId: string; name: string | null; minutes: number } | null = null;
    await firestore.runTransaction(async (tx) => {
      created = null;
      const state = await tx.get(stateRef);
      const entryId = state.get("activeEntryId");
      if (!state.exists || typeof entryId !== "string") {
        throw precondition("You have no open attendance session.");
      }
      const entryRef = firestore.collection(ENTRIES).doc(entryId);
      const entry = await tx.get(entryRef);
      const data = entry.data();
      if (!entry.exists || !data || data.employeeId !== actor.uid ||
          data.organizationId !== actor.organizationId) {
        throw notFound("Attendance record not found.");
      }
      const settings = await tx.get(firestore.collection("organization_settings").doc(data.organizationId));
      const alerts = await loadEntryAlerts(firestore, tx, entryId);
      const now = new Date();
      validateAlertReport({
        outsideSince,
        checkInAt: instant(data.checkInAt),
        now,
        settings: locationTracking(settings.data()),
      });
      const id = alertId(actor.uid, entryId, outsideSince);
      result = { id, status: "open" };
      if (alerts.some((doc) => doc.id === id)) return; // a retry of this report
      // A new outside period means the employee was back inside since any
      // earlier one the phone never reported closing: close it (estimated).
      const plan = planAlertClosures(
        alerts.filter((doc) => doc.data().status === "open"),
        outsideSince,
        locationTracking(settings.data()).countGapsAsUnauthorized,
      );
      for (const update of plan.updates) tx.update(update.ref, update.data);
      const totals = unauthorizedTotals([
        ...alerts.filter((doc) => doc.data().status !== "open").map((doc) => summary(doc.data())),
        ...plan.updates.map((update) => ({
          status: "closed",
          authorization: "pending",
          durationSeconds: update.data.durationSeconds as number,
          counted: update.data.counted as boolean,
        })),
      ]);
      tx.set(firestore.collection(LOCATION_ALERTS).doc(id), {
        id,
        kind: "outside",
        organizationId: data.organizationId,
        branchId: data.branchId,
        employeeId: actor.uid,
        employeeName: data.employeeName ?? null,
        employeeRole: actor.role,
        entryId,
        workDateString: data.workDateString,
        reason,
        outsideSince: Timestamp.fromDate(outsideSince),
        alertedAt: FieldValue.serverTimestamp(),
        lastLatitude: latitude,
        lastLongitude: longitude,
        lastAccuracyMeters: accuracy,
        status: "open",
        endedAt: null,
        endEstimated: false,
        durationSeconds: null,
        counted: null,
        authorization: "pending",
      });
      tx.update(entryRef, totals);
      created = {
        organizationId: String(data.organizationId),
        branchId: String(data.branchId),
        name: (data.employeeName as string | null | undefined) ?? null,
        minutes: locationTracking(settings.data()).alertMinutes,
      };
    });
    const sent = created as { organizationId: string; branchId: string; name: string | null; minutes: number } | null;
    if (sent) {
      // A Branch Manager's own alert is reviewed by Org Admins only.
      await pushTo({ db, notifier },
        () => managersOf(db, sent.organizationId, sent.branchId, {
          adminsOnly: actor.role === "branchManager",
          excludeUid: actor.uid,
        }),
        msg.locationAlert(sent.name, reason, sent.minutes));
    }
    return { alert: result };
  },

  /** The phone reports the employee is back inside: closes the outside period. */
  ReportLocationReturn: async ({ actor }, vars) => {
    requireRole(actor, ["employee", "branchManager"]);
    const id = reqId(vars, "alertId");
    const returnedAt = reqInstant(vars, "returnedAt");
    // The phone could not see the end (it was off or the app was closed): the
    // end is the last time it was known to be outside, so mark it estimated.
    if (vars.estimated != null && typeof vars.estimated !== "boolean") {
      throw invalid("estimated must be true or false.");
    }
    const estimated = vars.estimated === true;
    const firestore = getFirestore();
    const alertRef = firestore.collection(LOCATION_ALERTS).doc(id);
    let result: DocumentData = {};
    await firestore.runTransaction(async (tx) => {
      const alert = await tx.get(alertRef);
      const data = alert.data();
      if (!alert.exists || !data || data.employeeId !== actor.uid) throw notFound(NOT_FOUND);
      if (data.status === "closed") {
        result = { id, status: "closed", durationSeconds: data.durationSeconds ?? 0 };
        return; // a retry
      }
      const entryRef = firestore.collection(ENTRIES).doc(data.entryId as string);
      const alerts = await loadEntryAlerts(firestore, tx, data.entryId as string);
      const since = instant(data.outsideSince) ?? returnedAt;
      const end = clampEnd(since, returnedAt, new Date());
      const seconds = durationSeconds(since, end);
      const totals = unauthorizedTotals(alerts.map((doc) =>
        doc.id === id
          ? { status: "closed", authorization: String(data.authorization ?? "pending"), durationSeconds: seconds, counted: true }
          : summary(doc.data()),
      ));
      tx.update(alertRef, {
        status: "closed",
        endedAt: Timestamp.fromDate(end),
        endEstimated: estimated,
        durationSeconds: seconds,
        counted: true,
      });
      tx.update(entryRef, totals);
      result = { id, status: "closed", durationSeconds: seconds };
    });
    return { alert: result };
  },

  /**
   * The phone says it is still tracking (about every 10 minutes while tracking,
   * paused or not). Besides keeping the session "alive" for the 15-minute
   * sweep, it tells the server when this run of tracking began, so a break in
   * tracking (phone off, app closed or killed) is found when tracking resumes
   * and becomes a gap alert; no signal alone is not a gap. Sent with the
   * server's own clock as the time of the heartbeat.
   */
  ReportTrackingHeartbeat: async ({ db, actor, notifier }, vars) => {
    requireRole(actor, ["employee", "branchManager"]);
    const status = reqEnum(vars, "status", HEARTBEAT_STATUSES);
    const trackingSince = reqInstant(vars, "trackingSince");
    const previousRunEndedAt = vars.previousRunEndedAt == null
      ? null
      : reqInstant(vars, "previousRunEndedAt");
    const firestore = getFirestore();
    const stateRef = firestore.collection(SESSION_STATE).doc(actor.uid);
    let result: DocumentData = { tracking: "noSession", gap: false };
    let gapOf: { organizationId: string; branchId: string; name: string | null } | null = null;
    await firestore.runTransaction(async (tx) => {
      gapOf = null;
      const state = await tx.get(stateRef);
      const entryId = state.get("activeEntryId");
      if (!state.exists || typeof entryId !== "string") return;
      const entryRef = firestore.collection(ENTRIES).doc(entryId);
      const entry = await tx.get(entryRef);
      const data = entry.data();
      if (!entry.exists || !data || data.employeeId !== actor.uid ||
          data.organizationId !== actor.organizationId) {
        return;
      }
      const settings = await tx.get(firestore.collection("organization_settings").doc(data.organizationId));
      const alerts = await loadEntryAlerts(firestore, tx, entryId);
      const tracking = locationTracking(settings.data());
      if (!tracking.enabled) {
        result = { tracking: "off", gap: false };
        return;
      }
      const now = new Date();
      const checkInAt = instant(data.checkInAt) ?? now;
      const last = state.get("lastTrackedAt");
      const lastTrackedAt = last instanceof Timestamp ? last.toDate() : checkInAt;
      const wasExpected = state.get("trackingExpected") === true;
      const previousStatus = String(state.get("trackingStatus") ?? "unknown");
      // The first heartbeat of a session only starts the watch (a manager
      // recorded the check-in, or tracking began late): nothing to compare.
      // A pause for a break or off-site work is authorized time.
      const gap = !wasExpected || previousStatus === "paused"
        ? null
        : assessGap({
            lastTrackedAt, trackingSince, previousRunEndedAt, checkInAt, now,
            alertMinutes: tracking.alertMinutes,
          });
      const openGap = alerts.find((doc) => doc.data().kind === "gap" && doc.data().status === "open");
      const overrides = new Map<string, DocumentData>();
      let created = false;
      const closeGap = (ref: FirebaseFirestore.DocumentReference, id: string, from: Date, to: Date) => {
        const seconds = durationSeconds(from, to);
        const update = {
          outsideSince: Timestamp.fromDate(from),
          status: "closed",
          endedAt: Timestamp.fromDate(to),
          endEstimated: false,
          durationSeconds: seconds,
          counted: tracking.countGapsAsUnauthorized,
        };
        tx.update(ref, update);
        overrides.set(id, update);
      };
      if (openGap) {
        if (gap?.long) {
          closeGap(openGap.ref, openGap.id, gap.from, gap.to);
          created = true;
        } else {
          // The phone kept tracking (it only had no signal), or the break was short.
          const update = {
            status: "voided",
            endedAt: Timestamp.fromDate(now),
            endEstimated: false,
            durationSeconds: 0,
            counted: false,
          };
          tx.update(openGap.ref, update);
          overrides.set(openGap.id, update);
        }
      } else if (gap?.long) {
        const id = gapAlertId(actor.uid, entryId, gap.from);
        if (!alerts.some((doc) => doc.id === id)) {
          const seconds = durationSeconds(gap.from, gap.to);
          const doc = {
            id,
            kind: "gap",
            organizationId: data.organizationId,
            branchId: data.branchId,
            employeeId: actor.uid,
            employeeName: data.employeeName ?? null,
            employeeRole: actor.role,
            entryId,
            workDateString: data.workDateString,
            reason: GAP_REASON,
            outsideSince: Timestamp.fromDate(gap.from),
            alertedAt: FieldValue.serverTimestamp(),
            lastLatitude: null,
            lastLongitude: null,
            lastAccuracyMeters: null,
            status: "closed",
            endedAt: Timestamp.fromDate(gap.to),
            endEstimated: false,
            durationSeconds: seconds,
            counted: tracking.countGapsAsUnauthorized,
            authorization: "pending",
          };
          tx.create(firestore.collection(LOCATION_ALERTS).doc(id), doc);
          overrides.set(id, doc);
          created = true;
        }
      }
      if (overrides.size > 0) {
        const merged = alerts.map((doc) => summary({ ...doc.data(), ...(overrides.get(doc.id) ?? {}) }));
        for (const [id, doc] of overrides) {
          if (!alerts.some((existing) => existing.id === id)) merged.push(summary(doc));
        }
        tx.update(entryRef, unauthorizedTotals(merged));
      }
      tx.update(stateRef, {
        trackingExpected: true,
        lastTrackedAt: FieldValue.serverTimestamp(),
        trackingStatus: status,
        gapFlagged: false,
        gapAlertId: null,
      });
      result = { tracking: "on", gap: created };
      if (created) {
        gapOf = {
          organizationId: String(data.organizationId),
          branchId: String(data.branchId),
          name: (data.employeeName as string | null | undefined) ?? null,
        };
      }
    });
    const gapped = gapOf as { organizationId: string; branchId: string; name: string | null } | null;
    if (gapped) {
      await pushTo({ db, notifier },
        () => managersOf(db, gapped.organizationId, gapped.branchId, {
          adminsOnly: actor.role === "branchManager",
          excludeUid: actor.uid,
        }),
        msg.locationAlert(gapped.name, "trackingInterrupted"));
    }
    return result;
  },

  /** A manager authorizes an outside period (or confirms it as unauthorized). */
  ReviewLocationAlert: async ({ db, actor }, vars) => {
    requireRole(actor, ["orgAdmin", "branchManager"]);
    const id = reqId(vars, "id");
    const decision = reqEnum(vars, "decision", DECISIONS);
    const note = optString(vars, "note", 1, 500)?.trim() || null;
    if (decision === "authorize" && !note) {
      throw invalid("Add a note saying why this absence was authorized.");
    }
    const firestore = getFirestore();
    const alertRef = firestore.collection(LOCATION_ALERTS).doc(id);
    const reviewer = await reviewerName(db, actor);
    let result: DocumentData = {};
    await firestore.runTransaction(async (tx) => {
      const alert = await tx.get(alertRef);
      const data = alert.data();
      if (!alert.exists || !data || data.organizationId !== actor.organizationId) throw notFound(NOT_FOUND);
      requireBranchManagerContext(actor, vars, data.branchId as string, NOT_FOUND);
      if (data.employeeId === actor.uid) throw denied("You cannot review your own location alert.");
      if (actor.role === "branchManager" && data.employeeRole !== "employee") throw notFound(NOT_FOUND);
      const authorization = decision === "authorize" ? "authorized" : "unauthorized";
      const entryRef = firestore.collection(ENTRIES).doc(data.entryId as string);
      const entry = await tx.get(entryRef);
      const alerts = await loadEntryAlerts(firestore, tx, data.entryId as string);
      const totals = unauthorizedTotals(alerts.map((doc) =>
        doc.id === id ? summary({ ...doc.data(), authorization }) : summary(doc.data()),
      ));
      tx.update(alertRef, {
        authorization,
        reviewedById: actor.uid,
        reviewedBy: reviewer,
        reviewedAt: FieldValue.serverTimestamp(),
        reviewNote: note,
      });
      if (entry.exists) tx.update(entryRef, totals);
      result = { id, authorization, ...totals };
    });
    return { alert: result };
  },
};

function summary(data: DocumentData) {
  return {
    status: String(data.status),
    authorization: String(data.authorization ?? "pending"),
    durationSeconds: data.durationSeconds as number | null | undefined,
    counted: data.counted as boolean | null | undefined,
  };
}

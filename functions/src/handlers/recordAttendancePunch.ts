import { FieldValue, Timestamp, getFirestore } from "firebase-admin/firestore";
import { getStorage } from "firebase-admin/storage";
import { onCall } from "firebase-functions/v2/https";
import { resolveActor } from "../auth/actor";
import {
  ENTRIES,
  SESSION_STATE,
  loadScheduleSpans,
  recomputeDayOvertime,
  sessionStateData,
  shiftFields,
} from "../attendance/attendanceStore";
import { loadEntryAlerts, planAlertClosures } from "../attendance/locationAlertStore";
import { locationTracking } from "../attendance/locationTracking";
import { assertNoActiveOffSiteShift } from "../attendance/offSiteHours";
import { scheduleForCheckIn, windowCovering } from "../attendance/overtimeCoverage";
import { loadWindowsForWorkDate, type OvertimeWindow } from "../attendance/overtimeWindows";
import { attendanceTiming, sessionDeadlines } from "../attendance/sessionPolicy";
import { resolveShift, type ResolvedShift } from "../attendance/shiftWindow";
import {
  PUNCH_KINDS,
  assertInsideGeofence,
  assertPunchAllowed,
  assertWithinSessionLimit,
  type BreakSpan,
  type DayState,
  type PunchKind,
} from "../attendance/punchRules";
import { attachmentsBucketName, callableOptions } from "../config";
import { denied, guarded, notFound, precondition } from "../errors";
import { getDb } from "../db";
import { getBranch } from "../sql/branches";
import { getMemberByAuthUid } from "../sql/members";
import { workDateStart, workDateString } from "../time/workDate";
import { asBag, optString, reqEnum, reqNumber, reqString } from "../util/input";

type StoredBreak = {
  startAt: Timestamp;
  endAt?: Timestamp;
  startSelfiePath?: string;
  endSelfiePath?: string;
};

const MAX_SELFIE_AGE_MS = 15 * 60 * 1000;
const MAX_SELFIE_SIZE_BYTES = 5 * 1024 * 1024;

const toDate = (t: Timestamp | undefined): Date | undefined => t?.toDate();

function readState(data: FirebaseFirestore.DocumentData | undefined): DayState {
  const breaks: BreakSpan[] = ((data?.breaks as StoredBreak[] | undefined) ?? []).map((b) => ({
    startAt: b.startAt.toDate(),
    endAt: toDate(b.endAt),
  }));
  return {
    checkInAt: toDate(data?.checkInAt),
    checkOutAt: toDate(data?.checkOutAt),
    breaks,
  };
}

/**
 * recordAttendancePunch (callable, asia-south1) - Employee and enabled Branch Manager self-service.
 * Request:  { kind: 'checkIn'|'checkOut'|'breakStart'|'breakEnd', branchId,
 *             latitude?, longitude?, accuracyMeters?, selfiePath? }
 * Response: { entryId, kind, recordedAt (ISO), workDate, distanceMeters: number | null }
 * Server time and the Asia/Kolkata workDate are stamped here. When required,
 * the geofence uses the branch radius or the organization default.
 */
export const recordAttendancePunch = onCall(callableOptions, (request) =>
  guarded(async () => {
    const actor = await resolveActor(request);
    if (actor.role !== "employee" && actor.role !== "branchManager") {
      throw denied();
    }

    const bag = asBag(request.data);
    const kind: PunchKind = reqEnum(bag, "kind", PUNCH_KINDS);
    const selfiePath = optString(bag, "selfiePath", 1, 512);
    const member = await getMemberByAuthUid(actor.uid);
    if (!member) throw denied();

    const now = new Date();
    const firestore = getFirestore();
    const entries = firestore.collection(ENTRIES);
    // One open-session document per employee, whatever the date, so a night
    // shift (or overtime) can be closed after midnight.
    const stateRef = firestore.collection(SESSION_STATE).doc(actor.uid);
    const initialState = await stateRef.get();
    const activeEntryId = typeof initialState.get("activeEntryId") === "string"
      ? initialState.get("activeEntryId") as string
      : null;
    let branchId: string;
    if (kind === "checkIn") {
      branchId = reqString(bag, "branchId", 1, 100);
    } else if (activeEntryId) {
      branchId = typeof initialState.get("branchId") === "string"
        ? initialState.get("branchId") as string
        : "";
    } else {
      throw precondition("Check in before recording this attendance action.");
    }
    if (!branchId || !actor.branchIds.includes(branchId)) {
      throw denied("You are not assigned to the active attendance branch.");
    }
    const branch = await getBranch(branchId);
    if (!branch || branch.status !== "active") throw notFound("Branch not found.");
    if (branch.organizationId !== actor.organizationId) throw denied();

    if (kind === "checkIn") {
      await assertNoActiveOffSiteShift(
        await getDb(),
        [actor.uid],
        "Finish your off-site assignment before checking in.",
      );
    }

    const settingsRef = firestore.collection("organization_settings").doc(branch.organizationId);
    const timing = attendanceTiming((await settingsRef.get()).data());
    // A check-in belongs to the shift it starts (a night shift keeps the day
    // it began); later punches keep the open session's shift date.
    let workDate: string;
    let shift: ResolvedShift | null = null;
    let checkInWindows: OvertimeWindow[] = [];
    if (kind === "checkIn") {
      const spans = await loadScheduleSpans(await getDb(), member.id, workDateString(now));
      // Accepted overtime lets an employee check in again after checking out,
      // and on a day off, and moves the end the session is reminded about.
      checkInWindows = await loadWindowsForWorkDate(
        await getDb(),
        branch.organizationId,
        actor.uid,
        workDateString(now),
      );
      try {
        shift = resolveShift(now, spans, timing.earlyCheckInMinutes);
      } catch (error) {
        if (!windowCovering(now, checkInWindows, timing.earlyCheckInMinutes)) throw error;
        shift = { shiftDate: workDateString(now), window: null };
      }
      workDate = shift.shiftDate;
    } else {
      workDate = typeof initialState.get("workDateString") === "string"
        ? initialState.get("workDateString") as string
        : workDateString(now);
    }

    if (selfiePath) {
      await validateSelfieObject(selfiePath, {
        organizationId: branch.organizationId,
        branchId,
        employeeUid: actor.uid,
      });
    }

    const ref = activeEntryId ? entries.doc(activeEntryId) : null;
    const newEntryRef = kind === "checkIn" ? entries.doc() : null;
    const stamp = Timestamp.fromDate(now);
    let distanceMeters: number | null = null;
    // Accepted overtime windows decide the overtime a check-out earns; they
    // are read here, like the schedule, because they live in SQL.
    const windows = kind === "checkOut"
      ? await loadWindowsForWorkDate(await getDb(), branch.organizationId, actor.uid, workDate)
      : [];

    await firestore.runTransaction(async (tx) => {
      distanceMeters = null;
      const state = await tx.get(stateRef);
      const guardedEntryId = typeof state.get("activeEntryId") === "string"
        ? state.get("activeEntryId") as string
        : null;
      if (kind === "checkIn") {
        if (guardedEntryId) {
          throw precondition("Finish your current branch session before checking in again.");
        }
      } else if (!guardedEntryId || guardedEntryId !== activeEntryId) {
        throw precondition("Your active attendance session changed. Refresh and try again.");
      }
      const targetRef = kind === "checkIn" ? newEntryRef! : ref!;
      const snap = kind === "checkIn" ? null : await tx.get(targetRef);
      const settings = await tx.get(settingsRef);
      if (
        actor.role === "branchManager" &&
        settings.get("requireBranchManagerAttendance") !== true
      ) {
        throw denied("Branch Manager attendance is disabled by your organization.");
      }
      const selfieRequired = settings.get("requireAttendanceSelfie") !== false;
      if (selfieRequired && !selfiePath) {
        throw precondition("Take a selfie before recording this attendance action.");
      }
      if (settings.get("requireGeolocation") !== false) {
        const fix = {
          latitude: reqNumber(bag, "latitude", -90, 90),
          longitude: reqNumber(bag, "longitude", -180, 180),
        };
        const accuracy = reqNumber(bag, "accuracyMeters", 0, 100_000);
        const configuredRadius = settings.get("geofenceRadiusMeters");
        const defaultRadius =
          typeof configuredRadius === "number" &&
          Number.isFinite(configuredRadius) &&
          configuredRadius > 0
            ? Math.round(configuredRadius)
            : 150;
        distanceMeters = assertInsideGeofence(
          fix,
          accuracy,
          branch,
          defaultRadius,
        );
      }
      const data = snap?.data();
      if (kind !== "checkIn" && data?.branchId !== branchId) {
        throw precondition("This attendance session belongs to a different branch.");
      }
      assertWithinSessionLimit(
        kind,
        data?.sessionExpiresAt instanceof Timestamp ? data.sessionExpiresAt.toDate() : null,
        now,
      );
      const punchState = readState(data);
      assertPunchAllowed(kind, punchState, settings.get("allowBreaks") !== false);
      if (selfiePath && hasUsedSelfiePath(data, selfiePath)) {
        throw precondition("Take a new selfie for each attendance action.");
      }

      if (kind === "checkIn") {
        const scheduled = scheduleForCheckIn(
          now,
          shift!.window,
          checkInWindows,
          timing.earlyCheckInMinutes,
          shift!.shiftDate,
        );
        const deadlines = sessionDeadlines(now, scheduled, timing);
        tx.create(newEntryRef!, {
          id: newEntryRef!.id,
          organizationId: branch.organizationId,
          branchId,
          employeeId: actor.uid,
          employeeName: member.fullName,
          workDate: Timestamp.fromDate(workDateStart(workDate)),
          workDateString: workDate,
          status: "present",
          reviewStatus: "none",
          checkInAt: stamp,
          ...(selfiePath ? { checkInSelfiePath: selfiePath } : {}),
          breaks: [],
          kioskEntry: false,
          source: "employee-app",
          ...shiftFields(scheduled, deadlines),
          createdAt: FieldValue.serverTimestamp(),
        });
        tx.set(stateRef, sessionStateData({
          employeeId: actor.uid,
          organizationId: branch.organizationId,
          branchId,
          entryId: newEntryRef!.id,
          workDate,
          checkInAt: now,
          deadlines,
          trackingExpected: locationTracking(settings.data()).enabled,
        }));
        return;
      }
      const stored = (data?.breaks as StoredBreak[] | undefined) ?? [];
      if (kind === "checkOut") {
        // A check-out after the overtime allowance is recorded as it happened
        // but flagged for the manager to verify.
        const overdueAt = data?.checkoutOverdueAt instanceof Timestamp
          ? data.checkoutOverdueAt.toDate()
          : null;
        const late = overdueAt !== null && now.getTime() > overdueAt.getTime();
        // Location alerts still open (the phone never reported the return) end
        // now; their time joins the session's unauthorized total.
        const alertPlan = planAlertClosures(
          await loadEntryAlerts(firestore, tx, targetRef.id),
          now,
          locationTracking(settings.data()).countGapsAsUnauthorized,
        );
        await recomputeDayOvertime(firestore, tx, actor.uid, branch.organizationId, workDate, windows, {
          id: targetRef.id,
          checkOutAt: now,
          extra: {
            checkOutAt: stamp,
            open: false,
            ...(alertPlan.updates.length ? alertPlan.totals : {}),
            ...(selfiePath ? { checkOutSelfiePath: selfiePath } : {}),
            ...(late ? { checkoutStatus: "late", reviewStatus: "needsReview" } : {}),
          },
        });
        for (const update of alertPlan.updates) tx.update(update.ref, update.data);
        tx.delete(stateRef);
      } else if (kind === "breakStart") {
        tx.update(targetRef, {
          breaks: [
            ...stored,
            { startAt: stamp, ...(selfiePath ? { startSelfiePath: selfiePath } : {}) },
          ],
        });
      } else {
        const next = stored.map((b) =>
          b.endAt
            ? b
            : {
                ...b,
                endAt: stamp,
                ...(selfiePath ? { endSelfiePath: selfiePath } : {}),
              },
        );
        tx.update(targetRef, { breaks: next });
      }
    });

    return {
      entryId: newEntryRef?.id ?? activeEntryId,
      kind,
      recordedAt: now.toISOString(),
      workDate,
      distanceMeters:
        distanceMeters === null ? null : Math.round(distanceMeters),
    };
  }),
);

async function validateSelfieObject(
  path: string,
  expected: { organizationId: string; branchId: string; employeeUid: string },
): Promise<void> {
  const prefix = `organizations/${expected.organizationId}/attendance-selfies/${expected.branchId}/${expected.employeeUid}/`;
  const filename = path.startsWith(prefix) ? path.slice(prefix.length) : "";
  if (!/^[0-9a-f-]{36}\.(jpg|png)$/i.test(filename)) {
    throw denied("The attendance selfie does not belong to your account and branch.");
  }

  let metadata: {
    contentType?: string;
    size?: string | number;
    timeCreated?: string;
  };
  try {
    [metadata] = await getStorage()
      .bucket(attachmentsBucketName())
      .file(path)
      .getMetadata();
  } catch {
    throw precondition("The attendance selfie could not be verified. Take a new selfie.");
  }

  const size = Number(metadata.size);
  const createdAt = metadata.timeCreated ? Date.parse(metadata.timeCreated) : NaN;
  const age = Date.now() - createdAt;
  const expectedContentType = filename.endsWith(".png")
    ? "image/png"
    : "image/jpeg";
  const validContentType =
    (metadata.contentType ?? "").toLowerCase() === expectedContentType;
  if (
    !validContentType ||
    !Number.isFinite(size) ||
    size <= 0 ||
    size > MAX_SELFIE_SIZE_BYTES ||
    !Number.isFinite(createdAt) ||
    age < -60_000 ||
    age > MAX_SELFIE_AGE_MS
  ) {
    throw precondition("The attendance selfie is invalid or too old. Take a new selfie.");
  }
}

function hasUsedSelfiePath(
  data: FirebaseFirestore.DocumentData | undefined,
  path: string,
): boolean {
  if (!data) return false;
  if (data.checkInSelfiePath === path || data.checkOutSelfiePath === path) {
    return true;
  }
  const breaks = (data.breaks as StoredBreak[] | undefined) ?? [];
  return breaks.some(
    (entry) => entry.startSelfiePath === path || entry.endSelfiePath === path,
  );
}

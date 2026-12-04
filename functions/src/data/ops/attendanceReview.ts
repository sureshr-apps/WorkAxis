import { FieldValue, Timestamp, getFirestore, type DocumentData } from "firebase-admin/firestore";
import type { Actor } from "../../auth/roles";
import { loadEntryAlerts, planAlertClosures } from "../../attendance/locationAlertStore";
import { locationTracking } from "../../attendance/locationTracking";
import {
  CORRECTIONS,
  ENTRIES,
  SESSION_STATE,
  entryBreaks,
  recomputeDayOvertime,
  type OvertimeDecisionInput,
  type SessionOvertime,
} from "../../attendance/attendanceStore";
import { approvedOvertimeHours, validateRequestedCheckOut } from "../../attendance/corrections";
import { denied, invalid, notFound, precondition } from "../../errors";
import { optString, reqEnum, reqString } from "../../util/input";
import { requireBranchManagerContext, requireRole } from "../authz";
import type { OperationRegistry } from "../operation";
import { selectOne } from "../sql";
import { optEnum, optNum, reqId } from "../vars";
import * as msg from "../../notifications/messages";
import { pushTo } from "../../notifications/notify";
import { managersOf, recipientFor } from "../../notifications/recipients";

const DECISIONS = ["approve", "reject"] as const;
const NOT_FOUND = "Attendance record not found.";

/**
 * Attendance exceptions that need a person: an employee's request to correct
 * a missing or late check-out, and the manager's approval of overtime.
 * Attendance lives in Firestore; each decision updates the attendance entry
 * and its request in one Firestore transaction.
 */
export const attendanceReviewOps: OperationRegistry = {
  /** Employee (or Branch Manager for their own attendance) asks to correct a check-out. */
  RequestCheckoutCorrection: async ({ db, actor, notifier }, vars) => {
    requireRole(actor, ["employee", "branchManager"]);
    const entryId = reqId(vars, "entryId");
    const requested = reqInstant(vars, "checkOutAt");
    const reason = reqString(vars, "reason", 1, 500).trim();
    if (!reason) throw invalid("Explain why the check-out needs correcting.");
    const firestore = getFirestore();
    const entryRef = firestore.collection(ENTRIES).doc(entryId);
    const correctionRef = firestore.collection(CORRECTIONS).doc();
    let subject = { organizationId: "", branchId: "", name: null as string | null };
    await firestore.runTransaction(async (tx) => {
      const entry = await tx.get(entryRef);
      const data = entry.data();
      if (!entry.exists || !data || data.employeeId !== actor.uid ||
          data.organizationId !== actor.organizationId) {
        throw notFound(NOT_FOUND);
      }
      validateRequestedCheckOut({
        checkInAt: instant(data.checkInAt),
        checkOutAt: instant(data.checkOutAt),
        breaks: entryBreaks(data),
        checkoutStatus: typeof data.checkoutStatus === "string" ? data.checkoutStatus : "none",
        correctionStatus: typeof data.correctionStatus === "string" ? data.correctionStatus : null,
      }, requested, new Date());
      tx.create(correctionRef, {
        id: correctionRef.id,
        entryId,
        organizationId: data.organizationId,
        branchId: data.branchId,
        employeeId: actor.uid,
        employeeName: data.employeeName ?? null,
        workDateString: data.workDateString,
        checkInAt: data.checkInAt,
        // Lets the reviewer estimate overtime before approving.
        scheduledHours: typeof data.scheduledHours === "number" ? data.scheduledHours : null,
        recordedCheckOutAt: data.checkOutAt ?? null,
        requestedCheckOutAt: Timestamp.fromDate(requested),
        reason,
        status: "pending",
        createdAt: FieldValue.serverTimestamp(),
      });
      tx.update(entryRef, { correctionStatus: "pending", correctionId: correctionRef.id });
      subject = {
        organizationId: String(data.organizationId),
        branchId: String(data.branchId),
        name: (data.employeeName as string | null | undefined) ?? null,
      };
    });
    await pushTo({ db, notifier },
      () => managersOf(db, subject.organizationId, subject.branchId, { excludeUid: actor.uid }),
      msg.correctionRequested(subject.name));
    return { correction: { id: correctionRef.id, status: "pending" } };
  },

  /**
   * After the maximum session length no check-out is recorded. The employee
   * says when they left: this closes their open session (without inventing a
   * check-out) and sends that time as a correction, in one step, so they can
   * check in again.
   */
  CloseSessionWithCorrection: async ({ db, actor, notifier }, vars) => {
    requireRole(actor, ["employee", "branchManager"]);
    const requested = reqInstant(vars, "checkOutAt");
    const reason = reqString(vars, "reason", 1, 500).trim();
    if (!reason) throw invalid("Explain when and why you left without checking out.");
    const firestore = getFirestore();
    const stateRef = firestore.collection(SESSION_STATE).doc(actor.uid);
    const correctionRef = firestore.collection(CORRECTIONS).doc();
    let entryId = "";
    let subject = { organizationId: "", branchId: "", name: null as string | null };
    await firestore.runTransaction(async (tx) => {
      const state = await tx.get(stateRef);
      const activeEntryId = state.get("activeEntryId");
      if (!state.exists || typeof activeEntryId !== "string") {
        throw precondition("You have no open attendance session.");
      }
      const entryRef = firestore.collection(ENTRIES).doc(activeEntryId);
      const entry = await tx.get(entryRef);
      const data = entry.data();
      if (!entry.exists || !data || data.employeeId !== actor.uid ||
          data.organizationId !== actor.organizationId) {
        throw notFound(NOT_FOUND);
      }
      const now = new Date();
      const expiresAt = instant(data.sessionExpiresAt);
      if (!expiresAt || now.getTime() <= expiresAt.getTime()) {
        throw precondition("Your session is within its limit. Check out normally.");
      }
      validateRequestedCheckOut({
        checkInAt: instant(data.checkInAt),
        checkOutAt: null,
        breaks: entryBreaks(data),
        checkoutStatus: "missing",
        correctionStatus: typeof data.correctionStatus === "string" ? data.correctionStatus : null,
      }, requested, now);
      entryId = entryRef.id;
      const orgSettings = await tx.get(firestore.collection("organization_settings").doc(data.organizationId));
      const alertPlan = planAlertClosures(
        await loadEntryAlerts(firestore, tx, entryRef.id),
        requested,
        locationTracking(orgSettings.data()).countGapsAsUnauthorized,
      );
      tx.create(correctionRef, {
        id: correctionRef.id,
        entryId,
        organizationId: data.organizationId,
        branchId: data.branchId,
        employeeId: actor.uid,
        employeeName: data.employeeName ?? null,
        workDateString: data.workDateString,
        checkInAt: data.checkInAt,
        scheduledHours: typeof data.scheduledHours === "number" ? data.scheduledHours : null,
        recordedCheckOutAt: null,
        requestedCheckOutAt: Timestamp.fromDate(requested),
        reason,
        status: "pending",
        createdAt: FieldValue.serverTimestamp(),
      });
      tx.update(entryRef, {
        open: false,
        status: "incomplete",
        checkoutStatus: "missing",
        reviewStatus: "needsReview",
        sessionClosure: {
          closedAt: FieldValue.serverTimestamp(),
          closedBy: "employee",
          reason: "maxSessionExceeded",
        },
        correctionStatus: "pending",
        correctionId: correctionRef.id,
        ...(alertPlan.updates.length ? alertPlan.totals : {}),
      });
      for (const update of alertPlan.updates) tx.update(update.ref, update.data);
      tx.delete(stateRef);
      subject = {
        organizationId: String(data.organizationId),
        branchId: String(data.branchId),
        name: (data.employeeName as string | null | undefined) ?? null,
      };
    });
    await pushTo({ db, notifier },
      () => managersOf(db, subject.organizationId, subject.branchId, { excludeUid: actor.uid }),
      msg.correctionRequested(subject.name));
    return { correction: { id: correctionRef.id, entryId, status: "pending" } };
  },

  /** Org Admin, or Branch Manager of the active branch, approves or rejects a correction. */
  ReviewCheckoutCorrection: async ({ db, actor, notifier }, vars) => {
    requireRole(actor, ["orgAdmin", "branchManager"]);
    const id = reqId(vars, "id");
    const decision = reqEnum(vars, "decision", DECISIONS);
    const note = optString(vars, "note", 1, 500)?.trim() || null;
    // Approving a correction may decide its overtime too (one approval).
    const overtimeDecision = optEnum(vars, "overtimeDecision", DECISIONS);
    const overtimeHours = optNum(vars, "approvedOvertimeHours", 0, 24);
    if (overtimeHours !== undefined && overtimeDecision !== "approve") {
      throw invalid("approvedOvertimeHours needs overtimeDecision approve.");
    }
    const firestore = getFirestore();
    const correctionRef = firestore.collection(CORRECTIONS).doc(id);
    const reviewer = await reviewerName(db, actor);
    let result: DocumentData = {};
    let overtime: SessionOvertime | null = null;
    let subject = { employeeUid: "", organizationId: "", branchId: "", name: null as string | null };
    await firestore.runTransaction(async (tx) => {
      const correction = await tx.get(correctionRef);
      const data = correction.data();
      if (!correction.exists || !data) throw notFound("Correction request not found.");
      assertReviewScope(actor, vars, data);
      subject = {
        employeeUid: String(data.employeeId),
        organizationId: String(data.organizationId),
        branchId: String(data.branchId),
        name: (data.employeeName as string | null | undefined) ?? null,
      };
      if (data.status !== "pending") throw precondition("This correction has already been reviewed.");
      const entryRef = firestore.collection(ENTRIES).doc(data.entryId as string);
      const entry = await tx.get(entryRef);
      if (!entry.exists) throw notFound(NOT_FOUND);
      const review = {
        reviewedById: actor.uid,
        reviewedBy: reviewer,
        reviewedAt: FieldValue.serverTimestamp(),
        reviewNote: note,
      };
      if (decision === "approve") {
        const checkOutAt = (data.requestedCheckOutAt as Timestamp).toDate();
        // The corrected time is stored as a correction, beside the original
        // record: the administrative closure (if any) stays on the entry.
        const overtimeInput: OvertimeDecisionInput | undefined = overtimeDecision
          ? { decision: overtimeDecision, hours: overtimeHours }
          : undefined;
        overtime = await recomputeDayOvertime(
          firestore, tx, data.employeeId, data.organizationId, data.workDateString,
          {
            id: entryRef.id,
            checkOutAt,
            overtime: overtimeInput,
            reviewer: {
              overtimeReviewedById: actor.uid,
              overtimeReviewedBy: reviewer,
              overtimeReviewedAt: FieldValue.serverTimestamp(),
            },
            extra: {
              checkOutAt: data.requestedCheckOutAt,
              checkOutSource: "correction",
              recordedCheckOutAt: entry.get("checkOutAt") ?? null,
              open: false,
              status: "present",
              checkoutStatus: "corrected",
              correctionStatus: "approved",
              reviewStatus: "verified",
              ...review,
            },
          },
        );
      } else {
        tx.update(entryRef, { correctionStatus: "rejected" });
      }
      tx.update(correctionRef, { status: decision === "approve" ? "approved" : "rejected", ...review });
      result = { id, status: decision === "approve" ? "approved" : "rejected" };
    });
    const decided = overtime as SessionOvertime | null;
    await pushTo({ db, notifier }, () => recipientFor(db, subject.employeeUid),
      msg.correctionDecided(decision === "approve"));
    if (decision === "approve" && decided) {
      if (decided.overtimeStatus === "pending") {
        await pushTo({ db, notifier },
          () => managersOf(db, subject.organizationId, subject.branchId, { excludeUid: actor.uid }),
          msg.overtimePending(subject.name, decided.potentialOvertimeHours));
      } else if (decided.overtimeStatus === "approved" || decided.overtimeStatus === "rejected") {
        await pushTo({ db, notifier }, () => recipientFor(db, subject.employeeUid),
          msg.overtimeDecided(decided.overtimeStatus === "approved", decided.approvedOvertimeHours ?? undefined));
      }
    }
    return { correction: result, overtime };
  },

  /** Org Admin, or Branch Manager of the active branch, approves or rejects overtime. */
  ReviewOvertime: async ({ db, actor, notifier }, vars) => {
    requireRole(actor, ["orgAdmin", "branchManager"]);
    const entryId = reqId(vars, "entryId");
    const decision = reqEnum(vars, "decision", DECISIONS);
    const requestedHours = optNum(vars, "approvedHours", 0, 24);
    const firestore = getFirestore();
    const entryRef = firestore.collection(ENTRIES).doc(entryId);
    const reviewer = await reviewerName(db, actor);
    let result: DocumentData = {};
    let employeeUid = "";
    await firestore.runTransaction(async (tx) => {
      const entry = await tx.get(entryRef);
      const data = entry.data();
      if (!entry.exists || !data) throw notFound(NOT_FOUND);
      assertReviewScope(actor, vars, data);
      employeeUid = String(data.employeeId);
      if (!data.checkOutAt) throw precondition("Overtime can be reviewed after check-out.");
      const potential = Number(data.potentialOvertimeHours ?? 0);
      const review: DocumentData = {
        overtimeReviewedById: actor.uid,
        overtimeReviewedBy: reviewer,
        overtimeReviewedAt: FieldValue.serverTimestamp(),
      };
      // The overtime decision covers a late check-out's attendance review,
      // so the manager is not asked twice about the same session.
      if (data.reviewStatus === "needsReview" && data.checkoutStatus === "late") {
        Object.assign(review, {
          reviewStatus: "verified",
          reviewedById: actor.uid,
          reviewedBy: reviewer,
          reviewedAt: FieldValue.serverTimestamp(),
        });
      }
      if (decision === "approve") {
        const hours = approvedOvertimeHours(potential, requestedHours);
        tx.update(entryRef, { overtimeStatus: "approved", approvedOvertimeHours: hours, ...review });
        result = { entryId, overtimeStatus: "approved", approvedOvertimeHours: hours };
      } else {
        if (!(potential > 0)) throw precondition("This attendance has no overtime to review.");
        tx.update(entryRef, {
          overtimeStatus: "rejected",
          approvedOvertimeHours: FieldValue.delete(),
          ...review,
        });
        result = { entryId, overtimeStatus: "rejected", approvedOvertimeHours: 0 };
      }
    });
    await pushTo({ db, notifier }, () => recipientFor(db, employeeUid),
      msg.overtimeDecided(decision === "approve", Number(result.approvedOvertimeHours ?? 0) || undefined));
    return { overtime: result };
  },
};

/** Reviewers act within their organization (Branch Managers: active branch) and never on their own attendance. */
function assertReviewScope(actor: Actor, vars: Record<string, unknown>, data: DocumentData): void {
  if (data.organizationId !== actor.organizationId) throw notFound(NOT_FOUND);
  requireBranchManagerContext(actor, vars, data.branchId as string, NOT_FOUND);
  if (data.employeeId === actor.uid) throw denied("You cannot review your own attendance.");
}

export async function reviewerName(db: Parameters<OperationRegistry[string]>[0]["db"], actor: Actor): Promise<string | null> {
  const row = await selectOne<{ fullName: string }>(
    db,
    `SELECT full_name AS "fullName" FROM organization_member WHERE auth_uid = $1 LIMIT 1`,
    [actor.uid],
  );
  return row?.fullName ?? null;
}

export function reqInstant(vars: Record<string, unknown>, key: string): Date {
  const value = vars[key];
  const ms = typeof value === "string" ? Date.parse(value) : Number.NaN;
  if (Number.isNaN(ms)) throw invalid(`${key} must be an ISO-8601 timestamp.`);
  return new Date(ms);
}

export function instant(value: unknown): Date | null {
  return value instanceof Timestamp ? value.toDate() : null;
}

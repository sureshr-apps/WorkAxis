import { Timestamp, type DocumentData } from "firebase-admin/firestore";
import type { Actor } from "../auth/roles";
import { denied, conflict } from "../errors";
import type { PunchKind } from "./punchRules";

const entryFields = [
  "organizationId", "branchId", "employeeId", "employeeName", "workDateString",
  "status", "reviewStatus", "source", "open", "checkInAt", "checkOutAt",
  "checkInSelfiePath", "checkOutSelfiePath", "breaks", "scheduledStartAt",
  "scheduledEndAt", "scheduledHours", "checkoutReminderAt", "checkoutOverdueAt",
  "sessionExpiresAt", "checkoutStatus", "overtimeStatus", "potentialOvertimeHours",
  "approvedOvertimeHours", "unauthorizedOutsideSeconds", "outsideAlertCount",
  "shiftName", "note", "kioskEntry",
] as const;

export interface PunchReceipt {
  entryId: string;
  kind: PunchKind;
  recordedAt: string;
  workDate: string;
  distanceMeters: number | null;
  entry: DocumentData;
}

export function punchReceipt(
  entryId: string,
  kind: PunchKind,
  now: Date,
  workDate: string,
  distance: number | null,
  data: DocumentData,
): PunchReceipt {
  return {
    entryId, kind, recordedAt: now.toISOString(), workDate,
    distanceMeters: distance === null ? null : Math.round(distance),
    entry: attendanceEntryWireData(data),
  };
}

export function attendanceEntryWireData(data: DocumentData): DocumentData {
  const entry: DocumentData = {};
  for (const key of entryFields) {
    if (data[key] !== undefined) entry[key] = wireValue(data[key]);
  }
  return entry;
}

function wireValue(value: unknown): unknown {
  if (value instanceof Timestamp) return value.toDate().toISOString();
  if (Array.isArray(value)) return value.map(wireValue);
  if (value && typeof value === "object") {
    return Object.fromEntries(Object.entries(value).map(([key, child]) => [key, wireValue(child)]));
  }
  return value;
}

export function replayPunch(
  stored: DocumentData | undefined,
  actor: Actor,
  kind: PunchKind,
  requestedBranchId?: string,
): PunchReceipt | undefined {
  if (!stored) return undefined;
  const receipt = stored.receipt as PunchReceipt;
  if (receipt.entry.employeeId !== actor.uid || receipt.entry.organizationId !== actor.organizationId ||
      !actor.branchIds.includes(receipt.entry.branchId)) {
    throw denied("You are not assigned to the attendance branch.");
  }
  if (receipt.kind !== kind || (requestedBranchId && requestedBranchId !== receipt.entry.branchId)) {
    throw conflict("This attendance request was already used for a different action.");
  }
  return receipt;
}

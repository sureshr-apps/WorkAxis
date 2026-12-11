import { initializeApp } from "firebase-admin/app";
import { onCall, type CallableRequest } from "firebase-functions/v2/https";
import { onSchedule, type ScheduleOptions } from "firebase-functions/v2/scheduler";
import { callableOptions, MAX_INSTANCES, REGION, RUNTIME_SERVICE_ACCOUNT } from "./config";

initializeApp();

type LazyCallable = { run(request: CallableRequest<unknown>): unknown };
type LazyScheduled = { run(event: Parameters<Parameters<typeof onSchedule>[1]>[0]): unknown };

function lazyCall(load: () => Promise<LazyCallable>) {
  return onCall(callableOptions, async (request) => (await load()).run(request));
}

function lazySchedule(options: ScheduleOptions, load: () => Promise<LazyScheduled>) {
  return onSchedule(options, async (event) => {
    await (await load()).run(event);
  });
}

export const createKioskPairingToken = lazyCall(async () => (await import("./handlers/createKioskPairingToken")).createKioskPairingToken);
export const provisionUser = lazyCall(async () => (await import("./handlers/provisionUser")).provisionUser);
export const recordAttendancePunch = lazyCall(async () => (await import("./handlers/recordAttendancePunch")).recordAttendancePunch);
export const getAttendanceSelfiePolicy = lazyCall(async () => (await import("./handlers/getAttendanceSelfiePolicy")).getAttendanceSelfiePolicy);
export const resetUserPassword = lazyCall(async () => (await import("./handlers/resetUserPassword")).resetUserPassword);
export const resolveLoginIdentifier = lazyCall(async () => (await import("./handlers/resolveLoginIdentifier")).resolveLoginIdentifier);
export const setOrganizationStatus = lazyCall(async () => (await import("./handlers/setOrganizationStatus")).setOrganizationStatus);
export const deleteOrganization = lazyCall(async () => (await import("./handlers/deleteOrganization")).deleteOrganization);
export const setUserStatus = lazyCall(async () => (await import("./handlers/setUserStatus")).setUserStatus);
export const deletePlatformAdministrator = lazyCall(async () => (await import("./handlers/deletePlatformAdministrator")).deletePlatformAdministrator);
export const deleteOrganizationAdmin = lazyCall(async () => (await import("./handlers/deleteOrganizationAdmin")).deleteOrganizationAdmin);
export const deleteOrganizationMember = lazyCall(async () => (await import("./handlers/deleteOrganizationMember")).deleteOrganizationMember);
export const updateUserAccount = lazyCall(async () => (await import("./handlers/updateUserAccount")).updateUserAccount);
export const recordGroupAttendance = lazyCall(async () => (await import("./handlers/recordGroupAttendance")).recordGroupAttendance);
export const saveBranch = lazyCall(async () => (await import("./handlers/saveBranch")).saveBranch);
export const deleteBranch = lazyCall(async () => (await import("./handlers/deleteBranch")).deleteBranch);
export const dataOp = lazyCall(async () => (await import("./handlers/dataOp")).dataOp);

export const sweepAttendanceSessions = lazySchedule(
  {
    schedule: "every 5 minutes",
    timeZone: "Asia/Kolkata",
    region: REGION,
    maxInstances: MAX_INSTANCES,
    serviceAccount: RUNTIME_SERVICE_ACCOUNT,
  },
  async () => (await import("./handlers/sweepAttendanceSessions")).sweepAttendanceSessions,
);

export const reconcileIdentitySync = lazySchedule(
  {
    schedule: "every 1 minutes",
    region: REGION,
    maxInstances: MAX_INSTANCES,
    serviceAccount: RUNTIME_SERVICE_ACCOUNT,
  },
  async () => (await import("./accounts/identitySync")).reconcileIdentitySync,
);

export const deliverNotifications = lazySchedule(
  {
    schedule: "every 1 minutes",
    region: REGION,
    maxInstances: MAX_INSTANCES,
    serviceAccount: RUNTIME_SERVICE_ACCOUNT,
  },
  async () => (await import("./handlers/deliverNotifications")).deliverNotifications,
);

import { getFirestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions/v2";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { healOffSiteHours } from "../attendance/offSiteHours";
import { sweepAttendanceSessions as sweep } from "../attendance/sessionSweep";
import { getDb } from "../db";
import { MAX_INSTANCES, REGION, RUNTIME_SERVICE_ACCOUNT } from "../config";

/** Every 15 minutes: flags overdue check-outs and sessions past the limit, and completes missing off-site hours entries. */
export const sweepAttendanceSessions = onSchedule(
  {
    schedule: "every 15 minutes",
    timeZone: "Asia/Kolkata",
    region: REGION,
    maxInstances: MAX_INSTANCES,
    serviceAccount: RUNTIME_SERVICE_ACCOUNT,
  },
  async () => {
    const result = await sweep(getFirestore(), new Date());
    if (result.flaggedOverdue || result.flaggedLimit) {
      logger.info("Attendance sessions swept", result);
    }
    const healed = await healOffSiteHours(await getDb(), getFirestore());
    if (healed) logger.info("Off-site hours entries completed", { healed });
  },
);

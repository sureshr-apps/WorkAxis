import { getFirestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions/v2";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { healOffSiteHours } from "../attendance/offSiteHours";
import { loadWindowsForWorkDate } from "../attendance/overtimeWindows";
import { sendScheduledReminders } from "../attendance/scheduledReminders";
import { sweepAttendanceSessions as sweep } from "../attendance/sessionSweep";
import { getDb } from "../db";
import { MAX_INSTANCES, REGION, RUNTIME_SERVICE_ACCOUNT } from "../config";

/**
 * Every 5 minutes: reminds employees their shift or overtime has started, flags
 * overdue check-outs and sessions past the limit (moving those times out for
 * overtime), and completes missing off-site hours entries. Five minutes is how
 * late a "your shift has started" reminder can be.
 */
export const sweepAttendanceSessions = onSchedule(
  {
    schedule: "every 5 minutes",
    timeZone: "Asia/Kolkata",
    region: REGION,
    maxInstances: MAX_INSTANCES,
    serviceAccount: RUNTIME_SERVICE_ACCOUNT,
  },
  async () => {
    const db = await getDb();
    const firestore = getFirestore();
    const now = new Date();
    const result = await sweep(firestore, now, undefined, (organizationId, employeeUid, workDate) =>
      loadWindowsForWorkDate(db, organizationId, employeeUid, workDate));
    if (result.flaggedOverdue || result.flaggedLimit || result.openedGapAlerts || result.sentReminders) {
      logger.info("Attendance sessions swept", result);
    }
    try {
      const queued = await sendScheduledReminders(db, firestore, now);
      if (queued) logger.info("Shift and overtime start reminders queued", { queued });
    } catch (error) {
      logger.error("Shift and overtime start reminders failed", { error: String(error) });
    }
    const healed = await healOffSiteHours(db, firestore);
    if (healed) logger.info("Off-site hours entries completed", { healed });
  },
);

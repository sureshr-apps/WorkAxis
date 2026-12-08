import { getFirestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions/v2";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { healOffSiteHours } from "../attendance/offSiteHours";
import { loadWindowsForWorkDate } from "../attendance/overtimeWindows";
import { sendScheduledReminders } from "../attendance/scheduledReminders";
import { sweepAttendanceSessions as sweep, type SweepEvent } from "../attendance/sessionSweep";
import { getDb } from "../db";
import * as msg from "../notifications/messages";
import { defaultNotifier } from "../notifications/push";
import { managersOf, recipientFor } from "../notifications/recipients";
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
    const notifier = defaultNotifier();
    const now = new Date();
    const result = await sweep(getFirestore(), now, async (event: SweepEvent) => {
      const managers = () => managersOf(db, event.organizationId, event.branchId, { excludeUid: event.employeeUid });
      switch (event.kind) {
        case "reminder":
          return notifier.notify(await recipientFor(db, event.employeeUid), msg.checkoutReminder());
        case "overdue":
          await notifier.notify(await recipientFor(db, event.employeeUid), msg.checkoutOverdueForEmployee());
          return notifier.notify(await managers(), msg.checkoutOverdueForManagers(event.name));
        case "limit":
          await notifier.notify(await recipientFor(db, event.employeeUid), msg.sessionLimitForEmployee());
          return notifier.notify(await managers(), msg.sessionLimitForManagers(event.name));
        case "gap":
          return notifier.notify(
            await managersOf(db, event.organizationId, event.branchId, {
              adminsOnly: event.employeeRole === "branchManager",
              excludeUid: event.employeeUid,
            }),
            msg.locationAlert(event.name, "trackingInterrupted"),
          );
      }
    }, (organizationId, employeeUid, workDate) =>
      loadWindowsForWorkDate(db, organizationId, employeeUid, workDate));
    if (result.flaggedOverdue || result.flaggedLimit || result.openedGapAlerts || result.sentReminders) {
      logger.info("Attendance sessions swept", result);
    }
    try {
      const reminded = await sendScheduledReminders(db, getFirestore(), notifier, now);
      if (reminded) logger.info("Shift and overtime start reminders sent", { reminded });
    } catch (error) {
      logger.error("Shift and overtime start reminders failed", { error: String(error) });
    }
    const healed = await healOffSiteHours(db, getFirestore());
    if (healed) logger.info("Off-site hours entries completed", { healed });
  },
);

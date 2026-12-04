import { getFirestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions/v2";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { healOffSiteHours } from "../attendance/offSiteHours";
import { sweepAttendanceSessions as sweep, type SweepEvent } from "../attendance/sessionSweep";
import { getDb } from "../db";
import * as msg from "../notifications/messages";
import { defaultNotifier } from "../notifications/push";
import { managersOf, recipientFor } from "../notifications/recipients";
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
    const db = await getDb();
    const notifier = defaultNotifier();
    const result = await sweep(getFirestore(), new Date(), async (event: SweepEvent) => {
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
    });
    if (result.flaggedOverdue || result.flaggedLimit || result.openedGapAlerts || result.sentReminders) {
      logger.info("Attendance sessions swept", result);
    }
    const healed = await healOffSiteHours(db, getFirestore());
    if (healed) logger.info("Off-site hours entries completed", { healed });
  },
);

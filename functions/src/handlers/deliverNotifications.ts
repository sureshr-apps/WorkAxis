import { getFirestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions/v2";
import { onSchedule } from "firebase-functions/v2/scheduler";
import type { SweepEvent } from "../attendance/sessionSweep";
import { getDb } from "../db";
import * as msg from "../notifications/messages";
import { createNotifier } from "../notifications/push";
import { drainReminderOutbox } from "../notifications/reminderOutbox";
import { managersOf, recipientFor } from "../notifications/recipients";
import { MAX_INSTANCES, REGION, RUNTIME_SERVICE_ACCOUNT } from "../config";

export const deliverNotifications = onSchedule(
  { schedule: "every 1 minutes", region: REGION, maxInstances: MAX_INSTANCES, serviceAccount: RUNTIME_SERVICE_ACCOUNT },
  async () => {
    const firestore = getFirestore();
    const notifier = createNotifier(firestore, undefined, { propagateFailures: true });
    const deliverSweepEvent = async (event: SweepEvent) => {
      const db = await getDb();
      const managers = () => managersOf(db, event.organizationId, event.branchId, { excludeUid: event.employeeUid });
      switch (event.kind) {
        case "reminder":
          return notifier.notify(await recipientFor(db, event.employeeUid), msg.checkoutReminder());
        case "overdue": {
          if (event.audience === "employee") {
            return notifier.notify(await recipientFor(db, event.employeeUid), msg.checkoutOverdueForEmployee());
          }
          if (event.audience === "managers") {
            return notifier.notify(await managers(), msg.checkoutOverdueForManagers(event.name));
          }
          await Promise.all([
            recipientFor(db, event.employeeUid).then((r) =>
              notifier.notify(r, msg.checkoutOverdueForEmployee()),
            ),
            managers().then((r) =>
              notifier.notify(r, msg.checkoutOverdueForManagers(event.name)),
            ),
          ]);
          return;
        }
        case "limit": {
          if (event.audience === "employee") {
            return notifier.notify(await recipientFor(db, event.employeeUid), msg.sessionLimitForEmployee());
          }
          if (event.audience === "managers") {
            return notifier.notify(await managers(), msg.sessionLimitForManagers(event.name));
          }
          await Promise.all([
            recipientFor(db, event.employeeUid).then((r) =>
              notifier.notify(r, msg.sessionLimitForEmployee()),
            ),
            managers().then((r) =>
              notifier.notify(r, msg.sessionLimitForManagers(event.name)),
            ),
          ]);
          return;
        }
        case "gap":
          return notifier.notify(
            await managersOf(db, event.organizationId, event.branchId, {
              adminsOnly: event.employeeRole === "branchManager",
              excludeUid: event.employeeUid,
            }),
            msg.locationAlert(event.name, "trackingInterrupted"),
          );
      }
    };
    const delivered = await drainReminderOutbox(firestore, new Date(), (intent) =>
      intent.kind === "message" ? notifier.notify(intent.recipients, intent.message) : deliverSweepEvent(intent.event),
    );
    if (delivered) logger.info("Outbox notifications delivered", { delivered });
  },
);

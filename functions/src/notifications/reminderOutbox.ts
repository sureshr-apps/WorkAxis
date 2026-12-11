import { randomUUID } from "node:crypto";
import { FieldValue, Timestamp, type Firestore, type Transaction } from "firebase-admin/firestore";
import { logger } from "firebase-functions/v2";
import type { SweepEvent } from "../attendance/sessionSweep";
import type { PushMessage } from "./messages";
import type { Notifier } from "./push";
import type { Recipient } from "./recipients";

export const SCHEDULED_REMINDERS = "scheduled_reminders";
const LEASE_MS = 60_000;
const RETENTION_MS = 24 * 60 * 60_000;

export type ReminderIntent =
  | { kind: "message"; recipients: readonly Recipient[]; message: PushMessage; organizationId?: string }
  | { kind: "sweep"; event: SweepEvent };

function pending(intent: ReminderIntent, now: Date) {
  const stored = intent.kind === "message"
    ? {
        ...intent,
        message: Object.fromEntries(Object.entries(intent.message).filter(([, value]) => value !== undefined)),
      }
    : intent;
  const organizationId = intent.kind === "sweep" ? intent.event.organizationId : intent.organizationId;
  return {
    intent: stored,
    attempts: 0,
    dueAt: Timestamp.fromDate(now),
    expireAt: Timestamp.fromMillis(now.getTime() + RETENTION_MS),
    ...(organizationId ? { organizationId } : {}),
  };
}

export async function queueReminder(
  firestore: Firestore,
  id: string,
  intent: ReminderIntent,
  now: Date,
): Promise<boolean> {
  try {
    await firestore.collection(SCHEDULED_REMINDERS).doc(id).create(pending(intent, now));
    return true;
  } catch (error) {
    if ((error as { code?: number }).code === 6) return false;
    throw error;
  }
}

/** Persists an interactive notification without waiting on the push provider. */
export function queuedNotifier(
  firestore: Firestore,
  organizationId: string | null | undefined,
  now: () => Date = () => new Date(),
): Notifier {
  return {
    async notify(recipients, message) {
      if (recipients.length === 0) return;
      await queueReminder(firestore, randomUUID(), {
        kind: "message",
        recipients,
        message,
        ...(organizationId ? { organizationId } : {}),
      }, now());
    },
  };
}

/** A checkout flag and its notification intent commit together. */
export function queueSweepReminder(
  firestore: Firestore,
  tx: Transaction,
  id: string,
  event: SweepEvent,
  now: Date,
): void {
  tx.create(firestore.collection(SCHEDULED_REMINDERS).doc(id), pending({ kind: "sweep", event }, now));
}

/** Delivers pending jobs with bounded concurrency and a lease across workers. */
export async function drainReminderOutbox(
  firestore: Firestore,
  now: Date,
  deliver: (intent: ReminderIntent) => Promise<void>,
): Promise<number> {
  const stamp = Timestamp.fromDate(now);
  const jobs = await firestore.collection(SCHEDULED_REMINDERS)
    .where("dueAt", "<=", stamp)
    .orderBy("dueAt")
    .limit(100)
    .get();
  let delivered = 0;
  const concurrency = 10;
  for (let i = 0; i < jobs.docs.length; i += concurrency) {
    await Promise.all(jobs.docs.slice(i, i + concurrency).map(async (job) => {
      try {
        const claim = await firestore.runTransaction(async (tx) => {
          const fresh = await tx.get(job.ref);
          const due = fresh.get("dueAt");
          const expiry = fresh.get("expireAt");
          const intent = fresh.get("intent") as ReminderIntent | undefined;
          if (!(due instanceof Timestamp) || due.toMillis() > now.getTime() || !intent) return null;
          if (expiry instanceof Timestamp && expiry.toMillis() <= now.getTime()) {
            tx.update(job.ref, { dueAt: FieldValue.delete(), intent: FieldValue.delete() });
            return null;
          }
          const attempts = Number(fresh.get("attempts") ?? 0) + 1;
          tx.update(job.ref, { attempts, dueAt: Timestamp.fromMillis(now.getTime() + LEASE_MS) });
          return { intent, attempts };
        });
        if (!claim) return;
        let failure: unknown;
        try {
          await deliver(claim.intent);
        } catch (error) {
          failure = error;
          logger.warn("Reminder delivery will be retried", { jobId: job.id, attempt: claim.attempts });
        }
        await firestore.runTransaction(async (tx) => {
          const fresh = await tx.get(job.ref);
          if (fresh.get("attempts") !== claim.attempts) return;
          if (failure !== undefined) {
            const delay = Math.min(30 * 60_000, LEASE_MS * 2 ** Math.min(claim.attempts - 1, 5));
            tx.update(job.ref, { dueAt: Timestamp.fromMillis(now.getTime() + delay) });
          } else {
            tx.update(job.ref, {
              sentAt: FieldValue.serverTimestamp(),
              dueAt: FieldValue.delete(),
              intent: FieldValue.delete(),
            });
          }
        });
        if (failure === undefined) delivered++;
      } catch (error) {
        logger.error("Reminder outbox processing failed", { jobId: job.id, error: String(error) });
      }
    }));
  }
  return delivered;
}

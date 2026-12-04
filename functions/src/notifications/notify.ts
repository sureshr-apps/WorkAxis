import { logger } from "firebase-functions/v2";
import type { SqlExecutor } from "../db/executor";
import type { PushMessage } from "./messages";
import type { Notifier } from "./push";
import type { Recipient } from "./recipients";

/** What an operation needs to send a push after its own work has committed. */
export interface NotifyContext {
  db: SqlExecutor;
  /** Absent in tests and when pushes are not wired: nothing is sent. */
  notifier?: Notifier;
}

/**
 * Sends [message] to the recipients [who] resolves, after the action that
 * caused it succeeded. Best-effort: a failure to find recipients or to send is
 * logged and never reaches the caller.
 */
export async function pushTo(
  ctx: NotifyContext,
  who: () => Promise<Recipient[]>,
  message: PushMessage,
): Promise<void> {
  if (!ctx.notifier) return;
  try {
    await ctx.notifier.notify(await who(), message);
  } catch (error) {
    logger.error("Push notification failed", { type: message.type, error });
  }
}

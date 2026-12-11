import { createHash } from "node:crypto";
import { getFirestore, type Firestore } from "firebase-admin/firestore";
import { getMessaging, type Messaging } from "firebase-admin/messaging";
import { logger } from "firebase-functions/v2";
import { routeFor, type PushMessage, type PushRole } from "./messages";
import { unique, type Recipient } from "./recipients";

/** Collection of registered phones: `device_tokens/{hash of the token}`. */
export const DEVICE_TOKENS = "device_tokens";
/** Android notification channel the app creates for these messages. */
export const ANDROID_CHANNEL_ID = "workaxis_alerts";

const MAX_TOKENS_PER_USER = 10;
const IN_QUERY_LIMIT = 30;
const MULTICAST_LIMIT = 500;

export function tokenId(token: string): string {
  return createHash("sha256").update(token).digest("hex").slice(0, 40);
}

/** What goes to one group of phones. */
export interface PushPayload {
  title: string;
  body: string;
  data: Record<string, string>;
}

interface PushDelivery {
  dead: string[];
  failed: number;
}

export interface PushSender {
  send(tokens: readonly string[], payload: PushPayload): Promise<PushDelivery>;
}

const DEAD_TOKEN_CODES = new Set([
  "messaging/registration-token-not-registered",
  "messaging/invalid-registration-token",
  "messaging/invalid-argument",
]);

/** Firebase Cloud Messaging through the admin SDK. */
export function createFcmSender(messaging: () => Pick<Messaging, "sendEachForMulticast"> = getMessaging): PushSender {
  return { async send(tokens, payload) {
    const dead: string[] = [];
    let failed = 0;
    for (let start = 0; start < tokens.length; start += MULTICAST_LIMIT) {
      const chunk = tokens.slice(start, start + MULTICAST_LIMIT);
      const result = await messaging().sendEachForMulticast({
        tokens: chunk,
        notification: { title: payload.title, body: payload.body },
        data: payload.data,
        android: {
          priority: "high",
          notification: { channelId: ANDROID_CHANNEL_ID },
        },
      });
      result.responses.forEach((response, index) => {
        const code = response.error?.code;
        if (response.success) return;
        if (code && DEAD_TOKEN_CODES.has(code)) {
          dead.push(chunk[index]);
        } else {
          failed++;
        }
      });
    }
    return { dead, failed };
  } };
}

export const fcmSender = createFcmSender();

export interface Notifier {
  /**
   * Sends [message] to [recipients] (each gets the route for their role).
   * Interactive callers treat delivery as best-effort. Outbox workers can
   * request failure propagation so a delivery can be retried.
   */
  notify(recipients: readonly Recipient[], message: PushMessage): Promise<void>;
}

interface StoredToken {
  id: string;
  token: string;
}

export function createNotifier(
  firestore: Firestore,
  sender: PushSender = fcmSender,
  options: { propagateFailures?: boolean } = {},
): Notifier {
  async function tokensOf(uids: readonly string[]): Promise<Map<string, StoredToken[]>> {
    const byUid = new Map<string, StoredToken[]>();
    for (let start = 0; start < uids.length; start += IN_QUERY_LIMIT) {
      const snapshot = await firestore
        .collection(DEVICE_TOKENS)
        .where("uid", "in", uids.slice(start, start + IN_QUERY_LIMIT))
        .get();
      for (const doc of snapshot.docs) {
        const uid = String(doc.get("uid"));
        const token = doc.get("token");
        if (typeof token !== "string") continue;
        byUid.set(uid, [...(byUid.get(uid) ?? []), { id: doc.id, token }]);
      }
    }
    return byUid;
  }

  return {
    async notify(recipients, message) {
      try {
        const people = unique(recipients);
        if (people.length === 0) return;
        const tokens = await tokensOf(people.map((p) => p.uid));
        // Recipients with the same route share one send.
        const groups = new Map<string, StoredToken[]>();
        for (const person of people) {
          const route = routeFor(message.area, person.role as PushRole, message.id);
          const owned = tokens.get(person.uid) ?? [];
          if (owned.length) groups.set(route, [...(groups.get(route) ?? []), ...owned]);
        }
        await Promise.all(
          [...groups.entries()].map(async ([route, group]) => {
            const { dead, failed } = await sender.send(
              group.map((t) => t.token),
              { title: message.title, body: message.body, data: { type: message.type, route } },
            );
            if (dead.length) {
              const deadSet = new Set(dead);
              await Promise.all(
                group.filter((t) => deadSet.has(t.token))
                  .map((t) => firestore.collection(DEVICE_TOKENS).doc(t.id).delete()),
              );
            }
            if (failed > 0) throw new Error(`Push delivery failed for ${failed} device(s)`);
          }),
        );
      } catch (error) {
        if (options.propagateFailures) throw error;
        // Never log the message content or a token.
        logger.error("Push notification failed", { type: message.type, error });
      }
    },
  };
}

let shared: Notifier | undefined;

/** The production notifier (admin SDK messaging, default Firestore). */
export function defaultNotifier(): Notifier {
  shared ??= createNotifier(getFirestore());
  return shared;
}

/**
 * Registers [token] for [uid]. The id comes from the token, so a phone that
 * changes user (sign-out, sign-in) simply moves to the new user. A user keeps
 * at most [MAX_TOKENS_PER_USER] phones; the least recently used are dropped.
 */
export async function registerToken(
  firestore: Firestore,
  input: { uid: string; organizationId: string; role: string; token: string; platform: string; appVersion?: string },
): Promise<void> {
  const ref = firestore.collection(DEVICE_TOKENS).doc(tokenId(input.token));
  const now = new Date();
  const existing = await ref.get();
  await ref.set({
    uid: input.uid,
    organizationId: input.organizationId,
    role: input.role,
    token: input.token,
    platform: input.platform,
    appVersion: input.appVersion ?? null,
    createdAt: existing.exists ? existing.get("createdAt") : now,
    updatedAt: now,
  });
  const mine = await firestore.collection(DEVICE_TOKENS).where("uid", "==", input.uid).get();
  const extra = mine.docs
    .sort((a, b) => dateOf(b.get("updatedAt")) - dateOf(a.get("updatedAt")))
    .slice(MAX_TOKENS_PER_USER);
  await Promise.all(extra.map((doc) => doc.ref.delete()));
}

/** Forgets [token] when it belongs to [uid]. Returns whether one was removed. */
export async function unregisterToken(firestore: Firestore, uid: string, token: string): Promise<boolean> {
  const ref = firestore.collection(DEVICE_TOKENS).doc(tokenId(token));
  const doc = await ref.get();
  if (!doc.exists || doc.get("uid") !== uid) return false;
  await ref.delete();
  return true;
}

function dateOf(value: unknown): number {
  if (value instanceof Date) return value.getTime();
  const toDate = (value as { toDate?: () => Date } | null)?.toDate;
  return typeof toDate === "function" ? toDate.call(value).getTime() : 0;
}

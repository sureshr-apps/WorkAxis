import { withIdentityLocks } from "./identityLocks";
import { getAuth } from "firebase-admin/auth";
import { FieldValue, Timestamp, getFirestore, type Firestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions/v2";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { MAX_INSTANCES, REGION, RUNTIME_SERVICE_ACCOUNT } from "../config";
import { normalizeIdentity } from "../auth/aliasKeys";
import { releaseAliases, reserveAliasesTx } from "../firestore/userStore";
import { getMemberByAuthUid } from "../sql/members";
import { refreshProjection } from "./target";
import { reconcileOrganizationProjections } from "./organizationProjection";
import { getDb } from "../db";

/** Durable intent is saved before cross-store writes. No credentials are stored. */
export async function queueIdentitySync(uid: string, aliasKeys: string[] = []) {
  const ref = getFirestore().collection("identity_sync_jobs").doc();
  await ref.create({
    uid,
    aliasKeys,
    createdAt: FieldValue.serverTimestamp(),
    // Avoid racing a callable that is still committing its SQL transaction.
    notBefore: Timestamp.fromMillis(Date.now() + 180_000),
    attempts: 0,
  });
  return ref;
}

/** SQL is authoritative; retries always project the latest committed record. */
export async function syncIdentity(uid: string, priorAliasKeys: string[] = []) {
  return withIdentityLocks([uid], () =>
    syncIdentityWithinLock(uid, priorAliasKeys),
  );
}

/** Caller already holds the identity lease. */
export async function syncIdentityWithinLock(
  uid: string,
  priorAliasKeys: string[] = [],
) {
  const member = await getMemberByAuthUid(uid);
  if (!member) {
    // A prior account deletion may have removed the SQL member before its old
    // retry job was purged. Release its queued aliases and let the scheduler
    // remove the now-unneeded job instead of retrying it forever.
    await releaseAliases(priorAliasKeys, uid);
    return;
  }
  const identity = normalizeIdentity({
    username: member.username,
    email: member.email.endsWith(".invalid") ? undefined : member.email,
    phone: member.phone,
  });
  await getAuth().updateUser(uid, {
    email: identity.loginEmail,
    displayName: member.fullName,
  });
  await reserveAliasesTx(
    { keys: identity.aliasKeys, loginEmail: identity.loginEmail },
    uid,
  );
  await releaseAliases(
    priorAliasKeys.filter((key) => !identity.aliasKeys.includes(key)),
    uid,
  );
  await refreshProjection(member, true);
}

export async function runIdentitySyncJobs(
  firestore: Firestore,
  now: Date,
  sync: typeof syncIdentity = syncIdentity,
): Promise<void> {
  const stamp = Timestamp.fromDate(now);
  const jobs = await firestore.collection("identity_sync_jobs")
    .where("notBefore", "<=", stamp).orderBy("notBefore").limit(50).get();
  const concurrency = 5;
  for (let i = 0; i < jobs.docs.length; i += concurrency) {
    await Promise.all(jobs.docs.slice(i, i + concurrency).map(async (job) => {
      try {
        const claimed = await firestore.runTransaction(async (tx) => {
          const data = (await tx.get(job.ref)).data();
          if (!data || !(data.notBefore instanceof Timestamp) ||
              data.notBefore.toMillis() > now.getTime()) return null;
          const attempts = Number(data.attempts ?? 0) + 1;
          tx.update(job.ref, {
            attempts,
            notBefore: Timestamp.fromMillis(now.getTime() + 180_000),
          });
          return { data, attempts };
        });
        if (!claimed) return;
        const { data, attempts } = claimed;
        let failed = false;
        try {
          const aliases = Array.isArray(data.aliasKeys)
            ? data.aliasKeys.filter((key): key is string => typeof key === "string")
            : [];
          await sync(data.uid as string, aliases);
        } catch (error) {
          failed = true;
          logger.error("Identity projection retry failed", {
            jobId: job.id,
            errorType: error instanceof Error ? error.name : "unknown",
          });
        }
        await firestore.runTransaction(async (tx) => {
          const current = await tx.get(job.ref);
          if (!current.exists || current.get("attempts") !== attempts) return;
          if (failed) {
            const minutes = Math.min(60, 2 ** Math.min(attempts - 1, 6));
            tx.update(job.ref, {
              notBefore: Timestamp.fromMillis(now.getTime() + minutes * 60_000),
            });
          } else {
            tx.delete(job.ref);
          }
        });
      } catch (error) {
        logger.error("Identity projection job could not be processed", {
          jobId: job.id, errorType: error instanceof Error ? error.name : "unknown",
        });
      }
    }));
  }
}

export const reconcileIdentitySync = onSchedule(
  {
    schedule: "every 1 minutes",
    region: REGION,
    maxInstances: MAX_INSTANCES,
    serviceAccount: RUNTIME_SERVICE_ACCOUNT,
  },
  async () => {
    await Promise.all([
      runIdentitySyncJobs(getFirestore(), new Date()),
      getDb().then((db) => reconcileOrganizationProjections(db)),
    ]);
  },
);

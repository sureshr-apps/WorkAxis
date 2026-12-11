import { logger } from "firebase-functions/v2";
import type { SqlExecutor } from "../db/executor";
import { getMemberByAuthUid } from "../sql/members";
import { withIdentityLocks } from "./identityLocks";
import { refreshProjection } from "./target";

type LicenseTerm = { startDate: string; expiryDate: string };
type Job = {
  organizationId: string;
  kind: string;
  cursor: string;
  leaseId: string;
  attempts: number;
};

/** Commit projection intent with the organization or license change in SQL. */
export async function queueOrganizationProjection(
  tx: SqlExecutor,
  organizationId: string,
  license?: LicenseTerm,
): Promise<void> {
  await tx.query(
    `INSERT INTO organization_projection_job (organization_id, kind, due_at)
      SELECT $1, 'change', now()
      UNION ALL
      SELECT $1, 'license_start', $2::date::timestamp AT TIME ZONE 'Asia/Kolkata'
       WHERE $2::date > (now() AT TIME ZONE 'Asia/Kolkata')::date
      UNION ALL
      SELECT $1, 'license_expiry', ($3::date + 1)::timestamp AT TIME ZONE 'Asia/Kolkata'
       WHERE $3::date >= (now() AT TIME ZONE 'Asia/Kolkata')::date
      ON CONFLICT (organization_id, kind) DO UPDATE
        SET due_at = EXCLUDED.due_at, after_member_id = '', attempts = 0, lease_id = NULL`,
    [organizationId, license?.startDate ?? null, license?.expiryDate ?? null],
  );
}

async function projectMember(uid: string, organizationId: string): Promise<void> {
  await withIdentityLocks([uid], async () => {
    const member = await getMemberByAuthUid(uid);
    if (member?.organizationId === organizationId) await refreshProjection(member);
  });
}

const PAGE_SIZE = 30;
const MEMBER_RETRY_PREFIX = "member:";

/** Lease and process bounded organization pages. The cursor survives restarts. */
export async function reconcileOrganizationProjections(
  db: SqlExecutor,
  organizationId?: string,
  project: (uid: string, orgId: string) => Promise<void> = projectMember,
): Promise<{ updated: number; failed: number }> {
  const jobs = await db.query<Job>(
    `WITH due AS (
       SELECT organization_id, kind FROM organization_projection_job
        WHERE due_at <= now()
          AND ($1::text IS NULL OR (organization_id = $1 AND kind = 'change'))
        ORDER BY due_at, organization_id, kind LIMIT $2 FOR UPDATE SKIP LOCKED
     )
     UPDATE organization_projection_job j
        SET lease_id = gen_random_uuid(), due_at = now() + interval '3 minutes',
            attempts = attempts + 1
       FROM due WHERE due.organization_id = j.organization_id AND due.kind = j.kind
     RETURNING j.organization_id AS "organizationId", j.kind, j.after_member_id AS cursor,
               j.lease_id AS "leaseId", j.attempts`,
    [organizationId ?? null, organizationId ? 1 : 5],
  );
  let updated = 0;
  let failed = 0;
  for (const job of jobs) {
    const key = [job.organizationId, job.kind, job.leaseId];
    if (job.kind.startsWith(MEMBER_RETRY_PREFIX)) {
      try {
        await project(job.kind.slice(MEMBER_RETRY_PREFIX.length), job.organizationId);
        await db.query(
          `DELETE FROM organization_projection_job WHERE organization_id = $1 AND kind = $2 AND lease_id = $3`,
          key,
        );
        updated++;
      } catch (error) {
        failed++;
        logger.warn("Organization member projection will be retried", {
          organizationId: job.organizationId, errorType: error instanceof Error ? error.name : "unknown",
        });
        await db.query(
          `UPDATE organization_projection_job
              SET due_at = now() + $4 * interval '1 minute', lease_id = NULL
            WHERE organization_id = $1 AND kind = $2 AND lease_id = $3`,
          [...key, Math.min(60, 2 ** Math.min(job.attempts - 1, 6))],
        );
      }
      continue;
    }
    const members = await db.query<{ id: string; uid: string }>(
      `SELECT id, auth_uid AS uid FROM organization_member
        WHERE organization_id = $1 AND id > $2 AND auth_uid IS NOT NULL
        ORDER BY id LIMIT $3`,
      [job.organizationId, job.cursor, PAGE_SIZE],
    );
    const failedUids: string[] = [];
    for (let index = 0; index < members.length; index += 5) {
      const chunk = members.slice(index, index + 5);
      const outcomes = await Promise.allSettled(
        chunk.map((member) => project(member.uid, job.organizationId)),
      );
      outcomes.forEach((outcome, index) => {
        if (outcome.status === "fulfilled") updated++;
        else failedUids.push(chunk[index].uid);
      });
    }
    if (failedUids.length) {
      failed += failedUids.length;
      logger.warn("Organization member projection will be retried", {
        organizationId: job.organizationId, job: job.kind, failed: failedUids.length,
      });
      await db.query(
        `INSERT INTO organization_projection_job (organization_id, kind, due_at)
          SELECT $1, $2 || uid, now() + interval '1 minute' FROM unnest($3::text[]) AS member(uid)
          ON CONFLICT (organization_id, kind) DO NOTHING`,
        [job.organizationId, MEMBER_RETRY_PREFIX, failedUids],
      );
    }
    if (members.length < PAGE_SIZE) {
      await db.query(
        `DELETE FROM organization_projection_job WHERE organization_id = $1 AND kind = $2 AND lease_id = $3`,
        key,
      );
    } else {
      await db.query(
        `UPDATE organization_projection_job
            SET after_member_id = $4, attempts = 0, due_at = now(), lease_id = NULL
          WHERE organization_id = $1 AND kind = $2 AND lease_id = $3`,
        [...key, members[PAGE_SIZE - 1].id],
      );
    }
  }
  return { updated, failed };
}

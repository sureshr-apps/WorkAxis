import { logger } from "firebase-functions/v2";
import { onCall } from "firebase-functions/v2/https";
import { queueOrganizationProjection, reconcileOrganizationProjections } from "../accounts/organizationProjection";
import { resolveActor } from "../auth/actor";
import { isPlatformRole } from "../auth/roles";
import { callableOptions } from "../config";
import { denied, guarded, notFound } from "../errors";
import { getDb } from "../db";
import { asBag, reqEnum, reqString } from "../util/input";

/**
 * setOrganizationStatus (callable, asia-south1) - platform roles only.
 * Request:  { organizationId, status: 'active' | 'suspended' }
 * Response: { organizationId, status, membersUpdated, membersFailed }
 * Organization suspension must also revoke member sign-in, so it is not done
 * through the SQL organization update.
 */
export const setOrganizationStatus = onCall(callableOptions, (request) =>
  guarded(async () => {
    const actor = await resolveActor(request);
    if (!isPlatformRole(actor.role)) throw denied();
    const bag = asBag(request.data);
    const organizationId = reqString(bag, "organizationId", 1, 100);
    const status = reqEnum(bag, "status", ["active", "suspended"] as const);

    const db = await getDb();
    await db.transaction(async (tx) => {
      const rows = await tx.query<{ id: string }>(
        "UPDATE organization SET status = $2 WHERE id = $1 RETURNING id",
        [organizationId, status],
      );
      if (rows.length === 0) throw notFound("Organization not found.");
      await queueOrganizationProjection(tx, organizationId);
    });
    try {
      const result = await reconcileOrganizationProjections(db, organizationId);
      return { organizationId, status, membersUpdated: result.updated, membersFailed: result.failed };
    } catch (error) {
      logger.error("Organization projection will resume from its queued job", { organizationId, error: String(error) });
      return { organizationId, status, membersUpdated: 0, membersFailed: 0 };
    }
  }),
);

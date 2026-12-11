import { getFirestore } from "firebase-admin/firestore";
import { requireManagedBranch, requireOrgAdminScope, requireRole } from "../authz";
import type { DataOperation } from "../operation";
import { optId, reqId } from "../vars";
import { optStringArray } from "../../util/input";

/** Only the display fields needed by the employee directory. */
export const getDirectoryProfiles: DataOperation = async ({ db, actor }, vars) => {
  requireRole(actor, ["orgAdmin", "branchManager"]);
  const orgId = reqId(vars, "orgId");
  const branchId = optId(vars, "branchId");
  const uids = [...new Set(optStringArray(vars, "uids", 100) ?? [])];
  if (branchId) await requireManagedBranch(db, actor, branchId);
  else requireOrgAdminScope(actor, orgId);
  if (orgId !== actor.organizationId || !uids.length) return { profiles: [] };
  const allowed = await db.query<{ uid: string }>(
    `SELECT m.auth_uid AS uid FROM organization_member m
      WHERE m.organization_id = $1 AND m.auth_uid = ANY($2::text[])
        AND ($3::text IS NULL OR EXISTS (
          SELECT 1 FROM user_branch_assignment a WHERE a.member_id = m.id AND a.branch_id = $3))
        AND ($4::boolean = false OR m.role = 'employee')`,
    [orgId, uids, branchId ?? null, actor.role === "branchManager"],
  );
  if (!allowed.length) return { profiles: [] };
  const firestore = getFirestore();
  const docs = await firestore.getAll(
    ...allowed.map(({ uid }) => firestore.collection("users").doc(uid)),
    { fieldMask: ["organizationId", "profilePhotoUrl", "designation"] },
  );
  return {
    profiles: docs.filter((doc) => doc.get("organizationId") === orgId).map((doc) => ({
      uid: doc.id,
      profilePhotoUrl: doc.get("profilePhotoUrl") ?? null,
      designation: doc.get("designation") ?? null,
    })),
  };
};

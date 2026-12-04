import { getFirestore } from "firebase-admin/firestore";
import { denied } from "../../errors";
import { registerToken, unregisterToken } from "../../notifications/push";
import { optString, reqEnum, reqString } from "../../util/input";
import { requireRole } from "../authz";
import type { OperationRegistry } from "../operation";

const PLATFORMS = ["android"] as const;

/**
 * Phones that receive push notifications. Only the three customer roles
 * register; platform roles are not notified. Tokens are stored server-side
 * only (clients cannot read or write `device_tokens`).
 */
export const deviceTokenOps: OperationRegistry = {
  RegisterDeviceToken: async ({ actor }, vars) => {
    requireRole(actor, ["employee", "branchManager", "orgAdmin"]);
    if (!actor.organizationId) throw denied();
    const token = reqString(vars, "token", 20, 4096);
    const platform = reqEnum(vars, "platform", PLATFORMS);
    const appVersion = optString(vars, "appVersion", 1, 40);
    await registerToken(getFirestore(), {
      uid: actor.uid,
      organizationId: actor.organizationId,
      role: actor.role,
      token,
      platform,
      appVersion,
    });
    return { registered: true };
  },

  UnregisterDeviceToken: async ({ actor }, vars) => {
    requireRole(actor, ["employee", "branchManager", "orgAdmin"]);
    const token = reqString(vars, "token", 20, 4096);
    return { removed: await unregisterToken(getFirestore(), actor.uid, token) };
  },
};

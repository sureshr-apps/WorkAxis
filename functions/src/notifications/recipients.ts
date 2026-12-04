import type { SqlExecutor } from "../db/executor";
import { select, selectOne } from "../data/sql";
import type { PushRole } from "./messages";

export interface Recipient {
  uid: string;
  role: PushRole;
}

const PUSH_ROLES: readonly string[] = ["employee", "branchManager", "orgAdmin"];

const isPushRole = (role: unknown): role is PushRole =>
  typeof role === "string" && PUSH_ROLES.includes(role);

/** Active Branch Managers assigned to [branchId]. */
export async function branchManagersOf(
  db: SqlExecutor,
  organizationId: string,
  branchId: string,
): Promise<Recipient[]> {
  const rows = await select<{ uid: string }>(
    db,
    `SELECT DISTINCT m.auth_uid AS uid
       FROM organization_member m
       JOIN user_branch_assignment a ON a.member_id = m.id
      WHERE m.organization_id = $1 AND a.branch_id = $2
        AND m.role = 'branchManager' AND m.status = 'active'
        AND m.auth_uid IS NOT NULL`,
    [organizationId, branchId],
  );
  return rows.map((row) => ({ uid: row.uid, role: "branchManager" as const }));
}

/** Active Organization Admins of the organization. */
export async function orgAdminsOf(db: SqlExecutor, organizationId: string): Promise<Recipient[]> {
  const rows = await select<{ uid: string }>(
    db,
    `SELECT m.auth_uid AS uid FROM organization_member m
      WHERE m.organization_id = $1 AND m.role = 'orgAdmin'
        AND m.status = 'active' AND m.auth_uid IS NOT NULL`,
    [organizationId],
  );
  return rows.map((row) => ({ uid: row.uid, role: "orgAdmin" as const }));
}

/**
 * Who reviews things in [branchId]: its Branch Managers and the organization's
 * admins. [adminsOnly] is for a Branch Manager's own items, which only admins
 * review. The person who caused the event ([excludeUid]) is left out.
 */
export async function managersOf(
  db: SqlExecutor,
  organizationId: string,
  branchId: string,
  options: { adminsOnly?: boolean; excludeUid?: string } = {},
): Promise<Recipient[]> {
  const [managers, admins] = await Promise.all([
    options.adminsOnly ? Promise.resolve([]) : branchManagersOf(db, organizationId, branchId),
    orgAdminsOf(db, organizationId),
  ]);
  return unique([...managers, ...admins]).filter((r) => r.uid !== options.excludeUid);
}

/** The member behind an auth uid: their push role, name and status. */
export async function memberByUid(
  db: SqlExecutor,
  uid: string,
): Promise<{ role: PushRole | null; fullName: string; status: string } | null> {
  const row = await selectOne<{ role: string; fullName: string; status: string }>(
    db,
    `SELECT role, full_name AS "fullName", status FROM organization_member
      WHERE auth_uid = $1 LIMIT 1`,
    [uid],
  );
  return row ? { role: isPushRole(row.role) ? row.role : null, fullName: row.fullName, status: row.status } : null;
}

/** One recipient for [uid], with the role looked up; empty when they cannot receive pushes. */
export async function recipientFor(db: SqlExecutor, uid: string): Promise<Recipient[]> {
  const member = await memberByUid(db, uid);
  return member?.role && member.status === "active" ? [{ uid, role: member.role }] : [];
}

export function unique(recipients: readonly Recipient[]): Recipient[] {
  const seen = new Set<string>();
  return recipients.filter((r) => (seen.has(r.uid) ? false : (seen.add(r.uid), true)));
}

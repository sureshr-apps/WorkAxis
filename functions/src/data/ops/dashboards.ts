import { requireManagedBranch, requireOrgAdminScope } from "../authz";
import type { OperationRegistry } from "../operation";
import { countRows, groupRows, Query } from "../sql";
import { optTimestamp, reqId } from "../vars";

export const dashboardsOps: OperationRegistry = {
  // Org dashboard counts: branches and members by status, returns by status.
  GetOrganizationDashboardCounts: async ({ db, actor }, vars) => {
    const orgId = reqId(vars, "orgId");
    requireOrgAdminScope(actor, orgId);
    const [branchesByStatus, membersByRole, scheduledEmployeeCount, returnsByStatus] = await Promise.all([
      groupRows(
        db,
        `SELECT status, count(*)::int AS "_count" FROM branch
          WHERE organization_id = $1 GROUP BY status ORDER BY status`,
        [orgId],
      ),
      groupRows(
        db,
        `SELECT role, status, count(*)::int AS "_count" FROM organization_member
          WHERE organization_id = $1 GROUP BY role, status ORDER BY role, status`,
        [orgId],
      ),
      countRows(
        db,
        `WITH business_day AS (
           SELECT (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kolkata')::date AS today
         )
         SELECT count(DISTINCT m.id)::int AS "_count"
           FROM organization_member m
           CROSS JOIN business_day d
           LEFT JOIN LATERAL (
             SELECT h.weekly_days_off
               FROM employee_schedule_history h
              WHERE h.member_id = m.id
                AND h.effective_from <= d.today
                AND (h.effective_to IS NULL OR h.effective_to > d.today)
              ORDER BY h.effective_from DESC
              LIMIT 1
           ) schedule ON true
          WHERE m.organization_id = $1
            AND m.role = 'employee'
            AND m.status = 'active'
            AND NOT (
              EXTRACT(DOW FROM d.today)::smallint = ANY(
                COALESCE(schedule.weekly_days_off, ARRAY[0]::smallint[])
              )
            )`,
        [orgId],
      ),
      groupRows(
        db,
        `SELECT status, count(*)::int AS "_count" FROM return_record
          WHERE organization_id = $1 GROUP BY status ORDER BY status`,
        [orgId],
      ),
    ]);
    return {
      branchesByStatus,
      membersByRole,
      scheduledEmployeeCount,
      returnsByStatus,
    };
  },

  // Optional $from (inclusive) / $to (exclusive) scope the counts to a period.
  GetReturnCountsByBranch: async ({ db, actor }, vars) => {
    const orgId = reqId(vars, "orgId");
    requireOrgAdminScope(actor, orgId);
    const from = optTimestamp(vars, "from");
    const to = optTimestamp(vars, "to");
    const q = new Query().eq("organization_id", orgId).period("created_at", from, to);
    const [returnRecords, returnsByReason] = await Promise.all([
      groupRows(
        db,
        `SELECT branch_id AS "branchId", status, count(*)::int AS "_count"
           FROM return_record ${q.where} GROUP BY branch_id, status ORDER BY branch_id, status`,
        q.params,
      ),
      groupRows(
        db,
        `SELECT return_reason AS "returnReason", count(*)::int AS "_count",
               COALESCE(SUM(unit_price * COALESCE(quantity, 0)), 0)::float8 AS "_value"
           FROM return_record ${q.where} GROUP BY return_reason ORDER BY return_reason`,
        q.params,
      ),
    ]);
    return { returnRecords, returnsByReason };
  },

  // Branch dashboard counts: assigned active employees and returns by status.
  GetBranchStats: async ({ db, actor }, vars) => {
    const branchId = reqId(vars, "branchId");
    await requireManagedBranch(db, actor, branchId);
    const from = optTimestamp(vars, "from");
    const to = optTimestamp(vars, "to");
    const q = new Query().eq("branch_id", branchId).period("created_at", from, to);
    const [memberCount, scheduledMemberCount, returnsByStatus, returnsByReason] = await Promise.all([
      countRows(
        db,
        `SELECT count(*)::int AS "_count"
           FROM user_branch_assignment a
           JOIN organization_member m ON m.id = a.member_id
          WHERE a.branch_id = $1 AND m.role = 'employee' AND m.status = 'active'`,
        [branchId],
      ),
      countRows(
        db,
        `WITH business_day AS (
           SELECT (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kolkata')::date AS today
         )
         SELECT count(DISTINCT m.id)::int AS "_count"
           FROM user_branch_assignment a
           JOIN organization_member m ON m.id = a.member_id
           CROSS JOIN business_day d
           LEFT JOIN LATERAL (
             SELECT h.weekly_days_off
               FROM employee_schedule_history h
              WHERE h.member_id = m.id
                AND h.effective_from <= d.today
                AND (h.effective_to IS NULL OR h.effective_to > d.today)
              ORDER BY h.effective_from DESC
              LIMIT 1
           ) schedule ON true
          WHERE a.branch_id = $1
            AND m.role = 'employee'
            AND m.status = 'active'
            AND NOT (
              EXTRACT(DOW FROM d.today)::smallint = ANY(
                COALESCE(schedule.weekly_days_off, ARRAY[0]::smallint[])
              )
            )`,
        [branchId],
      ),
      groupRows(
        db,
        `SELECT status, count(*)::int AS "_count"
           FROM return_record ${q.where} GROUP BY status ORDER BY status`,
        q.params,
      ),
      groupRows(
        db,
        `SELECT return_reason AS "returnReason", count(*)::int AS "_count",
               COALESCE(SUM(unit_price * COALESCE(quantity, 0)), 0)::float8 AS "_value"
           FROM return_record ${q.where} GROUP BY return_reason ORDER BY return_reason`,
        q.params,
      ),
    ]);
    return { memberCount, scheduledMemberCount, returnsByStatus, returnsByReason };
  },
};

import { requireManagedBranch, requireOrgAdminScope } from "../authz";
import type { SqlExecutor } from "../../db/executor";
import type { OperationRegistry } from "../operation";
import { countRows, groupRows, Query } from "../sql";
import { optTimestamp, reqId } from "../vars";

async function returnBreakdown(db: SqlExecutor, q: Query, byBranch: boolean) {
  const rows = await groupRows(
    db,
    `SELECT ${byBranch ? 'branch_id AS "branchId", ' : ''}status, return_reason AS "returnReason",
            GROUPING(return_reason) = 0 AS "byReason", count(*)::int AS "_count",
            COALESCE(SUM(unit_price * COALESCE(quantity, 0)), 0)::float8 AS "_value"
       FROM return_record ${q.where}
       GROUP BY GROUPING SETS ((${byBranch ? "branch_id, " : ""}status), (return_reason))
       ORDER BY ${byBranch ? "branch_id, " : ""}status, return_reason`,
    q.params,
  );
  return {
    returnsByStatus: rows.filter((row) => !row.byReason).map(({ branchId, status, _count }) => ({
      ...(byBranch ? { branchId } : {}), status, _count,
    })),
    returnsByReason: rows.filter((row) => row.byReason).map(({ returnReason, _count, _value }) => ({
      returnReason, _count, _value,
    })),
  };
}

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
      groupRows(
        db,
        `WITH business_day AS (
           SELECT (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kolkata')::date AS today
         )
         SELECT count(DISTINCT m.id)::int AS "_count"${vars.includeAttendancePopulation === true
          ? `, COALESCE(array_agg(DISTINCT m.auth_uid) FILTER (WHERE m.auth_uid IS NOT NULL), ARRAY[]::text[]) AS "employeeUids"`
          : ""}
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
            AND m.role IN ('employee', 'branchManager')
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
      scheduledEmployeeCount: scheduledEmployeeCount.length ? scheduledEmployeeCount : [{ _count: 0 }],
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
    const breakdown = await returnBreakdown(db, q, true);
    return { returnRecords: breakdown.returnsByStatus, returnsByReason: breakdown.returnsByReason };
  },

  // Branch dashboard counts: assigned active employees and returns by status.
  GetBranchStats: async ({ db, actor }, vars) => {
    const branchId = reqId(vars, "branchId");
    await requireManagedBranch(db, actor, branchId);
    const from = optTimestamp(vars, "from");
    const to = optTimestamp(vars, "to");
    const q = new Query().eq("branch_id", branchId).period("created_at", from, to);
    const returnsByStatusQuery = () => groupRows(
      db,
      `SELECT status, count(*)::int AS "_count"
         FROM return_record ${q.where} GROUP BY status ORDER BY status`,
      q.params,
    );
    if (vars.view === "returns") return returnBreakdown(db, q, false);
    const [memberCount, scheduledMemberCount, returns] = await Promise.all([
      countRows(
        db,
        `SELECT count(*)::int AS "_count"
           FROM user_branch_assignment a
           JOIN organization_member m ON m.id = a.member_id
          WHERE a.branch_id = $1 AND m.role = 'employee' AND m.status = 'active'`,
        [branchId],
      ),
      groupRows(
        db,
        `WITH business_day AS (
           SELECT (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kolkata')::date AS today
         )
         SELECT count(DISTINCT m.id)::int AS "_count"${vars.view === "dashboard"
          ? `, COALESCE(array_agg(DISTINCT m.auth_uid) FILTER (WHERE m.auth_uid IS NOT NULL), ARRAY[]::text[]) AS "employeeUids"`
          : ""}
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
      vars.view === "dashboard"
        ? returnsByStatusQuery().then((returnsByStatus) => ({ returnsByStatus, returnsByReason: [] }))
        : returnBreakdown(db, q, false),
    ]);
    return {
      memberCount,
      scheduledMemberCount: scheduledMemberCount.length ? scheduledMemberCount : [{ _count: 0 }],
      ...returns,
    };
  },
};

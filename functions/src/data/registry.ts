import type { OperationRegistry } from "./operation";
import { assetsOps } from "./ops/assets";
import { branchesOps } from "./ops/branches";
import { dashboardsOps } from "./ops/dashboards";
import { leavePolicyOps } from "./ops/leavePolicy";
import { leavesOps } from "./ops/leaves";
import { licensePlanOps } from "./ops/licensePlans";
import { membersOps } from "./ops/members";
import { organizationLicenseOps } from "./ops/organizationLicenses";
import { organizationsOps } from "./ops/organizations";
import { offSiteWorkOps } from "./ops/offSiteWork";
import { overtimeRequestOps } from "./ops/overtimeRequests";
import { returnsOps } from "./ops/returns";
import { shiftSwapOps } from "./ops/shiftSwaps";
import { workforceOps } from "./ops/workforce";
import { payrollOps } from "./ops/payroll";
import { attendanceReviewOps } from "./ops/attendanceReview";
import { locationAlertOps } from "./ops/locationAlerts";
import { deviceTokenOps } from "./ops/deviceTokens";

/** Every operation reachable through the `dataOp` callable, by name. */
export const operations: OperationRegistry = {
  ...organizationsOps,
  ...branchesOps,
  ...assetsOps,
  ...membersOps,
  ...returnsOps,
  ...leavesOps,
  ...leavePolicyOps,
  ...offSiteWorkOps,
  ...overtimeRequestOps,
  ...shiftSwapOps,
  ...dashboardsOps,
  ...licensePlanOps,
  ...organizationLicenseOps,
  ...workforceOps,
  ...payrollOps,
  ...attendanceReviewOps,
  ...locationAlertOps,
  ...deviceTokenOps,
};

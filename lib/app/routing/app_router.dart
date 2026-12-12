import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:workaxis/app/routing/app_routes.dart';
import 'package:workaxis/app/routing/role_destinations.dart';
import 'package:workaxis/app/routing/route_error_screen.dart';
import 'package:workaxis/app/shell/adaptive_app_shell.dart';
import 'package:workaxis/app/startup/splash_screen.dart';
import 'package:workaxis/features/access/presentation/controllers/access_controller.dart';
import 'package:workaxis/features/access/presentation/controllers/branch_context_controller.dart';
import 'package:workaxis/features/access/presentation/screens/access_verification_screen.dart';
import 'package:workaxis/features/access/presentation/screens/branch_selection_screen.dart';
import 'package:workaxis/features/access/presentation/screens/no_branch_assigned_screen.dart';
import 'package:workaxis/features/assets/presentation/screens/assets_screen.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/authentication/presentation/controllers/auth_controller.dart';
import 'package:workaxis/features/authentication/presentation/screens/sign_in_screen.dart';
import 'package:workaxis/features/branch_dashboard/presentation/screens/branch_home_screen.dart';
import 'package:workaxis/features/branches/presentation/screens/branch_details_screen.dart';
import 'package:workaxis/features/branches/presentation/screens/branch_editor_route.dart';
import 'package:workaxis/features/branches/presentation/screens/branch_management_screen.dart';
import 'package:workaxis/features/employees/presentation/screens/employee_details_screen.dart';
import 'package:workaxis/features/employees/presentation/screens/employee_directory_screen.dart';
import 'package:workaxis/features/employees/presentation/screens/organization_member_form_route.dart';
import 'package:workaxis/features/attendance/presentation/screens/attendance_details_route.dart';
import 'package:workaxis/features/attendance/presentation/screens/attendance_operations_screen.dart';
import 'package:workaxis/features/attendance/presentation/screens/group_attendance_route.dart';
import 'package:workaxis/features/employee_home/presentation/screens/employee_home_screen.dart';
import 'package:workaxis/features/organization_dashboard/presentation/screens/organization_home_screen.dart';
import 'package:workaxis/features/platform_dashboard/presentation/screens/platform_home_screen.dart';
import 'package:workaxis/features/platform_organizations/presentation/screens/add_organization_screen.dart';
import 'package:workaxis/features/platform_organizations/presentation/screens/edit_organization_screen.dart';
import 'package:workaxis/features/platform_organizations/presentation/screens/organization_admin_form_route.dart';
import 'package:workaxis/features/platform_organizations/presentation/screens/organization_admin_password_route.dart';
import 'package:workaxis/features/platform_organizations/presentation/screens/organization_details_screen.dart';
import 'package:workaxis/features/platform_organizations/presentation/screens/organization_license_route.dart';
import 'package:workaxis/features/platform_organizations/presentation/screens/organizations_list_screen.dart';
import 'package:workaxis/features/plans/presentation/screens/license_plan_form_screen.dart';
import 'package:workaxis/features/plans/presentation/screens/license_plans_screen.dart';
import 'package:workaxis/features/platform_users/presentation/screens/platform_administrator_details_screen.dart';
import 'package:workaxis/features/platform_users/presentation/screens/reset_administrator_password_route.dart';
import 'package:workaxis/features/platform_users/presentation/screens/platform_administrator_form_screen.dart';
import 'package:workaxis/features/platform_users/presentation/screens/platform_users_list_screen.dart';
import 'package:workaxis/features/profile/presentation/screens/employee_profile_screen.dart';
import 'package:workaxis/features/reports/presentation/screens/operational_reports_screen.dart';
import 'package:workaxis/features/payroll/presentation/screens/payslips_screen.dart';
import 'package:workaxis/features/returns/presentation/screens/employee_returns_screen.dart';
import 'package:workaxis/features/returns/presentation/screens/return_details_route.dart';
import 'package:workaxis/features/returns/presentation/screens/submit_return_route.dart';
import 'package:workaxis/features/returns/presentation/screens/returns_operations_screen.dart';
import 'package:workaxis/features/leaves/presentation/screens/leaves_screen.dart';
import 'package:workaxis/features/off_site_work/presentation/screens/off_site_work_details_screen.dart';
import 'package:workaxis/features/off_site_work/presentation/screens/off_site_work_screen.dart';
import 'package:workaxis/features/overtime/presentation/screens/overtime_screen.dart';
import 'package:workaxis/features/shift_swaps/presentation/screens/shift_swaps_screen.dart';
import 'package:workaxis/features/settings/presentation/screens/organization_settings_screen.dart';
import 'package:workaxis/features/settings/presentation/screens/platform_settings_screen.dart';

/// Creates the centralized [GoRouter] configured with role-based routing, adaptive shells, and access guards.
GoRouter createAppRouter({
  required AuthController authController,
  required AccessController accessController,
  required BranchContextController branchController,
  String initialLocation = AppRoutes.signIn,
}) {
  return GoRouter(
    initialLocation: initialLocation,
    refreshListenable: Listenable.merge([
      authController,
      accessController,
      branchController,
    ]),
    errorBuilder: (context, state) =>
        RouteErrorScreen(location: state.uri.toString()),
    redirect: (context, state) => resolveRedirect(
      matchedLocation: state.matchedLocation,
      authController: authController,
      accessController: accessController,
      branchController: branchController,
    ),
    routes: [
      GoRoute(
        path: AppRoutes.signIn,
        builder: (context, state) => const SignInScreen(),
      ),
      GoRoute(
        path: AppRoutes.verifyAccess,
        builder: (context, state) => const AccessVerificationScreen(),
      ),
      GoRoute(
        path: AppRoutes.selectBranch,
        builder: (context, state) => const BranchSelectionScreen(),
      ),
      GoRoute(
        path: AppRoutes.noBranchAssigned,
        builder: (context, state) => const NoBranchAssignedScreen(),
      ),
      GoRoute(
        path: AppRoutes.splash,
        builder: (context, state) => const SplashScreen(),
      ),

      // -------------------------------------------------------------
      // Platform Owner / Platform Admin Shell & Routes
      // -------------------------------------------------------------
      ShellRoute(
        builder: (context, state, child) {
          final isOwner =
              accessController.accessContext?.user.role ==
              UserRole.platformOwner;
          final destinations = RoleDestinations.platform(isOwner: isOwner);

          return AdaptiveAppShell(
            currentRoute: state.matchedLocation,
            destinations: destinations,
            child: child,
          );
        },
        routes: [
          GoRoute(
            path: AppRoutes.platformWorkspace,
            builder: (context, state) => const PlatformHomeScreen(),
          ),
          GoRoute(
            path: AppRoutes.platformOrganizations,
            builder: (context, state) => const OrganizationsListScreen(),
            routes: [
              GoRoute(
                path: 'add',
                builder: (context, state) => const AddOrganizationScreen(),
              ),
              GoRoute(
                path: ':id',
                builder: (context, state) {
                  final id = state.pathParameters['id'] ?? '';
                  return OrganizationDetailsScreen(organizationId: id);
                },
                routes: [
                  GoRoute(
                    path: 'edit',
                    builder: (context, state) {
                      final id = state.pathParameters['id'] ?? '';
                      return EditOrganizationScreen(organizationId: id);
                    },
                  ),
                  GoRoute(
                    path: 'administrators/add',
                    builder: (context, state) => OrganizationAdminFormRoute(
                      organizationId: state.pathParameters['id'] ?? '',
                    ),
                  ),
                  GoRoute(
                    path: 'administrators/:adminId/edit',
                    builder: (context, state) => OrganizationAdminFormRoute(
                      organizationId: state.pathParameters['id'] ?? '',
                      administratorId: state.pathParameters['adminId'] ?? '',
                    ),
                  ),
                  GoRoute(
                    path: 'administrators/:adminId/password',
                    builder: (context, state) => OrganizationAdminPasswordRoute(
                      organizationId: state.pathParameters['id'] ?? '',
                      administratorId: state.pathParameters['adminId'] ?? '',
                    ),
                  ),
                  GoRoute(
                    path: 'license/:action',
                    builder: (context, state) => OrganizationLicenseRoute(
                      organizationId: state.pathParameters['id'] ?? '',
                      action: state.pathParameters['action'] ?? '',
                    ),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.platformPlans,
            builder: (context, state) => const LicensePlansScreen(),
            routes: [
              GoRoute(
                path: 'add',
                builder: (context, state) => const LicensePlanFormScreen(),
              ),
              GoRoute(
                path: ':id/edit',
                builder: (context, state) => LicensePlanFormScreen(
                  planId: state.pathParameters['id'] ?? '',
                ),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.platformUsers,
            builder: (context, state) => const PlatformUsersListScreen(),
            routes: [
              GoRoute(
                path: 'add',
                builder: (context, state) =>
                    const PlatformAdministratorFormScreen(),
              ),
              GoRoute(
                path: ':id',
                builder: (context, state) {
                  final id = state.pathParameters['id'] ?? '';
                  return PlatformAdministratorDetailsScreen(
                    administratorId: id,
                  );
                },
                routes: [
                  GoRoute(
                    path: 'edit',
                    builder: (context, state) =>
                        PlatformAdministratorFormScreen(
                          administratorId: state.pathParameters['id'] ?? '',
                        ),
                  ),
                  GoRoute(
                    path: 'reset-password',
                    builder: (context, state) =>
                        ResetAdministratorPasswordRoute(
                          administratorId: state.pathParameters['id'] ?? '',
                        ),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.platformSettings,
            builder: (context, state) => const PlatformSettingsScreen(),
          ),
        ],
      ),

      // -------------------------------------------------------------
      // Organization Admin Shell & Routes
      // -------------------------------------------------------------
      ShellRoute(
        builder: (context, state, child) {
          const destinations = RoleDestinations.organizationAdmin;

          return AdaptiveAppShell(
            currentRoute: state.matchedLocation,
            destinations: destinations,
            child: child,
          );
        },
        routes: [
          GoRoute(
            path: AppRoutes.orgAdminWorkspace,
            builder: (context, state) => const OrganizationHomeScreen(),
          ),
          GoRoute(
            path: AppRoutes.orgAdminBranches,
            builder: (context, state) => const BranchManagementScreen(),
            routes: [
              GoRoute(
                path: 'add',
                builder: (context, state) => const BranchEditorRoute(),
              ),
              GoRoute(
                path: ':id',
                builder: (context, state) => BranchDetailsScreen(
                  branchId: state.pathParameters['id'] ?? '',
                ),
                routes: [
                  GoRoute(
                    path: 'edit',
                    builder: (context, state) => BranchEditorRoute(
                      branchId: state.pathParameters['id'] ?? '',
                    ),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.orgAdminEmployees,
            builder: (context, state) => const EmployeeDirectoryScreen(),
            routes: [
              GoRoute(
                path: 'add',
                builder: (context, state) => const OrganizationMemberFormRoute(
                  listRoute: AppRoutes.orgAdminEmployees,
                  listLabel: 'Employee Directory',
                ),
              ),
              GoRoute(
                path: ':id',
                builder: (context, state) => EmployeeDetailsScreen(
                  memberId: state.pathParameters['id'] ?? '',
                  listRoute: AppRoutes.orgAdminEmployees,
                  listLabel: 'Employee Directory',
                ),
                routes: [
                  GoRoute(
                    path: 'edit',
                    builder: (context, state) => OrganizationMemberFormRoute(
                      memberId: state.pathParameters['id'] ?? '',
                      listRoute: AppRoutes.orgAdminEmployees,
                      listLabel: 'Employee Directory',
                    ),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.orgAdminAssets,
            builder: (context, state) => const AssetsScreen(),
          ),
          GoRoute(
            path: AppRoutes.orgAdminAttendance,
            builder: (context, state) => const AttendanceOperationsScreen(),
            routes: [
              GoRoute(
                path: 'group',
                builder: (context, state) => const GroupAttendanceRoute(
                  listRoute: AppRoutes.orgAdminAttendance,
                  listLabel: 'Organization Attendance',
                ),
              ),
              GoRoute(
                path: ':id',
                builder: (context, state) => AttendanceDetailsRoute(
                  entryId: state.pathParameters['id'] ?? '',
                  listRoute: AppRoutes.orgAdminAttendance,
                  listLabel: 'Organization Attendance',
                ),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.orgAdminReturns,
            builder: (context, state) => const ReturnsOperationsScreen(),
            routes: [
              GoRoute(
                path: ':id',
                builder: (context, state) => ReturnDetailsRoute(
                  returnId: state.pathParameters['id'] ?? '',
                  listRoute: AppRoutes.orgAdminReturns,
                  listLabel: 'Organization Returns',
                ),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.orgAdminReports,
            builder: (context, state) => const OperationalReportsScreen(),
          ),
          GoRoute(
            path: AppRoutes.orgAdminPayslips,
            builder: (context, state) => const PayslipsScreen(),
          ),
          GoRoute(
            path: AppRoutes.orgAdminLeaves,
            builder: (context, state) => const LeavesScreen(),
          ),
          GoRoute(
            path: AppRoutes.orgAdminOffSiteWork,
            builder: (context, state) => const OffSiteWorkScreen(),
            routes: [
              GoRoute(
                path: ':id',
                builder: (context, state) => OffSiteWorkDetailsScreen(
                  assignmentId: state.pathParameters['id'] ?? '',
                  listRoute: AppRoutes.orgAdminOffSiteWork,
                ),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.orgAdminOvertime,
            builder: (context, state) => const OvertimeScreen(),
          ),
          GoRoute(
            path: AppRoutes.orgAdminShiftSwaps,
            builder: (context, state) => const ShiftSwapsScreen(),
          ),
          GoRoute(
            path: AppRoutes.orgAdminSettings,
            builder: (context, state) => const OrganizationSettingsScreen(),
          ),
        ],
      ),

      // -------------------------------------------------------------
      // Branch Manager Shell & Routes
      // -------------------------------------------------------------
      ShellRoute(
        builder: (context, state, child) {
          const destinations = RoleDestinations.branchManager;

          return AdaptiveAppShell(
            currentRoute: state.matchedLocation,
            destinations: destinations,
            child: child,
          );
        },
        routes: [
          GoRoute(
            path: AppRoutes.branchManagerWorkspace,
            builder: (context, state) => const BranchHomeScreen(),
          ),
          GoRoute(
            path: AppRoutes.branchManagerEmployees,
            builder: (context, state) => const EmployeeDirectoryScreen(),
            routes: [
              GoRoute(
                path: 'add',
                builder: (context, state) => const OrganizationMemberFormRoute(
                  listRoute: AppRoutes.branchManagerEmployees,
                  listLabel: 'Branch Employees',
                ),
              ),
              GoRoute(
                path: ':id',
                builder: (context, state) => EmployeeDetailsScreen(
                  memberId: state.pathParameters['id'] ?? '',
                  listRoute: AppRoutes.branchManagerEmployees,
                  listLabel: 'Branch Employees',
                ),
                routes: [
                  GoRoute(
                    path: 'edit',
                    builder: (context, state) => OrganizationMemberFormRoute(
                      memberId: state.pathParameters['id'] ?? '',
                      listRoute: AppRoutes.branchManagerEmployees,
                      listLabel: 'Branch Employees',
                    ),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.branchManagerAssets,
            builder: (context, state) => const AssetsScreen(),
          ),
          GoRoute(
            path: AppRoutes.branchManagerAttendance,
            builder: (context, state) => const AttendanceOperationsScreen(),
            routes: [
              GoRoute(
                path: 'group',
                builder: (context, state) => const GroupAttendanceRoute(
                  listRoute: AppRoutes.branchManagerAttendance,
                  listLabel: 'Branch Attendance',
                ),
              ),
              GoRoute(
                path: ':id',
                builder: (context, state) => AttendanceDetailsRoute(
                  entryId: state.pathParameters['id'] ?? '',
                  listRoute: AppRoutes.branchManagerAttendance,
                  listLabel: 'Branch Attendance',
                ),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.branchManagerReturns,
            builder: (context, state) => const ReturnsOperationsScreen(),
            routes: [
              GoRoute(
                path: 'add',
                builder: (context, state) => const SubmitReturnRoute(
                  listRoute: AppRoutes.branchManagerReturns,
                  listLabel: 'Branch Returns',
                ),
              ),
              GoRoute(
                path: ':id',
                builder: (context, state) => ReturnDetailsRoute(
                  returnId: state.pathParameters['id'] ?? '',
                  listRoute: AppRoutes.branchManagerReturns,
                  listLabel: 'Branch Returns',
                ),
                routes: [
                  GoRoute(
                    path: 'edit',
                    builder: (context, state) => SubmitReturnRoute(
                      returnId: state.pathParameters['id'] ?? '',
                      listRoute: AppRoutes.branchManagerReturns,
                      listLabel: 'Branch Returns',
                    ),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.branchManagerReports,
            builder: (context, state) => const OperationalReportsScreen(),
          ),
          GoRoute(
            path: AppRoutes.branchManagerPayslips,
            builder: (context, state) => const PayslipsScreen(),
          ),
          GoRoute(
            path: AppRoutes.branchManagerLeaves,
            builder: (context, state) => const LeavesScreen(),
          ),
          GoRoute(
            path: AppRoutes.branchManagerOffSiteWork,
            builder: (context, state) => const OffSiteWorkScreen(),
            routes: [
              GoRoute(
                path: ':id',
                builder: (context, state) => OffSiteWorkDetailsScreen(
                  assignmentId: state.pathParameters['id'] ?? '',
                  listRoute: AppRoutes.branchManagerOffSiteWork,
                ),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.branchManagerOvertime,
            builder: (context, state) => const OvertimeScreen(),
          ),
          GoRoute(
            path: AppRoutes.branchManagerShiftSwaps,
            builder: (context, state) => const ShiftSwapsScreen(),
          ),
        ],
      ),

      // -------------------------------------------------------------
      // Employee Shell & Routes
      // -------------------------------------------------------------
      ShellRoute(
        builder: (context, state, child) {
          const destinations = RoleDestinations.employee;

          return AdaptiveAppShell(
            currentRoute: state.matchedLocation,
            destinations: destinations,
            child: child,
          );
        },
        routes: [
          GoRoute(
            path: AppRoutes.employeeWorkspace,
            builder: (context, state) => const EmployeeHomeScreen(),
          ),
          GoRoute(
            path: AppRoutes.employeeAttendance,
            builder: (context, state) => const AttendanceOperationsScreen(),
            routes: [
              GoRoute(
                path: ':id',
                builder: (context, state) => AttendanceDetailsRoute(
                  entryId: state.pathParameters['id'] ?? '',
                  listRoute: AppRoutes.employeeAttendance,
                  listLabel: 'My Attendance',
                ),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.employeePayslips,
            builder: (context, state) => const PayslipsScreen(),
          ),
          GoRoute(
            path: AppRoutes.employeeOffSiteWork,
            builder: (context, state) => const OffSiteWorkScreen(),
            routes: [
              GoRoute(
                path: ':id',
                builder: (context, state) => OffSiteWorkDetailsScreen(
                  assignmentId: state.pathParameters['id'] ?? '',
                  listRoute: AppRoutes.employeeOffSiteWork,
                ),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.employeeOvertime,
            builder: (context, state) => const OvertimeScreen(),
          ),
          GoRoute(
            path: AppRoutes.employeeShiftSwaps,
            builder: (context, state) => const ShiftSwapsScreen(),
          ),
          GoRoute(
            path: AppRoutes.employeeReturns,
            builder: (context, state) => const EmployeeReturnsScreen(),
            routes: [
              GoRoute(
                path: 'add',
                builder: (context, state) => const SubmitReturnRoute(
                  listRoute: AppRoutes.employeeReturns,
                  listLabel: 'My Returns',
                ),
              ),
              GoRoute(
                path: ':id',
                builder: (context, state) => ReturnDetailsRoute(
                  returnId: state.pathParameters['id'] ?? '',
                  listRoute: AppRoutes.employeeReturns,
                  listLabel: 'My Returns',
                ),
                routes: [
                  GoRoute(
                    path: 'edit',
                    builder: (context, state) => SubmitReturnRoute(
                      returnId: state.pathParameters['id'] ?? '',
                      listRoute: AppRoutes.employeeReturns,
                      listLabel: 'My Returns',
                    ),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.employeeLeaves,
            builder: (context, state) => const LeavesScreen(),
          ),
          GoRoute(
            path: AppRoutes.employeeProfile,
            builder: (context, state) => const EmployeeProfileScreen(),
          ),
          GoRoute(
            path: AppRoutes.employeeAssets,
            builder: (context, state) => const AssetsScreen(),
          ),
        ],
      ),
    ],
  );
}

/// Pure redirect decision for [matchedLocation]; `null` means "stay".
///
/// Order of guards: startup, authentication, access resolution, Branch Manager
/// branch context, then role-area protection.
String? resolveRedirect({
  required String matchedLocation,
  required AuthController authController,
  required AccessController accessController,
  required BranchContextController branchController,
}) {
  final matched = matchedLocation;

  // 0. While the previous session is being restored, show the splash.
  if (authController.isInitializing) {
    return matched == AppRoutes.splash ? null : AppRoutes.splash;
  }

  // 1. Unauthenticated users must always be directed to Sign In
  if (!authController.isAuthenticated) {
    return matched == AppRoutes.signIn ? null : AppRoutes.signIn;
  }

  // 2. Authenticated users never rest on Sign In or the splash.
  if (matched == AppRoutes.signIn || matched == AppRoutes.splash) {
    return AppRoutes.verifyAccess;
  }

  // 3. Access must be resolved before any other screen is reachable.
  final accessContext = accessController.accessContext;
  if (accessContext == null) {
    return matched == AppRoutes.verifyAccess ? null : AppRoutes.verifyAccess;
  }

  final role = accessContext.user.role;
  final isBranchManager = role == UserRole.branchManager;
  final canSwitchBranches =
      (isBranchManager || role == UserRole.employee) &&
      accessContext.hasMultipleAssignedBranches;

  // 4. A Branch Manager is always gated until a branch context exists.
  if (isBranchManager && !branchController.hasActiveBranch) {
    if (accessContext.hasNoAssignedBranches) {
      return matched == AppRoutes.noBranchAssigned
          ? null
          : AppRoutes.noBranchAssigned;
    }
    return matched == AppRoutes.selectBranch ? null : AppRoutes.selectBranch;
  }

  // Branch selection is for employees and Branch Managers with more than one
  // active branch. Resolved users have nothing to do on the other utility
  // screens.
  if (matched == AppRoutes.verifyAccess ||
      matched == AppRoutes.noBranchAssigned ||
      (matched == AppRoutes.selectBranch && !canSwitchBranches)) {
    return defaultRouteForRole(role);
  }

  // 6. Role-based Route Protection
  return redirectForRoleRoute(role: role, matchedLocation: matched);
}

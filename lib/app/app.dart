import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:workaxis/core/storage/attachment_storage.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/app/bootstrap/backend_factory.dart';
import 'package:workaxis/app/routing/app_router.dart';
import 'package:workaxis/app/routing/app_routes.dart';
import 'package:workaxis/app/session/session_controller.dart';
import 'package:workaxis/app/theme/app_theme.dart';
import 'package:workaxis/core/session/session_scoped.dart';
import 'package:workaxis/features/access/presentation/controllers/access_controller.dart';
import 'package:workaxis/features/access/presentation/controllers/branch_context_controller.dart';
import 'package:workaxis/features/attendance/domain/repositories/attendance_exceptions_repository.dart';
import 'package:workaxis/features/location_alerts/domain/repositories/location_alerts_repository.dart';
import 'package:workaxis/features/attendance/presentation/controllers/attendance_controller.dart';
import 'package:workaxis/features/assets/presentation/controllers/assets_controller.dart';
import 'package:workaxis/features/authentication/presentation/controllers/auth_controller.dart';
import 'package:workaxis/features/branch_dashboard/presentation/controllers/branch_dashboard_controller.dart';
import 'package:workaxis/features/branches/presentation/controllers/branch_management_controller.dart';
import 'package:workaxis/features/employee_home/presentation/controllers/employee_home_controller.dart';
import 'package:workaxis/features/employees/presentation/controllers/organization_members_controller.dart';
import 'package:workaxis/features/employees/domain/repositories/organization_members_repository.dart';
import 'package:workaxis/features/employees/domain/repositories/employee_workforce_repository.dart';
import 'package:workaxis/features/organization_dashboard/presentation/controllers/organization_dashboard_controller.dart';
import 'package:workaxis/features/platform_dashboard/presentation/controllers/platform_dashboard_controller.dart';
import 'package:workaxis/features/platform_organizations/presentation/controllers/platform_organizations_controller.dart';
import 'package:workaxis/features/plans/presentation/controllers/license_plans_controller.dart';
import 'package:workaxis/features/platform_users/presentation/controllers/platform_users_controller.dart';
import 'package:workaxis/features/reports/presentation/controllers/reports_controller.dart';
import 'package:workaxis/features/payroll/presentation/controllers/payslips_controller.dart';
import 'package:workaxis/features/returns/presentation/controllers/returns_controller.dart';
import 'package:workaxis/features/leaves/presentation/controllers/leaves_controller.dart';
import 'package:workaxis/features/leave_policy/presentation/controllers/leave_policy_controller.dart';
import 'package:workaxis/features/off_site_work/presentation/controllers/off_site_work_controller.dart';
import 'package:workaxis/features/overtime/presentation/controllers/overtime_controller.dart';
import 'package:workaxis/features/shift_swaps/presentation/controllers/shift_swap_controller.dart';
import 'package:workaxis/features/settings/presentation/controllers/settings_controller.dart';
import 'package:workaxis/features/location_tracking/presentation/controllers/location_tracking_controller.dart';
import 'package:workaxis/features/location_tracking/presentation/controllers/location_tracking_off_site_listener.dart';
import 'package:workaxis/features/push_notifications/presentation/controllers/push_notifications_controller.dart';

/// Root WorkAxis application widget configuring providers, theming, and routing.
///
/// All repositories arrive as one [BackendRepositories] value (built by
/// [BackendFactory]), so a mock and a production repository can never be mixed
/// by forgetting an argument.
class WorkAxisApp extends StatefulWidget {
  const WorkAxisApp({
    super.key,
    required this.repositories,
    this.initialLocation,
  });

  final BackendRepositories repositories;
  final String? initialLocation;

  @override
  State<WorkAxisApp> createState() => _WorkAxisAppState();
}

class _WorkAxisAppState extends State<WorkAxisApp> with WidgetsBindingObserver {
  late final AuthController _authController;
  late final AccessController _accessController;
  late final BranchContextController _branchController;
  late final PlatformDashboardController _platformController;
  late final LicensePlansController _licensePlansController;
  late final PlatformOrganizationsController _platformOrganizationsController;
  late final PlatformUsersController _platformUsersController;
  late final OrganizationDashboardController _orgController;
  late final BranchDashboardController _branchDashboardController;
  late final EmployeeHomeController _employeeController;
  late final BranchManagementController _branchManagementController;
  late final OrganizationMembersController _organizationMembersController;
  late final AssetsController _assetsController;
  late final AttendanceController _attendanceController;
  late final ReturnsController _returnsController;
  late final LeavesController _leavesController;
  late final LeavePolicyController _leavePolicyController;
  late final OffSiteWorkController _offSiteWorkController;
  late final OvertimeController _overtimeController;
  late final ShiftSwapController _shiftSwapController;
  late final ReportsController _reportsController;
  late final PayslipsController _payslipsController;
  late final SettingsController _settingsController;
  late final LocationTrackingController _locationTrackingController;
  late final PushNotificationsController _pushController;
  late final SessionController _sessionController;
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final repos = widget.repositories;

    _authController = AuthController(authRepository: repos.authRepository);
    _branchController = BranchContextController();
    _accessController = AccessController(
      accessRepository: repos.accessRepository,
      onResolved: _branchController.initFromAccessContext,
    );
    _platformController = PlatformDashboardController(
      repository: repos.platformRepository,
    );
    _platformOrganizationsController = PlatformOrganizationsController(
      repository: repos.platformOrganizationsRepository,
    );
    _licensePlansController = LicensePlansController(
      repository: repos.licensePlansRepository,
    );
    _platformUsersController = PlatformUsersController(
      repository: repos.platformUsersRepository,
    );
    _orgController = OrganizationDashboardController(
      repository: repos.orgRepository,
    );
    _branchDashboardController = BranchDashboardController(
      repository: repos.branchRepository,
    );
    final tracking = repos.locationTracking;
    _locationTrackingController = LocationTrackingController(
      tracker: tracking.createTracker(),
      storage: tracking.storage,
      notifier: tracking.notifier,
      now: tracking.now,
      isSupported: tracking.isSupported,
    );
    _pushController = PushNotificationsController(
      services: repos.pushNotifications,
      navigate: (route) => _router.go(route),
    );
    _employeeController = EmployeeHomeController(
      repository: repos.employeeRepository,
      sessionObserver: _locationTrackingController,
    );
    _branchManagementController = BranchManagementController(
      repository: repos.branchManagementRepository,
    );
    _organizationMembersController = OrganizationMembersController(
      repository: repos.organizationMembersRepository,
    );
    _assetsController = AssetsController(
      repository: repos.assetsRepository,
      membersRepository: repos.organizationMembersRepository,
    );
    _attendanceController = AttendanceController(
      repository: repos.attendanceRepository,
    );
    _returnsController = ReturnsController(repository: repos.returnsRepository);
    _leavesController = LeavesController(repository: repos.leavesRepository);
    _leavePolicyController = LeavePolicyController(
      repository: repos.leavePolicyRepository,
    );
    _offSiteWorkController = OffSiteWorkController(
      repository: repos.offSiteWorkRepository,
      progressListener: LocationTrackingOffSiteListener(
        _locationTrackingController,
      ),
    );
    _overtimeController = OvertimeController(
      repository: repos.overtimeRepository,
    );
    _shiftSwapController = ShiftSwapController(
      repository: repos.shiftSwapRepository,
    );
    _reportsController = ReportsController(repository: repos.reportsRepository);
    _payslipsController = PayslipsController(
      repository: repos.payrollRepository,
    );
    _settingsController = SettingsController(
      repository: repos.settingsRepository,
    );

    final branchScoped = <SessionScoped>[
      _branchDashboardController,
      _attendanceController,
      _returnsController,
      _leavesController,
      _offSiteWorkController,
      _overtimeController,
      _organizationMembersController,
      _assetsController,
      _reportsController,
      _payslipsController,
    ];
    _sessionController = SessionController(
      auth: _authController,
      access: _accessController,
      branch: _branchController,
      sessionScoped: [
        _platformController,
        _licensePlansController,
        _platformOrganizationsController,
        _platformUsersController,
        _orgController,
        _employeeController,
        _branchManagementController,
        _settingsController,
        _leavePolicyController,
        ...repos.sessionResources,
        ...branchScoped,
      ],
      branchScoped: branchScoped,
      beforeSignOut: _pushController.beforeSignOut,
    );

    // Restore any previous session before the first redirect is evaluated.
    _authController.init();

    _router = createAppRouter(
      authController: _authController,
      accessController: _accessController,
      branchController: _branchController,
      initialLocation: widget.initialLocation ?? AppRoutes.signIn,
    );

    // Registers the phone for push once access resolves, and handles taps.
    _accessController.addListener(_onAccessChanged);
  }

  bool _pushStarted = false;

  void _onAccessChanged() {
    final access = _accessController.accessContext;
    if (access != null && !_pushStarted) {
      _pushStarted = true;
      unawaited(_pushController.start());
    }
    _pushController.onAccessChanged(access);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Retry location reports that could not be sent while offline.
    if (state == AppLifecycleState.resumed) {
      _locationTrackingController.onAppResumed();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _accessController.removeListener(_onAccessChanged);
    _pushController.dispose();
    _router.dispose();
    _sessionController.dispose();
    _authController.dispose();
    _accessController.dispose();
    _branchController.dispose();
    _platformController.dispose();
    _platformOrganizationsController.dispose();
    _licensePlansController.dispose();
    _platformUsersController.dispose();
    _orgController.dispose();
    _branchDashboardController.dispose();
    _employeeController.dispose();
    _locationTrackingController.dispose();
    _branchManagementController.dispose();
    _organizationMembersController.dispose();
    _assetsController.dispose();
    _attendanceController.dispose();
    _returnsController.dispose();
    _leavesController.dispose();
    _leavePolicyController.dispose();
    _offSiteWorkController.dispose();
    _overtimeController.dispose();
    _shiftSwapController.dispose();
    _reportsController.dispose();
    _payslipsController.dispose();
    _settingsController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<OrganizationMembersRepository>.value(
          value: widget.repositories.organizationMembersRepository,
        ),
        Provider<EmployeeWorkforceRepository>.value(
          value: widget.repositories.employeeWorkforceRepository,
        ),
        Provider<AttachmentStorage>.value(
          value: widget.repositories.attachmentStorage,
        ),
        Provider<SessionController>.value(value: _sessionController),
        Provider<PushNotificationsController>.value(value: _pushController),
        ChangeNotifierProvider<AuthController>.value(value: _authController),
        ChangeNotifierProvider<AccessController>.value(
          value: _accessController,
        ),
        ChangeNotifierProvider<BranchContextController>.value(
          value: _branchController,
        ),
        ChangeNotifierProvider<PlatformDashboardController>.value(
          value: _platformController,
        ),
        ChangeNotifierProvider<PlatformOrganizationsController>.value(
          value: _platformOrganizationsController,
        ),
        ChangeNotifierProvider<LicensePlansController>.value(
          value: _licensePlansController,
        ),
        ChangeNotifierProvider<PlatformUsersController>.value(
          value: _platformUsersController,
        ),
        ChangeNotifierProvider<OrganizationDashboardController>.value(
          value: _orgController,
        ),
        ChangeNotifierProvider<BranchDashboardController>.value(
          value: _branchDashboardController,
        ),
        ChangeNotifierProvider<LocationTrackingController>.value(
          value: _locationTrackingController,
        ),
        ChangeNotifierProvider<EmployeeHomeController>.value(
          value: _employeeController,
        ),
        ChangeNotifierProvider<BranchManagementController>.value(
          value: _branchManagementController,
        ),
        ChangeNotifierProvider<OrganizationMembersController>.value(
          value: _organizationMembersController,
        ),
        ChangeNotifierProvider<AssetsController>.value(
          value: _assetsController,
        ),
        ChangeNotifierProvider<AttendanceController>.value(
          value: _attendanceController,
        ),
        // Screens create their own exception controllers from this.
        Provider<AttendanceExceptionsRepository>.value(
          value: widget.repositories.attendanceExceptionsRepository,
        ),
        Provider<LocationAlertsRepository>.value(
          value: widget.repositories.locationAlertsRepository,
        ),
        ChangeNotifierProvider<ReturnsController>.value(
          value: _returnsController,
        ),
        ChangeNotifierProvider<LeavesController>.value(
          value: _leavesController,
        ),
        ChangeNotifierProvider<LeavePolicyController>.value(
          value: _leavePolicyController,
        ),
        ChangeNotifierProvider<OffSiteWorkController>.value(
          value: _offSiteWorkController,
        ),
        ChangeNotifierProvider<OvertimeController>.value(
          value: _overtimeController,
        ),
        ChangeNotifierProvider<ShiftSwapController>.value(
          value: _shiftSwapController,
        ),
        ChangeNotifierProvider<ReportsController>.value(
          value: _reportsController,
        ),
        ChangeNotifierProvider<PayslipsController>.value(
          value: _payslipsController,
        ),
        ChangeNotifierProvider<SettingsController>.value(
          value: _settingsController,
        ),
      ],
      child: MaterialApp.router(
        title: 'WorkAxis',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        routerConfig: _router,
      ),
    );
  }
}

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:workaxis/core/backend/account_callables.dart';
import 'package:workaxis/core/backend/callable_functions.dart';
import 'package:workaxis/core/backend/data_gateway.dart';
import 'package:workaxis/features/access/data/sql_connect_access_remote_data_source.dart';
import 'package:workaxis/features/branches/data/sql_connect_branches_remote_data_source.dart';
import 'package:workaxis/features/employees/data/sql_connect_organization_members_remote_data_source.dart';
import 'package:workaxis/features/platform_organizations/data/sql_connect_platform_organizations_remote_data_source.dart';
import 'package:workaxis/features/plans/data/mock_license_plans_repository.dart';
import 'package:workaxis/features/plans/data/sql_connect_license_plans_remote_data_source.dart';
import 'package:workaxis/features/plans/data/sql_connect_license_plans_repository.dart';
import 'package:workaxis/features/plans/domain/repositories/license_plans_repository.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:workaxis/app/config/backend_config.dart';
import 'package:workaxis/core/session/session_scoped.dart';
import 'package:workaxis/core/storage/attachment_storage.dart';
import 'package:workaxis/core/storage/attachment_uploader.dart';
import 'package:workaxis/core/storage/firebase_attachment_storage.dart';
import 'package:workaxis/core/storage/mock_attachment_storage.dart';
import 'package:workaxis/core/time/clock.dart';
import 'package:workaxis/features/access/data/mock_access_data_source.dart';
import 'package:workaxis/features/access/data/mock_access_repository.dart';
import 'package:workaxis/features/access/data/sql_connect_access_repository.dart';
import 'package:workaxis/features/access/domain/repositories/access_repository.dart';
import 'package:workaxis/features/assets/data/mock_assets_repository.dart';
import 'package:workaxis/features/assets/data/sql_connect_assets_repository.dart';
import 'package:workaxis/features/assets/domain/repositories/assets_repository.dart';
import 'package:workaxis/features/attendance/data/attendance_day_counter.dart';
import 'package:workaxis/features/attendance/data/firestore_attendance_exceptions_repository.dart';
import 'package:workaxis/features/attendance/data/firestore_attendance_repository.dart';
import 'package:workaxis/features/attendance/data/mock_attendance_exceptions_repository.dart';
import 'package:workaxis/features/attendance/data/mock_attendance_repository.dart';
import 'package:workaxis/features/attendance/domain/repositories/attendance_exceptions_repository.dart';
import 'package:workaxis/features/location_alerts/data/firestore_location_alerts_repository.dart';
import 'package:workaxis/features/location_alerts/data/mock_location_alerts_repository.dart';
import 'package:workaxis/features/location_alerts/domain/repositories/location_alerts_repository.dart';
import 'package:workaxis/features/attendance/domain/repositories/attendance_repository.dart';
import 'package:workaxis/features/authentication/data/firebase_auth_repository.dart';
import 'package:workaxis/features/authentication/data/mock_auth_repository.dart';
import 'package:workaxis/features/authentication/domain/repositories/authentication_repository.dart';
import 'package:workaxis/features/branch_dashboard/data/mock_branch_dashboard_repository.dart';
import 'package:workaxis/features/branch_dashboard/data/sql_connect_branch_dashboard_repository.dart';
import 'package:workaxis/features/branch_dashboard/domain/repositories/branch_dashboard_repository.dart';
import 'package:workaxis/features/branches/data/mock_branch_management_repository.dart';
import 'package:workaxis/features/branches/data/sql_connect_branch_management_repository.dart';
import 'package:workaxis/features/branches/domain/repositories/branch_management_repository.dart';
import 'package:workaxis/features/employee_home/data/firestore_employee_home_repository.dart';
import 'package:workaxis/features/employee_home/data/mock_employee_home_repository.dart';
import 'package:workaxis/features/employee_home/domain/repositories/employee_home_repository.dart';
import 'package:workaxis/features/employee_home/data/geolocator_device_location_gateway.dart';
import 'package:workaxis/features/employee_home/domain/services/attendance_location_provider.dart';
import 'package:workaxis/features/employee_home/domain/services/gateway_attendance_location_provider.dart';
import 'package:workaxis/features/employees/data/mock_organization_members_repository.dart';
import 'package:workaxis/features/employees/data/sql_connect_organization_members_repository.dart';
import 'package:workaxis/features/employees/data/mock_employee_workforce_repository.dart';
import 'package:workaxis/features/employees/data/sql_connect_employee_workforce_repository.dart';
import 'package:workaxis/features/employees/domain/repositories/employee_workforce_repository.dart';
import 'package:workaxis/features/employees/domain/repositories/organization_members_repository.dart';
import 'package:workaxis/features/organization_dashboard/data/mock_organization_dashboard_repository.dart';
import 'package:workaxis/features/organization_dashboard/data/sql_connect_organization_dashboard_repository.dart';
import 'package:workaxis/features/organization_dashboard/domain/repositories/organization_dashboard_repository.dart';
import 'package:workaxis/features/platform_dashboard/data/mock_platform_dashboard_repository.dart';
import 'package:workaxis/features/platform_dashboard/data/sql_connect_platform_dashboard_repository.dart';
import 'package:workaxis/features/platform_dashboard/domain/repositories/platform_dashboard_repository.dart';
import 'package:workaxis/features/platform_organizations/data/mock_platform_organizations_data_source.dart';
import 'package:workaxis/features/platform_organizations/data/mock_platform_organizations_repository.dart';
import 'package:workaxis/features/platform_organizations/data/sql_connect_platform_organizations_repository.dart';
import 'package:workaxis/features/platform_organizations/domain/repositories/platform_organizations_repository.dart';
import 'package:workaxis/features/platform_users/data/sql_connect_platform_users_remote_data_source.dart';
import 'package:workaxis/features/platform_users/data/sql_connect_platform_users_repository.dart';
import 'package:workaxis/features/platform_users/data/mock_platform_users_repository.dart';
import 'package:workaxis/features/platform_users/domain/repositories/platform_users_repository.dart';
import 'package:workaxis/features/reports/data/mock_reports_repository.dart';
import 'package:workaxis/features/reports/data/sql_connect_reports_repository.dart';
import 'package:workaxis/features/reports/domain/repositories/reports_repository.dart';
import 'package:workaxis/features/payroll/data/mock_payroll_repository.dart';
import 'package:workaxis/features/payroll/data/sql_connect_payroll_repository.dart';
import 'package:workaxis/features/payroll/domain/repositories/payroll_repository.dart';
import 'package:workaxis/features/returns/data/mock_returns_repository.dart';
import 'package:workaxis/features/returns/data/sql_connect_returns_repository.dart';
import 'package:workaxis/features/returns/domain/repositories/returns_repository.dart';
import 'package:workaxis/features/leaves/data/mock_leaves_data_source.dart';
import 'package:workaxis/features/leaves/data/mock_leaves_repository.dart';
import 'package:workaxis/features/leaves/data/sql_connect_leaves_repository.dart';
import 'package:workaxis/features/leaves/domain/repositories/leaves_repository.dart';
import 'package:workaxis/features/leave_policy/data/mock_leave_policy_repository.dart';
import 'package:workaxis/features/leave_policy/data/sql_connect_leave_policy_repository.dart';
import 'package:workaxis/features/leave_policy/domain/repositories/leave_policy_repository.dart';
import 'package:workaxis/features/off_site_work/data/mock_off_site_work_repository.dart';
import 'package:workaxis/features/off_site_work/data/off_site_work_remote_data_source.dart';
import 'package:workaxis/features/off_site_work/data/sql_connect_off_site_work_repository.dart';
import 'package:workaxis/features/off_site_work/domain/repositories/off_site_work_repository.dart';
import 'package:workaxis/features/overtime/data/mock_overtime_repository.dart';
import 'package:workaxis/features/overtime/data/sql_connect_overtime_repository.dart';
import 'package:workaxis/features/overtime/domain/repositories/overtime_repository.dart';
import 'package:workaxis/features/shift_swaps/data/mock_shift_swap_repository.dart';
import 'package:workaxis/features/shift_swaps/data/shift_swap_remote_data_source.dart';
import 'package:workaxis/features/shift_swaps/data/sql_connect_shift_swap_repository.dart';
import 'package:workaxis/features/shift_swaps/domain/repositories/shift_swap_repository.dart';
import 'package:workaxis/features/settings/data/firestore_settings_repository.dart';
import 'package:workaxis/features/settings/data/mock_settings_repository.dart';
import 'package:workaxis/features/settings/domain/repositories/settings_repository.dart';
import 'package:workaxis/features/location_tracking/data/background/background_shift_tracking.dart';
import 'package:workaxis/features/location_tracking/data/background/flutter_background_tracker_channel.dart';
import 'package:workaxis/features/location_tracking/data/gateway_location_alert_reporter.dart';
import 'package:workaxis/features/location_tracking/data/geolocator_location_source.dart';
import 'package:workaxis/features/location_tracking/data/local_shift_notifier.dart';
import 'package:workaxis/features/location_tracking/data/location_tracking_services.dart';
import 'package:workaxis/features/location_tracking/data/shared_preferences_tracking_storage.dart';
import 'package:workaxis/core/notifications/local_notifications_host.dart';
import 'package:workaxis/features/push_notifications/data/push_notification_services.dart';

/// Bundle containing all repositories required to bootstrap the application.
class BackendRepositories {
  const BackendRepositories({
    required this.authRepository,
    required this.accessRepository,
    required this.platformRepository,
    required this.platformOrganizationsRepository,
    required this.licensePlansRepository,
    required this.platformUsersRepository,
    required this.orgRepository,
    required this.branchRepository,
    required this.employeeRepository,
    required this.branchManagementRepository,
    required this.organizationMembersRepository,
    required this.assetsRepository,
    required this.attendanceRepository,
    required this.attendanceExceptionsRepository,
    required this.locationAlertsRepository,
    required this.returnsRepository,
    required this.leavesRepository,
    required this.leavePolicyRepository,
    required this.offSiteWorkRepository,
    required this.overtimeRepository,
    required this.shiftSwapRepository,
    required this.reportsRepository,
    required this.payrollRepository,
    required this.employeeWorkforceRepository,
    required this.settingsRepository,
    required this.attachmentStorage,
    required this.locationTracking,
    required this.pushNotifications,
    this.sessionResources = const [],
  });

  final AuthenticationRepository authRepository;
  final AccessRepository accessRepository;
  final PlatformDashboardRepository platformRepository;
  final PlatformOrganizationsRepository platformOrganizationsRepository;
  final LicensePlansRepository licensePlansRepository;
  final PlatformUsersRepository platformUsersRepository;
  final OrganizationDashboardRepository orgRepository;
  final BranchDashboardRepository branchRepository;
  final EmployeeHomeRepository employeeRepository;
  final BranchManagementRepository branchManagementRepository;
  final OrganizationMembersRepository organizationMembersRepository;
  final AssetsRepository assetsRepository;
  final AttendanceRepository attendanceRepository;
  final AttendanceExceptionsRepository attendanceExceptionsRepository;
  final LocationAlertsRepository locationAlertsRepository;
  final ReturnsRepository returnsRepository;
  final LeavesRepository leavesRepository;
  final LeavePolicyRepository leavePolicyRepository;
  final OffSiteWorkRepository offSiteWorkRepository;
  final OvertimeRepository overtimeRepository;
  final ShiftSwapRepository shiftSwapRepository;
  final ReportsRepository reportsRepository;
  final PayrollRepository payrollRepository;
  final EmployeeWorkforceRepository employeeWorkforceRepository;
  final SettingsRepository settingsRepository;
  final AttachmentStorage attachmentStorage;
  final List<SessionScoped> sessionResources;

  /// Platform services for shift location tracking (a no-op in demo mode).
  final LocationTrackingServices locationTracking;

  /// Platform services for push notifications (a no-op in demo mode, on web
  /// and off Android).
  final PushNotificationServices pushNotifications;
}

/// Factory responsible for instantiating application repositories according to
/// the active [BackendConfig.mode].
class BackendFactory {
  BackendFactory._();

  /// Creates and returns all application repositories configured for the current environment.
  static BackendRepositories createRepositories({
    FirebaseAuth? auth,
    FirebaseFirestore? firestore,
    DataGateway? gateway,
    CallableFunctions? functions,
    AttendanceLocationProvider? locationProvider,
    Now? now,
  }) {
    BackendConfig.assertReleaseSafe();
    if (BackendConfig.isFirebase) {
      final callables = functions ?? FirebaseCallableFunctions();
      final attachmentStorage = FirebaseAttachmentStorage(
        bucket: BackendConfig.attachmentsBucket,
      );
      final attachments = AttachmentUploader(attachmentStorage);
      final accounts = AccountCallables(callables);
      final data = gateway ?? CallableDataGateway();
      final membersSource = SqlConnectOrganizationMembersRemoteDataSource(
        gateway: data,
      );
      final resolvedLocationProvider =
          locationProvider ??
          GatewayAttendanceLocationProvider(
            const GeolocatorDeviceLocationGateway(),
          );
      final localNotifications = LocalNotificationsHost();
      // Android only: location tracking and push are Android features.
      final isAndroid =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
      final workforceRepository = SqlConnectEmployeeWorkforceRepository(
        gateway: data,
      );
      final returnsRepository = SqlConnectReturnsRepository(
        gateway: data,
        now: now,
        attachments: attachments,
      );
      final employeeRepository = FirestoreEmployeeHomeRepository(
        firestore: firestore,
        functions: callables,
        selfieStorage: attachmentStorage,
        locationProvider: resolvedLocationProvider,
        workforceRepository: workforceRepository,
        returnsRepository: returnsRepository,
        now: now,
      );
      final platformOrganizationsRepository =
          SqlConnectPlatformOrganizationsRepository(
            dataSource: SqlConnectPlatformOrganizationsRemoteDataSource(
              gateway: data,
            ),
            functions: callables,
            attachments: attachmentStorage,
          );
      return BackendRepositories(
        authRepository: FirebaseAuthRepository(
          auth: auth,
          firestore: firestore,
          functions: callables,
        ),
        accessRepository: SqlConnectAccessRepository(
          dataSource: SqlConnectAccessRemoteDataSource(gateway: data),
        ),
        platformRepository: SqlConnectPlatformDashboardRepository(
          gateway: data,
          organizations: platformOrganizationsRepository,
        ),
        platformOrganizationsRepository: platformOrganizationsRepository,
        licensePlansRepository: SqlConnectLicensePlansRepository(
          dataSource: SqlConnectLicensePlansRemoteDataSource(gateway: data),
        ),
        platformUsersRepository: SqlConnectPlatformUsersRepository(
          dataSource: SqlConnectPlatformUsersRemoteDataSource(gateway: data),
          accounts: accounts,
        ),
        orgRepository: SqlConnectOrganizationDashboardRepository(
          gateway: data,
          attendanceCounter: AttendanceDayCounter(
            firestore: firestore,
            now: now,
          ),
        ),
        branchRepository: SqlConnectBranchDashboardRepository(
          gateway: data,
          attendanceCounter: AttendanceDayCounter(
            firestore: firestore,
            now: now,
          ),
        ),
        employeeRepository: employeeRepository,
        branchManagementRepository: SqlConnectBranchManagementRepository(
          branches: SqlConnectBranchesRemoteDataSource(gateway: data),
          members: membersSource,
          functions: callables,
        ),
        organizationMembersRepository: SqlConnectOrganizationMembersRepository(
          dataSource: membersSource,
          accounts: accounts,
          firestore: firestore,
          attachments: attachments,
          directoryProfilesGateway: data,
        ),
        assetsRepository: SqlConnectAssetsRepository(gateway: data),
        attendanceRepository: FirestoreAttendanceRepository(
          functions: callables,
          firestore: firestore,
          now: now,
        ),
        attendanceExceptionsRepository: FirestoreAttendanceExceptionsRepository(
          gateway: data,
          firestore: firestore,
        ),
        locationAlertsRepository: FirestoreLocationAlertsRepository(
          gateway: data,
          firestore: firestore,
        ),
        returnsRepository: returnsRepository,
        leavesRepository: SqlConnectLeavesRepository(gateway: data),
        leavePolicyRepository: SqlConnectLeavePolicyRepository(gateway: data),
        offSiteWorkRepository: SqlConnectOffSiteWorkRepository(
          remote: OffSiteWorkRemoteDataSource(gateway: data),
          attachments: attachmentStorage,
          locationProvider: resolvedLocationProvider,
        ),
        overtimeRepository: SqlConnectOvertimeRepository(gateway: data),
        shiftSwapRepository: SqlConnectShiftSwapRepository(
          ShiftSwapRemoteDataSource(data),
        ),
        reportsRepository: SqlConnectReportsRepository(gateway: data),
        payrollRepository: SqlConnectPayrollRepository(gateway: data),
        employeeWorkforceRepository: workforceRepository,
        settingsRepository: FirestoreSettingsRepository(firestore: firestore),
        attachmentStorage: attachmentStorage,
        sessionResources: [attachments, attachmentStorage, employeeRepository],
        locationTracking: LocationTrackingServices(
          source: const GeolocatorLocationSource(),
          notifier: LocalShiftNotifier(host: localNotifications),
          storage: const SharedPreferencesTrackingStorage(),
          reporter: GatewayLocationAlertReporter(data),
          // The foreground location service is Android's.
          isSupported: isAndroid,
          now: now ?? systemNow,
          // Tracking runs in a background service so it outlives the screen.
          backgroundTracker: isAndroid
              ? BackgroundShiftTracking(
                  channel: FlutterBackgroundTrackerChannel(
                    notifications: localNotifications,
                  ),
                )
              : null,
        ),
        pushNotifications: PushNotificationServices.firebase(
          gateway: data,
          notifications: localNotifications,
          isAndroid: isAndroid,
        ),
      );
    }

    return createMockRepositories(now: now, locationProvider: locationProvider);
  }

  /// Builds the mock bundle with the shared fixtures that the real backend
  /// shares implicitly: one access data source (branches/assignments) and one
  /// organizations data source, so the platform dashboard, organization list
  /// and members/branches repositories always agree.
  ///
  /// [delay] overrides the simulated latency (tests pass [Duration.zero]).
  static BackendRepositories createMockRepositories({
    Duration? delay,
    Now? now,
    AttendanceLocationProvider? locationProvider,
  }) {
    final accessDataSource = MockAccessDataSource();
    final organizationsDataSource = MockPlatformOrganizationsDataSource();
    final leavesDataSource = MockLeavesDataSource(now: now);
    final settingsRepository = MockSettingsRepository(
      delay: delay ?? const Duration(milliseconds: 150),
    );
    final organizationMembersRepository = MockOrganizationMembersRepository(
      accessDataSource: accessDataSource,
    );
    const attachmentStorage = MockAttachmentStorage();
    final offSiteLocationProvider =
        locationProvider ?? const UnavailableAttendanceLocationProvider();

    return BackendRepositories(
      authRepository: delay == null
          ? MockAuthenticationRepository()
          : MockAuthenticationRepository(delay: delay),
      accessRepository: MockAccessRepository(
        dataSource: accessDataSource,
        delay: delay ?? const Duration(milliseconds: 350),
      ),
      platformRepository: MockPlatformDashboardRepository(
        organizationsDataSource: organizationsDataSource,
        delay: delay ?? const Duration(milliseconds: 300),
      ),
      platformOrganizationsRepository: MockPlatformOrganizationsRepository(
        dataSource: organizationsDataSource,
      ),
      licensePlansRepository: MockLicensePlansRepository(),
      platformUsersRepository: MockPlatformUsersRepository(),
      orgRepository: delay == null
          ? MockOrganizationDashboardRepository()
          : MockOrganizationDashboardRepository(delay: delay),
      branchRepository: delay == null
          ? MockBranchDashboardRepository()
          : MockBranchDashboardRepository(delay: delay),
      employeeRepository: delay == null
          ? MockEmployeeHomeRepository(
              branchManagerAttendanceLookup:
                  settingsRepository.branchManagerAttendanceRequired,
            )
          : MockEmployeeHomeRepository(
              delay: delay,
              branchManagerAttendanceLookup:
                  settingsRepository.branchManagerAttendanceRequired,
            ),
      branchManagementRepository: MockBranchManagementRepository(
        accessDataSource: accessDataSource,
      ),
      organizationMembersRepository: organizationMembersRepository,
      assetsRepository: MockAssetsRepository(
        members: organizationMembersRepository,
        isAcknowledgementRequired:
            settingsRepository.employeeAssetAcknowledgementRequired,
        now: now,
      ),
      attendanceRepository: MockAttendanceRepository(),
      attendanceExceptionsRepository: MockAttendanceExceptionsRepository(
        now: now,
      ),
      locationAlertsRepository: MockLocationAlertsRepository(now: now),
      returnsRepository: delay == null
          ? MockReturnsRepository()
          : MockReturnsRepository(delay: delay),
      leavesRepository: MockLeavesRepository(
        leavesDataSource,
        now: now,
        delay: delay ?? const Duration(milliseconds: 140),
      ),
      leavePolicyRepository: MockLeavePolicyRepository(
        delay: delay ?? const Duration(milliseconds: 150),
      ),
      offSiteWorkRepository: MockOffSiteWorkRepository(
        members: organizationMembersRepository,
        attachments: attachmentStorage,
        locationProvider: offSiteLocationProvider,
        now: now,
      ),
      overtimeRepository: MockOvertimeRepository(
        members: organizationMembersRepository,
        now: now,
        delay: delay ?? const Duration(milliseconds: 120),
      ),
      shiftSwapRepository: MockShiftSwapRepository(),
      reportsRepository: delay == null
          ? MockReportsRepository()
          : MockReportsRepository(delay: delay),
      payrollRepository: const MockPayrollRepository(),
      employeeWorkforceRepository: const MockEmployeeWorkforceRepository(),
      settingsRepository: settingsRepository,
      attachmentStorage: attachmentStorage,
      locationTracking: LocationTrackingServices.disabled(now: now),
      pushNotifications: PushNotificationServices.disabled(),
    );
  }
}

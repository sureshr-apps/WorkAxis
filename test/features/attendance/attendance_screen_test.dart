import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/app/theme/app_theme.dart';
import 'package:workaxis/core/widgets/app_button.dart';
import 'package:workaxis/core/widgets/page_breadcrumb.dart';
import 'package:workaxis/features/access/data/mock_access_data_source.dart';
import 'package:workaxis/features/access/data/mock_access_repository.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/access/presentation/controllers/access_controller.dart';
import 'package:workaxis/features/access/presentation/controllers/branch_context_controller.dart';
import 'package:workaxis/features/attendance/data/mock_attendance_exceptions_repository.dart';
import 'package:workaxis/features/attendance/data/mock_attendance_repository.dart';
import 'package:workaxis/features/attendance/domain/models/attendance_entry.dart';
import 'package:workaxis/features/attendance/domain/models/group_attendance_request.dart';
import 'package:workaxis/features/attendance/domain/repositories/attendance_exceptions_repository.dart';
import 'package:workaxis/features/attendance/domain/repositories/attendance_repository.dart';
import 'package:workaxis/features/attendance/presentation/controllers/attendance_controller.dart';
import 'package:workaxis/features/attendance/presentation/screens/attendance_details_screen.dart';
import 'package:workaxis/features/attendance/presentation/screens/attendance_operations_screen.dart';
import 'package:workaxis/features/attendance/presentation/screens/group_attendance_screen.dart';
import 'package:workaxis/features/attendance/presentation/screens/widgets/attendance_card_item.dart';
import 'package:workaxis/features/attendance/presentation/screens/widgets/attendance_table.dart';
import 'package:workaxis/features/authentication/domain/models/account_status.dart';
import 'package:workaxis/features/authentication/domain/models/app_user.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/employee_home/data/mock_employee_home_repository.dart';
import 'package:workaxis/features/employee_home/presentation/controllers/employee_home_controller.dart';
import 'package:workaxis/features/employees/data/mock_organization_members_repository.dart';
import 'package:workaxis/features/employees/domain/models/organization_member.dart';
import 'package:workaxis/features/employees/domain/repositories/organization_members_repository.dart';

import '../../helpers/attendance_router.dart';
import '../../helpers/fixed_clock.dart';

/// Reads delegate to the mock; every write fails, to exercise error surfacing.
class _FailingWritesRepository implements AttendanceRepository {
  _FailingWritesRepository(this._delegate);

  final AttendanceRepository _delegate;

  @override
  Future<List<AttendanceEntry>> getAttendance({
    required UserAccessContext access,
    required DateTime date,
    DateTime? endDate,
    String? activeBranchId,
    String? employeeId,
  }) => _delegate.getAttendance(
    access: access,
    date: date,
    endDate: endDate,
    activeBranchId: activeBranchId,
    employeeId: employeeId,
  );

  @override
  Future<AttendanceEntry> reviewException({
    required UserAccessContext access,
    required String entryId,
    required String activeBranchId,
    required AttendanceReviewDecision decision,
  }) => throw Exception('raw backend failure');

  @override
  Future<List<AttendanceEntry>> markGroupAttendance({
    required UserAccessContext access,
    required GroupAttendanceRequest request,
  }) => throw Exception('raw backend failure');
}

void main() {
  late MockAccessDataSource accessDataSource;
  late MockAccessRepository accessRepository;
  late AccessController accessController;
  late BranchContextController branchContextController;
  late AttendanceController attendanceController;
  late MockOrganizationMembersRepository membersRepository;

  setUp(() {
    accessDataSource = MockAccessDataSource();
    accessRepository = MockAccessRepository(
      dataSource: accessDataSource,
      delay: Duration.zero,
    );
    accessController = AccessController(accessRepository: accessRepository);
    branchContextController = BranchContextController();
    membersRepository = MockOrganizationMembersRepository();
    attendanceController = AttendanceController(
      repository: MockAttendanceRepository(now: fixedNow),
      now: fixedNow,
    );
  });

  tearDown(() {
    accessController.dispose();
    branchContextController.dispose();
    attendanceController.dispose();
  });

  Future<void> pumpAttendanceScreen(
    WidgetTester tester, {
    required UserRole role,
    double width = 1200,
    AttendanceRepository? repository,
    AttendanceExceptionsRepository? exceptionsRepository,
    String userId = 'user-oa-01',
  }) async {
    tester.view.physicalSize = Size(width, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    if (repository != null) {
      attendanceController.dispose();
      attendanceController = AttendanceController(
        repository: repository,
        now: fixedNow,
      );
    }

    await accessController.resolveAccess(
      AppUser(
        id: userId,
        name: 'Jordan Lee',
        username: 'jordan.lee',
        role: role,
        organizationId: 'org-acme',
      ),
    );

    final router = buildAttendanceRouter(role);
    addTearDown(router.dispose);
    final employeeHomeController = EmployeeHomeController(
      repository: MockEmployeeHomeRepository(delay: Duration.zero),
    );
    addTearDown(employeeHomeController.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AccessController>.value(
            value: accessController,
          ),
          ChangeNotifierProvider<BranchContextController>.value(
            value: branchContextController,
          ),
          ChangeNotifierProvider<AttendanceController>.value(
            value: attendanceController,
          ),
          ChangeNotifierProvider<EmployeeHomeController>.value(
            value: employeeHomeController,
          ),
          Provider<OrganizationMembersRepository>.value(
            value: membersRepository,
          ),
          Provider<AttendanceExceptionsRepository>.value(
            value:
                exceptionsRepository ??
                MockAttendanceExceptionsRepository(
                  now: fixedNow,
                  entries: [],
                  corrections: [],
                ),
          ),
        ],
        child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
      ),
    );

    await tester.pumpAndSettle();
  }

  group('AttendanceOperationsScreen Widget Tests', () {
    testWidgets('renders the table and KPI tiles on desktop', (tester) async {
      await pumpAttendanceScreen(tester, role: UserRole.orgAdmin);

      expect(find.text('Organization Attendance'), findsOneWidget);
      expect(find.text('TIME & ATTENDANCE'), findsOneWidget);
      expect(find.text('On time'), findsOneWidget);
      expect(find.text('Late arrivals'), findsOneWidget);
      expect(find.text('Needs review'), findsWidgets);
      expect(find.byType(AttendanceTable), findsOneWidget);

      for (final header in [
        'EMPLOYEE / DATE',
        'BRANCHES',
        'FIRST IN',
        'LAST OUT',
        'SESSIONS',
        'STATUS',
        'REVIEW',
        'DETAILS',
      ]) {
        expect(find.text(header), findsOneWidget);
      }
      expect(find.text('Showing 6 employee/day summaries'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('never renders fabricated fleet / region indicators', (
      tester,
    ) async {
      await pumpAttendanceScreen(tester, role: UserRole.orgAdmin);

      expect(find.textContaining('Platform Fleet'), findsNothing);
      expect(find.text('INDIA'), findsNothing);
    });

    testWidgets('displays date selector with Today and Yesterday chips', (
      tester,
    ) async {
      await pumpAttendanceScreen(tester, role: UserRole.orgAdmin);

      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('Nov 7, 2026'), findsWidgets);
    });

    testWidgets('renders 1-column cards on smartphone without overflow', (
      tester,
    ) async {
      await pumpAttendanceScreen(tester, role: UserRole.orgAdmin, width: 390);

      expect(find.byType(AttendanceCardItem), findsWidgets);
      expect(find.byType(AttendanceTable), findsNothing);
      expect(find.text('View sessions'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders 2-column cards on tablet without overflow', (
      tester,
    ) async {
      await pumpAttendanceScreen(tester, role: UserRole.orgAdmin, width: 768);

      expect(find.byType(AttendanceCardItem), findsWidgets);
      expect(find.byType(AttendanceTable), findsNothing);
      final first = tester.getTopLeft(find.byType(AttendanceCardItem).at(0));
      final second = tester.getTopLeft(find.byType(AttendanceCardItem).at(1));
      expect(second.dx, greaterThan(first.dx));
      expect(tester.takeException(), isNull);
    });

    testWidgets('employee view has no review or group check-in actions', (
      tester,
    ) async {
      await pumpAttendanceScreen(tester, role: UserRole.employee, width: 768);

      expect(find.text('My Attendance'), findsOneWidget);
      expect(find.text('Group Check-In'), findsNothing);
      expect(find.text('Verify'), findsNothing);
    });

    testWidgets('employee view shows the monthly attendance summary', (
      tester,
    ) async {
      await pumpAttendanceScreen(tester, role: UserRole.employee);

      expect(find.text('Attendance Summary'), findsOneWidget);
      expect(find.text('Monthly Performance Index'), findsOneWidget);
      expect(find.text('Needs review'), findsOneWidget);
      // The day KPI cards are replaced by the monthly summary.
      expect(find.text('On time'), findsNothing);
      expect(find.text('Late arrivals'), findsNothing);
      // Already on the attendance page, so no shortcut back to it.
      expect(find.text('View attendance history'), findsNothing);
    });

    testWidgets('managers do not get the personal attendance summary', (
      tester,
    ) async {
      await pumpAttendanceScreen(tester, role: UserRole.orgAdmin);

      expect(find.text('Attendance Summary'), findsNothing);
    });

    testWidgets('surfaces a failed review instead of ignoring it', (
      tester,
    ) async {
      await pumpAttendanceScreen(
        tester,
        role: UserRole.orgAdmin,
        repository: _FailingWritesRepository(
          MockAttendanceRepository(now: fixedNow),
        ),
      );

      await tester.tap(find.text('Alex Chen'));
      await tester.pumpAndSettle();
      expect(find.byType(AttendanceDetailsScreen), findsOneWidget);

      await tester.tap(find.text('Verify session'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Continue'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('This attendance item could not be reviewed.'),
        findsOneWidget,
      );
      expect(find.textContaining('raw backend failure'), findsNothing);
    });

    testWidgets(
      'keeps the group check-in page open and shows why submit failed',
      (tester) async {
        await pumpAttendanceScreen(
          tester,
          role: UserRole.orgAdmin,
          repository: _FailingWritesRepository(
            MockAttendanceRepository(now: fixedNow),
          ),
        );
        await membersRepository.saveMember(
          access: accessController.accessContext!,
          activeBranchId: 'br-01',
          initialPassword: 'Temporary!123',
          member: const OrganizationMember(
            id: '',
            organizationId: 'org-acme',
            fullName: 'Nora Fresh',
            username: 'nora.fresh',
            email: 'nora.fresh@example.com',
            role: UserRole.employee,
            branchIds: ['br-01'],
            status: AccountStatus.active,
          ),
        );

        await tester.tap(find.text('Group Check-In'));
        await tester.pumpAndSettle();
        expect(find.byType(GroupAttendanceScreen), findsOneWidget);

        final confirm = find.byWidgetPredicate(
          (w) => w is AppButton && w.text.startsWith('Confirm Check-In'),
        );
        await tester.tap(confirm);
        await tester.pumpAndSettle();

        expect(find.byType(GroupAttendanceScreen), findsOneWidget);
        expect(
          find.text('Could not record group attendance. Try again.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'details page opens from a record and the breadcrumb returns to the list',
      (tester) async {
        await pumpAttendanceScreen(tester, role: UserRole.orgAdmin);

        await tester.tap(find.text('Sarah Connor'));
        await tester.pumpAndSettle();

        expect(find.byType(AttendanceDetailsScreen), findsOneWidget);
        expect(find.text('Daily summary'), findsOneWidget);
        expect(find.text('Session history'), findsOneWidget);
        expect(find.text('Check-in'), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byType(PageBreadcrumb),
            matching: find.byType(InkWell),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AttendanceDetailsScreen), findsNothing);
        expect(find.byType(AttendanceOperationsScreen), findsOneWidget);
        expect(find.text('Showing 6 employee/day summaries'), findsOneWidget);
      },
    );

    testWidgets('employee opens details under the employee route', (
      tester,
    ) async {
      await pumpAttendanceScreen(
        tester,
        role: UserRole.employee,
        width: 768,
        userId: 'user-emp-01',
      );

      await tester.tap(find.text('View sessions').first);
      await tester.pumpAndSettle();

      expect(find.byType(AttendanceDetailsScreen), findsOneWidget);
      expect(find.text('Check-in'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

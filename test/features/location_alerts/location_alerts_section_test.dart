import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/app/theme/app_theme.dart';
import 'package:workaxis/features/access/data/mock_access_data_source.dart';
import 'package:workaxis/features/access/data/mock_access_repository.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/access/presentation/controllers/access_controller.dart';
import 'package:workaxis/features/access/presentation/controllers/branch_context_controller.dart';
import 'package:workaxis/features/attendance/data/mock_attendance_exceptions_repository.dart';
import 'package:workaxis/features/attendance/data/mock_attendance_repository.dart';
import 'package:workaxis/features/attendance/domain/repositories/attendance_exceptions_repository.dart';
import 'package:workaxis/features/attendance/presentation/attendance_time_format.dart';
import 'package:workaxis/features/attendance/presentation/controllers/attendance_controller.dart';
import 'package:workaxis/features/employee_home/data/mock_employee_home_repository.dart';
import 'package:workaxis/features/employee_home/presentation/controllers/employee_home_controller.dart';
import 'package:workaxis/features/authentication/domain/models/app_user.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/employees/data/mock_organization_members_repository.dart';
import 'package:workaxis/features/employees/domain/repositories/organization_members_repository.dart';
import 'package:workaxis/features/location_alerts/data/mock_location_alerts_repository.dart';
import 'package:workaxis/features/location_alerts/domain/models/location_alert.dart';
import 'package:workaxis/features/location_alerts/domain/repositories/location_alerts_repository.dart';
import 'package:workaxis/features/location_alerts/presentation/widgets/location_alert_tile.dart';
import 'package:workaxis/features/location_alerts/presentation/widgets/location_alerts_section.dart';

import '../../helpers/access_fixtures.dart';
import '../../helpers/attendance_router.dart';
import '../../helpers/fixed_clock.dart';

/// Reviews always fail with a raw error that must never reach the user.
class _FailingReviewRepository extends MockLocationAlertsRepository {
  _FailingReviewRepository() : super(now: fixedNow);

  @override
  Future<LocationAlertReviewResult> reviewAlert({
    required UserAccessContext access,
    required String alertId,
    required LocationAlertDecision decision,
    String? note,
    String? activeBranchId,
  }) => Future<LocationAlertReviewResult>.error(
    Exception('raw backend failure: secret-table'),
  );
}

void main() {
  Finder tileOf(String alertId) =>
      find.byKey(ValueKey('location-alert-$alertId'));

  Finder inTile(String alertId, String text) =>
      find.descendant(of: tileOf(alertId), matching: find.text(text));

  Finder inDialog(String text) =>
      find.descendant(of: find.byType(Dialog), matching: find.text(text));

  group('section', () {
    Future<void> pumpSection(
      WidgetTester tester, {
      LocationAlertsRepository? repository,
      UserAccessContext? access,
      String? branchId,
      double width = 1200,
      VoidCallback? onDecided,
      bool provideRepository = true,
    }) async {
      tester.view.physicalSize = Size(width, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final section = SingleChildScrollView(
        child: LocationAlertsSection(
          access: access ?? orgAdminAccess(),
          activeBranchId: branchId,
          onDecided: onDecided,
          now: fixedNow,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: provideRepository
                ? Provider<LocationAlertsRepository>.value(
                    value:
                        repository ??
                        MockLocationAlertsRepository(now: fixedNow),
                    child: section,
                  )
                : section,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('lists pending alerts with the open one first', (tester) async {
      await pumpSection(tester);

      expect(find.text('Location alerts'), findsOneWidget);
      expect(find.textContaining('7 to review'), findsOneWidget);
      expect(find.byType(LocationAlertTile), findsNWidgets(7));

      expect(inTile('loc-demo-off', 'Sarah Connor'), findsOneWidget);
      expect(inTile('loc-demo-off', 'Still outside'), findsOneWidget);
      expect(inTile('loc-demo-off', 'Location switched off'), findsOneWidget);
      expect(
        inTile('loc-demo-off', 'Outside for 35 min so far'),
        findsOneWidget,
      );

      expect(inTile('loc-demo-outside', 'Alex Chen'), findsOneWidget);
      expect(inTile('loc-demo-outside', 'Outside the branch'), findsOneWidget);
      expect(inTile('loc-demo-outside', '40 min'), findsOneWidget);
      expect(inTile('loc-demo-outside', 'Needs review'), findsOneWidget);

      // Org Admins also see a Branch Manager's own alert, labelled as such.
      expect(
        inTile('loc-demo-manager', 'Branch Manager (Branch Manager)'),
        findsOneWidget,
      );

      final off = tester.getTopLeft(tileOf('loc-demo-off'));
      final outside = tester.getTopLeft(tileOf('loc-demo-outside'));
      expect(off.dy, lessThanOrEqualTo(outside.dy));
      expect(tester.takeException(), isNull);
    });

    testWidgets('gap alerts read Tracking interrupted, phone and wide', (
      tester,
    ) async {
      for (final width in [390.0, 1200.0]) {
        await pumpSection(tester, width: width);
        final base = fixedNow();
        final openSince = AttendanceTimeFormat.time(
          base.subtract(const Duration(minutes: 25)),
        );
        final closedFrom = base.subtract(const Duration(hours: 2));
        final from = AttendanceTimeFormat.time(closedFrom);
        final to = AttendanceTimeFormat.time(
          closedFrom.add(const Duration(minutes: 55)),
        );

        expect(
          inTile('loc-demo-gap-open', 'Tracking interrupted'),
          findsOneWidget,
        );
        expect(inTile('loc-demo-gap-open', 'No signal'), findsOneWidget);
        expect(
          inTile(
            'loc-demo-gap-open',
            'No signal from the phone since $openSince (it may be offline)',
          ),
          findsOneWidget,
        );
        expect(
          inTile('loc-demo-gap-open', 'Silent for 25 min so far'),
          findsOneWidget,
        );
        expect(
          inTile(
            'loc-demo-gap-counted',
            'Tracking was off from $from to $to '
                '(phone off, app closed or killed)',
          ),
          findsOneWidget,
        );
        expect(inTile('loc-demo-gap-counted', '55 min'), findsOneWidget);
        expect(
          inTile(
            'loc-demo-gap-counted',
            'Not counted (organization does not count interruptions)',
          ),
          findsNothing,
        );
        expect(
          inTile(
            'loc-demo-gap-uncounted',
            'Not counted (organization does not count interruptions)',
          ),
          findsOneWidget,
        );
        expect(
          inTile('loc-demo-mocked', 'Fake location detected'),
          findsOneWidget,
        );
        // The same actions as outside alerts, including for an open gap.
        expect(inTile('loc-demo-gap-open', 'Authorize'), findsOneWidget);
        expect(
          inTile('loc-demo-gap-open', 'Confirm unauthorized'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('authorizing an open gap alert needs a note', (tester) async {
      await pumpSection(tester);

      await tester.tap(inTile('loc-demo-gap-open', 'Authorize'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text('Authorize'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        inDialog('Add a note explaining why this period is authorized.'),
        findsOneWidget,
      );

      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        'Flat battery',
      );
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text('Authorize'),
        ),
      );
      await tester.pumpAndSettle();

      expect(tileOf('loc-demo-gap-open'), findsNothing);
      expect(find.textContaining('6 to review'), findsOneWidget);
    });
    testWidgets('Branch Manager never sees manager alerts', (tester) async {
      await pumpSection(
        tester,
        access: branchManagerAccess(),
        branchId: 'br-01',
      );

      expect(find.byType(LocationAlertTile), findsNWidgets(6));
      expect(tileOf('loc-demo-manager'), findsNothing);
    });

    testWidgets('uses two columns on a wide card', (tester) async {
      await pumpSection(tester, width: 1400);

      final first = tester.getTopLeft(tileOf('loc-demo-gap-open'));
      final second = tester.getTopLeft(tileOf('loc-demo-off'));
      expect(second.dx, greaterThan(first.dx));
      expect(second.dy, first.dy);
      expect(tester.takeException(), isNull);
    });

    testWidgets('stacks the alerts on a phone without overflow', (
      tester,
    ) async {
      await pumpSection(tester, width: 390);

      final first = tester.getTopLeft(tileOf('loc-demo-off'));
      final second = tester.getTopLeft(tileOf('loc-demo-outside'));
      expect(second.dx, first.dx);
      expect(second.dy, greaterThan(first.dy));
      expect(inTile('loc-demo-outside', 'Authorize'), findsOneWidget);
      expect(
        inTile('loc-demo-outside', 'Confirm unauthorized'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('authorizing requires a note and then moves the alert', (
      tester,
    ) async {
      var decided = 0;
      await pumpSection(tester, onDecided: () => decided++);

      await tester.tap(inTile('loc-demo-outside', 'Authorize'));
      await tester.pumpAndSettle();
      expect(find.text('Authorize this period?'), findsOneWidget);

      await tester.tap(inDialog('Authorize'));
      await tester.pumpAndSettle();
      expect(
        find.text('Add a note explaining why this period is authorized.'),
        findsOneWidget,
      );
      expect(find.byType(Dialog), findsOneWidget);
      expect(decided, 0);

      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        '  Bank errand  ',
      );
      await tester.tap(inDialog('Authorize'));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsNothing);
      expect(find.text('Period authorized.'), findsOneWidget);
      expect(decided, 1);
      expect(tileOf('loc-demo-outside'), findsNothing);
      expect(find.textContaining('6 to review'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('location-alerts-show-reviewed')),
      );
      await tester.pumpAndSettle();
      expect(inTile('loc-demo-outside', 'Authorized'), findsOneWidget);
      expect(inTile('loc-demo-outside', '“Bank errand”'), findsOneWidget);
      expect(
        find.descendant(
          of: tileOf('loc-demo-outside'),
          matching: find.textContaining('Jordan Lee ·'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('confirming unauthorized asks first and then records it', (
      tester,
    ) async {
      var decided = 0;
      await pumpSection(tester, onDecided: () => decided++);

      await tester.tap(inTile('loc-demo-off', 'Confirm unauthorized'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm as unauthorized?'), findsOneWidget);

      await tester.tap(inDialog('Cancel'));
      await tester.pumpAndSettle();
      expect(decided, 0);
      expect(tileOf('loc-demo-off'), findsOneWidget);

      await tester.tap(inTile('loc-demo-off', 'Confirm unauthorized'));
      await tester.pumpAndSettle();
      await tester.tap(inDialog('Confirm unauthorized'));
      await tester.pumpAndSettle();

      expect(find.text('Period confirmed as unauthorized.'), findsOneWidget);
      expect(decided, 1);
      expect(tileOf('loc-demo-off'), findsNothing);
    });

    testWidgets('reviewed alerts show who decided, when and the note', (
      tester,
    ) async {
      await pumpSection(tester);

      expect(tileOf('loc-demo-authorized'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('location-alerts-show-reviewed')),
      );
      await tester.pumpAndSettle();

      expect(inTile('loc-demo-authorized', 'Mina Patel'), findsOneWidget);
      expect(inTile('loc-demo-authorized', 'Authorized'), findsOneWidget);
      expect(
        find.descendant(
          of: tileOf('loc-demo-authorized'),
          matching: find.textContaining('Branch Manager ·'),
        ),
        findsOneWidget,
      );
      expect(
        inTile(
          'loc-demo-authorized',
          '“Bank errand approved by the shift lead”',
        ),
        findsOneWidget,
      );
      // An authorized period can be put back as unauthorized.
      expect(
        inTile('loc-demo-authorized', 'Mark unauthorized'),
        findsOneWidget,
      );
      expect(inTile('loc-demo-authorized', 'Authorize'), findsNothing);
    });

    testWidgets('a failed review keeps the dialog open with a safe message', (
      tester,
    ) async {
      await pumpSection(tester, repository: _FailingReviewRepository());

      await tester.tap(inTile('loc-demo-outside', 'Confirm unauthorized'));
      await tester.pumpAndSettle();
      await tester.tap(inDialog('Confirm unauthorized'));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);
      expect(
        find.text('This alert could not be reviewed. Try again.'),
        findsOneWidget,
      );
      expect(find.textContaining('secret-table'), findsNothing);
      expect(tileOf('loc-demo-outside'), findsOneWidget);
    });

    testWidgets('follows the active branch', (tester) async {
      final repository = MockLocationAlertsRepository(now: fixedNow);
      await pumpSection(
        tester,
        repository: repository,
        access: branchManagerAccess(),
        branchId: 'br-01',
      );
      expect(find.byType(LocationAlertTile), findsNWidgets(6));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Provider<LocationAlertsRepository>.value(
              value: repository,
              child: SingleChildScrollView(
                child: LocationAlertsSection(
                  access: branchManagerAccess(activeBranchId: 'br-02'),
                  activeBranchId: 'br-02',
                  now: fixedNow,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LocationAlertTile), findsNothing);
      expect(find.text('No alerts waiting for review.'), findsOneWidget);
    });

    testWidgets('shows a safe error with retry when loading fails', (
      tester,
    ) async {
      await pumpSection(tester, access: branchManagerAccess(), branchId: null);

      expect(
        find.text('You do not have permission to perform this action.'),
        findsOneWidget,
      );
      expect(find.byType(LocationAlertTile), findsNothing);
    });

    testWidgets('shows an empty state when nothing needs review', (
      tester,
    ) async {
      await pumpSection(
        tester,
        repository: MockLocationAlertsRepository(now: fixedNow, alerts: []),
      );
      expect(find.text('No alerts waiting for review.'), findsOneWidget);
    });

    testWidgets('renders nothing without a repository', (tester) async {
      await pumpSection(tester, provideRepository: false);
      expect(find.text('Location alerts'), findsNothing);
    });
  });

  group('attendance screen', () {
    late AccessController accessController;
    late BranchContextController branchController;
    late AttendanceController attendanceController;

    setUp(() {
      accessController = AccessController(
        accessRepository: MockAccessRepository(
          dataSource: MockAccessDataSource(),
          delay: Duration.zero,
        ),
      );
      branchController = BranchContextController();
      attendanceController = AttendanceController(
        repository: MockAttendanceRepository(now: fixedNow),
        now: fixedNow,
      );
    });

    tearDown(() {
      accessController.dispose();
      branchController.dispose();
      attendanceController.dispose();
    });

    Future<void> pumpScreen(
      WidgetTester tester, {
      required UserRole role,
      required String userId,
      String? branchId,
      double width = 1200,
    }) async {
      tester.view.physicalSize = Size(width, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await accessController.resolveAccess(
        AppUser(
          id: userId,
          name: 'Reviewer',
          username: userId,
          role: role,
          organizationId: 'org-acme',
        ),
      );
      final access = accessController.accessContext!;
      branchController.initFromAccessContext(access);
      if (branchId != null) {
        branchController.selectBranch(
          access.assignedBranches.firstWhere((b) => b.id == branchId),
        );
      }
      final router = buildAttendanceRouter(role);
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AccessController>.value(
              value: accessController,
            ),
            ChangeNotifierProvider<BranchContextController>.value(
              value: branchController,
            ),
            ChangeNotifierProvider<AttendanceController>.value(
              value: attendanceController,
            ),
            ChangeNotifierProvider<EmployeeHomeController>(
              create: (_) => EmployeeHomeController(
                repository: MockEmployeeHomeRepository(delay: Duration.zero),
              ),
            ),
            Provider<OrganizationMembersRepository>.value(
              value: MockOrganizationMembersRepository(),
            ),
            Provider<AttendanceExceptionsRepository>.value(
              value: MockAttendanceExceptionsRepository(now: fixedNow),
            ),
            Provider<LocationAlertsRepository>.value(
              value: MockLocationAlertsRepository(now: fixedNow),
            ),
          ],
          child: MaterialApp.router(
            theme: AppTheme.light,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('Org Admin sees the section next to the exceptions', (
      tester,
    ) async {
      await pumpScreen(tester, role: UserRole.orgAdmin, userId: 'user-oa-01');

      expect(find.text('Exceptions to review'), findsOneWidget);
      expect(find.text('Location alerts'), findsOneWidget);
      expect(find.byType(LocationAlertTile), findsNWidgets(7));
    });

    testWidgets('Branch Manager sees employee alerts of the active branch', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        role: UserRole.branchManager,
        userId: 'user-bm-multi-01',
        branchId: 'br-01',
      );

      expect(find.text('Location alerts'), findsOneWidget);
      expect(find.byType(LocationAlertTile), findsNWidgets(6));
    });

    testWidgets('Branch Manager without an active branch has no section', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        role: UserRole.branchManager,
        userId: 'user-bm-multi-01',
      );
      expect(find.text('Location alerts'), findsNothing);
    });

    testWidgets('employees never see location alerts', (tester) async {
      await pumpScreen(
        tester,
        role: UserRole.employee,
        userId: 'user-emp-01',
        width: 768,
      );
      expect(find.text('Location alerts'), findsNothing);
      expect(find.byType(LocationAlertTile), findsNothing);
    });
  });
}

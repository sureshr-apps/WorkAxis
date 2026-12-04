import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/app/theme/app_theme.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/access/presentation/controllers/access_controller.dart';
import 'package:workaxis/features/access/presentation/controllers/branch_context_controller.dart';
import 'package:workaxis/features/attendance/domain/models/attendance_entry.dart';
import 'package:workaxis/features/attendance/presentation/attendance_presentation.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/off_site_work/domain/models/off_site_work_assignment.dart';
import 'package:workaxis/features/off_site_work/domain/repositories/off_site_work_repository.dart';
import 'package:workaxis/features/off_site_work/presentation/controllers/off_site_work_controller.dart';
import 'package:workaxis/features/off_site_work/presentation/screens/off_site_work_details_screen.dart';
import 'package:workaxis/features/off_site_work/presentation/widgets/off_site_work_on_site_finish.dart';

import '../../contracts/acme_scenario.dart';
import '../../helpers/session_fakes.dart';

class _FixedRepository implements OffSiteWorkRepository {
  _FixedRepository(this.assignment);

  final OffSiteWorkAssignment assignment;

  @override
  Future<OffSiteWorkAssignment> getAssignment({
    required UserAccessContext access,
    required String assignmentId,
    String? activeBranchId,
  }) async => assignment;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

OffSiteWorkAssignment _assignment({
  required OffSiteWorkStatus status,
  bool finish = false,
  double? hours,
}) => OffSiteWorkAssignment(
  id: 'a1',
  organizationId: 'org-acme',
  branchId: 'br-01',
  branchName: 'Downtown Flagship',
  employeeMemberId: 'user-emp-01',
  employeeUid: 'user-emp-01',
  employeeName: 'Sarah Connor',
  assignedByUid: 'user-bm-multi-01',
  assignedByName: 'Marcus Chen',
  title: 'Bank deposit',
  destination: '12.9, 77.5',
  status: status,
  createdAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1),
  finishWithoutReturn: finish,
  attendanceEntryId: hours == null ? null : 'offsite_a1',
  countedHours: hours,
);

Future<void> _pumpDetails(
  WidgetTester tester,
  OffSiteWorkAssignment assignment, {
  UserRole role = UserRole.employee,
}) async {
  tester.view.physicalSize = const Size(900, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final access = role == UserRole.employee
      ? employeeAccess()
      : orgAdminAccess();
  final accessController = AccessController(
    accessRepository: FakeAccessRepository((_) => access),
  );
  await accessController.resolveAccess(access.user);
  final branchController = BranchContextController();
  final offSite = OffSiteWorkController(
    repository: _FixedRepository(assignment),
  );
  addTearDown(() {
    accessController.dispose();
    branchController.dispose();
    offSite.dispose();
  });
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AccessController>.value(value: accessController),
        ChangeNotifierProvider<BranchContextController>.value(
          value: branchController,
        ),
        ChangeNotifierProvider<OffSiteWorkController>.value(value: offSite),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: const OffSiteWorkDetailsScreen(
          assignmentId: 'a1',
          listRoute: '/off-site-work',
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('employee details', () {
    testWidgets('flagged, assigned: indicator and check-out helper', (
      tester,
    ) async {
      await _pumpDetails(
        tester,
        _assignment(status: OffSiteWorkStatus.assigned, finish: true),
      );
      expect(
        find.text('Finishes on site · counts as working hours'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Check out at your workplace'),
        findsOneWidget,
      );
      expect(find.text('Start assignment'), findsOneWidget);
    });

    testWidgets('unflagged, assigned: no indicator or helper', (tester) async {
      await _pumpDetails(
        tester,
        _assignment(status: OffSiteWorkStatus.assigned),
      );
      expect(find.textContaining('Finishes on site'), findsNothing);
      expect(find.textContaining('Check out at your workplace'), findsNothing);
    });

    testWidgets('flagged, completed: no return action, hours pending', (
      tester,
    ) async {
      await _pumpDetails(
        tester,
        _assignment(status: OffSiteWorkStatus.completed, finish: true),
      );
      expect(find.text('Returned to branch'), findsNothing);
      expect(find.text('Adding the hours to your attendance…'), findsOneWidget);
    });

    testWidgets('flagged, completed with hours: shows counted hours', (
      tester,
    ) async {
      await _pumpDetails(
        tester,
        _assignment(
          status: OffSiteWorkStatus.unableToComplete,
          finish: true,
          hours: 2.5,
        ),
      );
      expect(find.text('Returned to branch'), findsNothing);
      expect(find.text('Added 2.5 h to your attendance.'), findsOneWidget);
    });

    testWidgets('unflagged, completed: still offers the return action', (
      tester,
    ) async {
      await _pumpDetails(
        tester,
        _assignment(status: OffSiteWorkStatus.completed),
      );
      expect(find.text('Returned to branch'), findsOneWidget);
      expect(find.textContaining('attendance'), findsOneWidget);
    });
  });

  testWidgets('manager sees the indicator and counted hours', (tester) async {
    await _pumpDetails(
      tester,
      _assignment(
        status: OffSiteWorkStatus.completed,
        finish: true,
        hours: 1.25,
      ),
      role: UserRole.orgAdmin,
    );
    expect(
      find.text('Finishes on site · counts as working hours'),
      findsOneWidget,
    );
    expect(find.text('Added 1.25 h to attendance.'), findsOneWidget);
  });

  testWidgets('create switch is off by default and toggles', (tester) async {
    var value = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => FinishOnSiteSwitch(
              value: value,
              onChanged: (next) => setState(() => value = next),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Employee finishes on site'), findsOneWidget);
    expect(find.textContaining('no return to the branch'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(value, isTrue);
  });

  group('attendance source label', () {
    AttendanceEntry entry({String? source, bool kiosk = false}) =>
        AttendanceEntry(
          id: 'e1',
          organizationId: 'org-acme',
          branchId: 'br-01',
          employeeId: 'user-emp-01',
          employeeName: 'Sarah Connor',
          workDate: DateTime(2026, 12, 1),
          status: AttendanceStatus.present,
          reviewStatus: AttendanceReviewStatus.none,
          kioskEntry: kiosk,
          source: source,
        );

    test('off-site work source is labelled', () {
      expect(entry(source: 'off-site-work').sourceLabel, 'Off-site work');
    });

    test('other sources keep the kiosk / mobile label', () {
      expect(entry(source: 'employee-app').sourceLabel, 'Mobile');
      expect(entry().sourceLabel, 'Mobile');
      expect(entry(kiosk: true).sourceLabel, 'Kiosk');
    });
  });
}

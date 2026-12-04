import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/app/theme/app_theme.dart';
import 'package:workaxis/features/access/data/mock_access_data_source.dart';
import 'package:workaxis/features/access/data/mock_access_repository.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/access/presentation/controllers/access_controller.dart';
import 'package:workaxis/features/attendance/data/mock_attendance_exceptions_repository.dart';
import 'package:workaxis/features/attendance/domain/models/attendance_entry.dart';
import 'package:workaxis/features/attendance/domain/models/checkout_correction.dart';
import 'package:workaxis/features/attendance/presentation/correction_overtime_estimate.dart';
import 'package:workaxis/features/attendance/presentation/screens/widgets/correction_overtime_section.dart';
import 'package:workaxis/features/attendance/presentation/screens/widgets/correction_review_tile.dart';
import 'package:workaxis/features/attendance/presentation/screens/widgets/exception_review_dialogs.dart';
import 'package:workaxis/features/authentication/domain/models/app_user.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';

import '../../helpers/fixed_clock.dart';

final _day = DateTime(2026, 11, 6);

DateTime _at(int hour, [int minute = 0]) =>
    DateTime(_day.year, _day.month, _day.day, hour, minute);

/// Checked in at 9:00, asks for 19:30 on an 8h schedule: about 2.5h of
/// overtime.
CheckoutCorrection _correction({
  DateTime? checkInAt,
  double? scheduledHours = 8,
  DateTime? requestedCheckOutAt,
  String entryId = 'att-closed',
}) => CheckoutCorrection(
  id: 'corr-1',
  entryId: entryId,
  organizationId: 'org-acme',
  branchId: 'br-01',
  employeeId: 'user-emp-01',
  employeeName: 'Sarah Connor',
  workDate: _day,
  checkInAt: checkInAt ?? _at(9),
  scheduledHours: scheduledHours,
  requestedCheckOutAt: requestedCheckOutAt ?? _at(19, 30),
  reason: 'Left at 7:30 PM after the stock count.',
  status: CorrectionStatus.pending,
);

void main() {
  group('CorrectionOvertimeEstimate', () {
    test('is the requested time worked beyond the schedule', () {
      expect(_correction().estimatedOvertimeHours, 2.5);
      expect(
        _correction(requestedCheckOutAt: _at(18, 20)).estimatedOvertimeHours,
        1.33,
      );
    });

    test('is hidden when an input is missing or nothing is beyond', () {
      expect(_correction(scheduledHours: null).estimatedOvertimeHours, isNull);
      expect(
        _correction(requestedCheckOutAt: _at(17)).estimatedOvertimeHours,
        isNull,
      );
      expect(
        _correction(requestedCheckOutAt: _at(16)).estimatedOvertimeHours,
        isNull,
      );
      expect(
        _correction(requestedCheckOutAt: _at(8)).estimatedOvertimeHours,
        isNull,
      );
    });
  });

  group('correction approve dialog', () {
    late CorrectionReviewInput? received;

    setUp(() => received = null);

    Future<void> openDialog(
      WidgetTester tester,
      CheckoutCorrection correction, {
      CorrectionDecision decision = CorrectionDecision.approve,
      double width = 1200,
    }) async {
      tester.view.physicalSize = Size(width, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => confirmCorrectionDecision(
                  context,
                  correction: correction,
                  decision: decision,
                  onConfirm: (input) async {
                    received = input;
                    return true;
                  },
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    Finder inDialog(String text) =>
        find.descendant(of: find.byType(Dialog), matching: find.text(text));

    Finder hoursField() => find.descendant(
      of: find.byType(CorrectionOvertimeSection),
      matching: find.byType(TextField),
    );

    testWidgets('approves overtime with edited hours in the same step', (
      tester,
    ) async {
      await openDialog(tester, _correction());

      expect(inDialog('Overtime'), findsOneWidget);
      expect(
        find.textContaining('Estimated about 2.5h beyond the 8h schedule'),
        findsOneWidget,
      );
      expect(find.textContaining('This is an estimate'), findsOneWidget);
      expect(hoursField(), findsNothing);

      await tester.tap(find.text('Approve overtime'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(hoursField()).controller!.text, '2.5');

      await tester.enterText(hoursField(), '1.75');
      await tester.tap(inDialog('Approve'));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsNothing);
      expect(received!.overtimeDecision, OvertimeDecision.approve);
      expect(received!.approvedOvertimeHours, 1.75);
    });

    testWidgets('approves the estimate when the hours are left as they are', (
      tester,
    ) async {
      await openDialog(tester, _correction());

      await tester.tap(find.text('Approve overtime'));
      await tester.pumpAndSettle();
      await tester.tap(inDialog('Approve'));
      await tester.pumpAndSettle();

      expect(received!.overtimeDecision, OvertimeDecision.approve);
      expect(received!.approvedOvertimeHours, 2.5);
    });

    testWidgets('invalid hours keep the dialog open', (tester) async {
      await openDialog(tester, _correction());

      await tester.tap(find.text('Approve overtime'));
      await tester.pumpAndSettle();
      await tester.enterText(hoursField(), '0');
      await tester.pump();
      expect(
        find.text('Approve more than 0 hours, or reject instead.'),
        findsWidgets,
      );

      await tester.tap(inDialog('Approve'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(received, isNull);

      await tester.enterText(hoursField(), '1.234');
      await tester.tap(inDialog('Approve'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(received, isNull);
    });

    testWidgets('rejects overtime while approving the correction', (
      tester,
    ) async {
      await openDialog(tester, _correction());

      await tester.tap(find.text('Reject overtime'));
      await tester.pumpAndSettle();
      expect(
        find.text('No overtime will be paid for this session.'),
        findsOneWidget,
      );
      await tester.tap(inDialog('Approve'));
      await tester.pumpAndSettle();

      expect(received!.overtimeDecision, OvertimeDecision.reject);
      expect(received!.approvedOvertimeHours, isNull);
    });

    testWidgets('decides overtime later by default', (tester) async {
      await openDialog(tester, _correction());

      expect(find.textContaining('The overtime stays pending'), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        'Checked with the shift lead',
      );
      await tester.tap(inDialog('Approve'));
      await tester.pumpAndSettle();

      expect(received!.note, 'Checked with the shift lead');
      expect(received!.overtimeDecision, isNull);
      expect(received!.approvedOvertimeHours, isNull);
    });

    testWidgets('a later choice wins over an earlier one', (tester) async {
      await openDialog(tester, _correction());

      await tester.tap(find.text('Approve overtime'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Decide later'));
      await tester.pumpAndSettle();
      expect(hoursField(), findsNothing);
      await tester.tap(inDialog('Approve'));
      await tester.pumpAndSettle();

      expect(received!.overtimeDecision, isNull);
    });

    testWidgets('hides the overtime section when it cannot be estimated', (
      tester,
    ) async {
      await openDialog(tester, _correction(scheduledHours: null));

      expect(find.byType(CorrectionOvertimeSection), findsNothing);
      expect(find.text('Approve overtime'), findsNothing);
      await tester.tap(inDialog('Approve'));
      await tester.pumpAndSettle();
      expect(received!.overtimeDecision, isNull);
    });

    testWidgets('hides the overtime section when nothing is beyond', (
      tester,
    ) async {
      await openDialog(tester, _correction(requestedCheckOutAt: _at(16)));
      expect(find.byType(CorrectionOvertimeSection), findsNothing);
    });

    testWidgets('rejecting a correction never offers overtime', (tester) async {
      await openDialog(
        tester,
        _correction(),
        decision: CorrectionDecision.reject,
      );

      expect(find.byType(CorrectionOvertimeSection), findsNothing);
      await tester.tap(inDialog('Reject'));
      await tester.pumpAndSettle();
      expect(received!.overtimeDecision, isNull);
    });

    testWidgets('fits a phone dialog without overflow', (tester) async {
      await openDialog(tester, _correction(), width: 360);

      await tester.tap(find.text('Approve overtime'));
      await tester.pumpAndSettle();
      expect(hoursField(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('the correction tile shows the overtime estimate', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: CorrectionReviewTile(
            correction: _correction(),
            onApprove: () {},
            onReject: () {},
          ),
        ),
      ),
    );

    expect(find.text('Missing check-out'), findsOneWidget);
    expect(find.text('None recorded'), findsOneWidget);
    expect(find.text('About 2.5h (estimate)'), findsOneWidget);
  });

  group('mock correction review with overtime', () {
    late AccessController accessController;
    late UserAccessContext access;

    setUp(() async {
      accessController = AccessController(
        accessRepository: MockAccessRepository(
          dataSource: MockAccessDataSource(),
          delay: Duration.zero,
        ),
      );
      await accessController.resolveAccess(
        AppUser(
          id: 'user-oa-01',
          name: 'Reviewer',
          username: 'user-oa-01',
          role: UserRole.orgAdmin,
          organizationId: 'org-acme',
        ),
      );
      access = accessController.accessContext!;
    });

    tearDown(() => accessController.dispose());

    MockAttendanceExceptionsRepository repository() =>
        MockAttendanceExceptionsRepository(
          now: fixedNow,
          entries: [
            AttendanceEntry(
              id: 'att-closed',
              organizationId: 'org-acme',
              branchId: 'br-01',
              employeeId: 'user-emp-01',
              employeeName: 'Sarah Connor',
              workDate: _day,
              status: AttendanceStatus.incomplete,
              reviewStatus: AttendanceReviewStatus.needsReview,
              checkInAt: _at(9),
              scheduledHours: 8,
              checkoutStatus: CheckoutStatus.missing,
              sessionClosedAt: _at(23),
              potentialOvertimeHours: 2,
              overtimeStatus: OvertimeStatus.pending,
              correctionStatus: CorrectionStatus.pending,
              correctionId: 'corr-1',
            ),
          ],
          corrections: [_correction()],
        );

    test('approving overtime with the correction decides it', () async {
      final repo = repository();
      await repo.reviewCorrection(
        access: access,
        correctionId: 'corr-1',
        decision: CorrectionDecision.approve,
        overtimeDecision: OvertimeDecision.approve,
        approvedOvertimeHours: 5,
      );

      expect(await repo.getPendingCorrections(access: access), isEmpty);
      expect(await repo.getPendingOvertime(access: access), isEmpty);
    });

    test('deciding later leaves the overtime pending', () async {
      final repo = repository();
      await repo.reviewCorrection(
        access: access,
        correctionId: 'corr-1',
        decision: CorrectionDecision.approve,
      );

      final pending = await repo.getPendingOvertime(access: access);
      final entry = pending.single;
      expect(entry.overtimeStatus, OvertimeStatus.pending);
      expect(entry.checkoutStatus, CheckoutStatus.corrected);
      expect(entry.status, AttendanceStatus.present);
      expect(entry.reviewStatus, AttendanceReviewStatus.verified);
      expect(entry.correctionStatus, CorrectionStatus.approved);
    });

    test('rejecting the correction never decides overtime', () async {
      final repo = repository();
      await repo.reviewCorrection(
        access: access,
        correctionId: 'corr-1',
        decision: CorrectionDecision.reject,
        overtimeDecision: OvertimeDecision.reject,
      );

      final entry = (await repo.getPendingOvertime(access: access)).single;
      expect(entry.overtimeStatus, OvertimeStatus.pending);
      expect(entry.checkoutStatus, CheckoutStatus.missing);
      expect(entry.correctionStatus, CorrectionStatus.rejected);
    });
  });
}

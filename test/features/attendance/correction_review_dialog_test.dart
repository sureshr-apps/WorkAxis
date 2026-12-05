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
import 'package:workaxis/features/attendance/presentation/screens/widgets/correction_review_tile.dart';
import 'package:workaxis/features/attendance/presentation/screens/widgets/exception_review_dialogs.dart';
import 'package:workaxis/features/authentication/domain/models/app_user.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';

import '../../helpers/fixed_clock.dart';

final _day = DateTime(2026, 11, 6);

DateTime _at(int hour, [int minute = 0]) =>
    DateTime(_day.year, _day.month, _day.day, hour, minute);

CheckoutCorrection _correction() => CheckoutCorrection(
  id: 'corr-1',
  entryId: 'att-closed',
  organizationId: 'org-acme',
  branchId: 'br-01',
  employeeId: 'user-emp-01',
  employeeName: 'Sarah Connor',
  workDate: _day,
  checkInAt: _at(9),
  scheduledHours: 8,
  requestedCheckOutAt: _at(19, 30),
  reason: 'Left at 7:30 PM after the stock count.',
  status: CorrectionStatus.pending,
);

void main() {
  group('correction decision dialog', () {
    String? receivedNote;

    setUp(() => receivedNote = null);

    Future<void> openDialog(
      WidgetTester tester, {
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
                  correction: _correction(),
                  decision: decision,
                  onConfirm: (note) async {
                    receivedNote = note;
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

    testWidgets('approving sends the note and offers no overtime choice', (
      tester,
    ) async {
      await openDialog(tester);

      expect(find.text('Approve overtime'), findsNothing);
      expect(find.text('Decide later'), findsNothing);
      expect(
        find.textContaining('Overtime follows the accepted overtime requests'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), 'Confirmed');
      await tester.tap(inDialog('Approve'));
      await tester.pumpAndSettle();

      expect(receivedNote, 'Confirmed');
    });

    testWidgets('rejecting sends an empty note by default', (tester) async {
      await openDialog(tester, decision: CorrectionDecision.reject);

      await tester.tap(inDialog('Reject'));
      await tester.pumpAndSettle();

      expect(receivedNote, '');
    });

    testWidgets('fits a phone dialog without overflow', (tester) async {
      await openDialog(tester, width: 360);

      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('the correction tile no longer estimates overtime', (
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

    expect(find.text('Requested check-out'), findsOneWidget);
    expect(find.text('Overtime'), findsNothing);
  });

  group('mock correction review', () {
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
              correctionStatus: CorrectionStatus.pending,
              correctionId: 'corr-1',
            ),
          ],
          corrections: [_correction()],
        );

    test('approving a correction clears it from the queue', () async {
      final repo = repository();
      await repo.reviewCorrection(
        access: access,
        correctionId: 'corr-1',
        decision: CorrectionDecision.approve,
      );

      expect(await repo.getPendingCorrections(access: access), isEmpty);
    });

    test('rejecting a correction clears it from the queue', () async {
      final repo = repository();
      await repo.reviewCorrection(
        access: access,
        correctionId: 'corr-1',
        decision: CorrectionDecision.reject,
      );

      expect(await repo.getPendingCorrections(access: access), isEmpty);
    });
  });
}

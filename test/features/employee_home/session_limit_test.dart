import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/app/theme/app_theme.dart';
import 'package:workaxis/core/errors/app_exceptions.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/access/presentation/controllers/access_controller.dart';
import 'package:workaxis/features/access/presentation/controllers/branch_context_controller.dart';
import 'package:workaxis/features/attendance/data/mock_attendance_exceptions_repository.dart';
import 'package:workaxis/features/attendance/domain/models/attendance_entry.dart'
    as att;
import 'package:workaxis/features/attendance/domain/repositories/attendance_exceptions_repository.dart';
import 'package:workaxis/features/attendance/domain/services/checkout_stage.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_attendance_policy.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_attendance_state.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_home_summary.dart';
import 'package:workaxis/features/employee_home/domain/repositories/employee_home_repository.dart';
import 'package:workaxis/features/employee_home/domain/validators/checkout_correction_validator.dart';
import 'package:workaxis/features/employee_home/presentation/controllers/employee_home_controller.dart';
import 'package:workaxis/features/employee_home/presentation/formatting/business_time_text.dart';
import 'package:workaxis/features/employee_home/presentation/models/checkout_notice.dart';
import 'package:workaxis/features/employee_home/presentation/screens/employee_home_screen.dart';

import '../../helpers/access_controller_fixture.dart';
import '../../helpers/fallback_maps.dart';
import '../../helpers/fixed_clock.dart';

/// Day shift 09:00–18:00 IST on Nov 6 (UTC 03:30–12:30), still open at
/// [testNow] (Nov 7, 10:30 IST). The 16-hour limit passed at 01:00 IST on
/// Nov 7 unless [expiresAt] says otherwise.
att.AttendanceEntry _openSession({
  DateTime? expiresAt,
  att.CheckoutStatus checkoutStatus = att.CheckoutStatus.none,
}) => att.AttendanceEntry(
  id: 'open-day',
  organizationId: 'org-acme',
  branchId: 'br-01',
  employeeId: 'user-emp-01',
  employeeName: 'Sarah Connor',
  workDate: DateTime(2026, 11, 6),
  status: att.AttendanceStatus.present,
  reviewStatus: att.AttendanceReviewStatus.none,
  checkInAt: DateTime.utc(2026, 11, 6, 3, 30),
  scheduledStartAt: DateTime.utc(2026, 11, 6, 3, 30),
  scheduledEndAt: DateTime.utc(2026, 11, 6, 12, 30),
  scheduledHours: 9,
  sessionExpiresAt: expiresAt ?? DateTime.utc(2026, 11, 6, 19, 30),
  checkoutStatus: checkoutStatus,
);

EmployeeHomeSummary _summary(
  AttendanceStatus status,
  att.AttendanceEntry? entry,
) => EmployeeHomeSummary(
  employeeId: 'user-emp-01',
  employeeName: 'Sarah Connor',
  branchName: 'Downtown Flagship',
  shiftName: 'Day Shift',
  shiftHours: EmployeeHomeSummary.unavailable,
  currentStatus: status,
  workingDuration: '—',
  shiftProgress: 0,
  locationStatus: 'Location verified at check-in',
  isWithinGeofence: true,
  requireGeolocation: false,
  attendanceEntry: entry,
);

/// Serves [summary] and counts punches; [punchError] makes them fail.
class _FakeHomeRepository implements EmployeeHomeRepository {
  _FakeHomeRepository(this.summary);

  EmployeeHomeSummary summary;
  Object? punchError;
  final List<AttendanceAction> punches = [];

  @override
  Future<EmployeeHomeSummary> getEmployeeHomeSummary({
    required UserAccessContext access,
    bool requestLocationPermission = false,
  }) async => summary;

  @override
  Future<EmployeeAttendancePolicy> getAttendancePolicy({
    required UserAccessContext access,
  }) async => const EmployeeAttendancePolicy(
    requireAttendanceSelfie: false,
    requireGeolocation: false,
    allowBreaks: true,
    defaultGeofenceRadiusMeters: 150,
  );

  @override
  Future<EmployeeHomeSummary> recordAttendanceAction({
    required UserAccessContext access,
    required AttendanceAction action,
    EmployeeAttendancePolicy? policy,
    String? selfieLocalPath,
  }) async {
    punches.add(action);
    final error = punchError;
    if (error != null) throw error;
    return summary;
  }
}

/// Records closures; a successful one closes the home session.
class _RecordingExceptions extends MockAttendanceExceptionsRepository {
  _RecordingExceptions(this.home) : super(now: fixedNow, entries: const []);

  final _FakeHomeRepository home;
  final List<({DateTime checkOutAt, String reason})> closures = [];

  @override
  Future<void> closeSessionWithCorrection({
    required UserAccessContext access,
    required DateTime checkOutAt,
    required String reason,
  }) async {
    closures.add((checkOutAt: checkOutAt, reason: reason));
    home.summary = _summary(AttendanceStatus.notCheckedIn, null);
  }
}

final Finder _reasonField = find.descendant(
  of: find.byType(AlertDialog),
  matching: find.byType(EditableText),
);

String? _checkOutError(att.AttendanceEntry entry, DateTime? at) =>
    CheckoutCorrectionValidator.checkOutError(
      entry: entry,
      checkOutAt: at,
      now: testNow,
      formatTime: BusinessTimeText.shortDateTime,
    );

void main() {
  group('Session limit rules', () {
    test('the stage is limitExceeded past expiry or when flagged', () {
      expect(
        _openSession().checkoutStageAt(testNow),
        CheckoutStage.limitExceeded,
      );
      final future = _openSession(expiresAt: DateTime.utc(2026, 11, 7, 6));
      expect(
        future.checkoutStageAt(testNow),
        isNot(CheckoutStage.limitExceeded),
      );
    });

    test('the notice asks to tap Check Out', () {
      final notice = CheckoutNotice.of(
        _openSession(
          expiresAt: DateTime.utc(2026, 11, 7, 6),
          checkoutStatus: att.CheckoutStatus.limitExceeded,
        ),
        testNow,
      )!;
      expect(notice.isOverdue, isTrue);
      expect(notice.title, 'Session limit exceeded');
      expect(notice.message, contains('Tap Check Out'));
      expect(notice.message, contains('No hours count'));
    });

    test('the suggested leaving time is the shift end, never future', () {
      final entry = _openSession();
      expect(
        CheckoutCorrectionValidator.suggestedCheckOut(
          entry: entry,
          now: testNow,
        ),
        DateTime.utc(2026, 11, 6, 12, 30),
      );
      final unscheduled = att.AttendanceEntry(
        id: 'u',
        organizationId: 'org-acme',
        branchId: 'br-01',
        employeeId: 'user-emp-01',
        employeeName: 'Sarah Connor',
        workDate: DateTime(2026, 11, 7),
        status: att.AttendanceStatus.present,
        reviewStatus: att.AttendanceReviewStatus.none,
        checkInAt: DateTime.utc(2026, 11, 7, 2),
        scheduledHours: 8,
      );
      // Check-in + 8 h would be 10:00 UTC, after testNow (05:00 UTC).
      expect(
        CheckoutCorrectionValidator.suggestedCheckOut(
          entry: unscheduled,
          now: testNow,
        ),
        testNow,
      );
    });

    test('leaving time must follow check-in and not be in the future', () {
      final entry = _openSession();
      expect(
        _checkOutError(entry, DateTime.utc(2026, 11, 6, 3)),
        contains('after your check-in'),
      );
      expect(
        _checkOutError(entry, testNow.add(const Duration(minutes: 1))),
        contains('future'),
      );
      expect(_checkOutError(entry, DateTime.utc(2026, 11, 6, 12, 30)), isNull);
    });

    test('a closed session awaiting review is not offered again', () {
      final closed = _openSession().copyWith(
        checkoutStatus: att.CheckoutStatus.missing,
        sessionClosedAt: DateTime.utc(2026, 11, 7, 5),
        correctionStatus: att.CorrectionStatus.pending,
      );
      expect(closed.canRequestCheckoutCorrection, isFalse);
    });
  });

  group('Employee Home session limit pop-up', () {
    Future<void> pumpHome(
      WidgetTester tester,
      _FakeHomeRepository home,
      AttendanceExceptionsRepository exceptions,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final controller = EmployeeHomeController(
        repository: home,
        now: fixedNow,
      );
      final access = await resolvedAccessController(
        UserRole.employee,
        'user-emp-01',
        name: 'Sarah Connor',
      );
      final branches = BranchContextController()
        ..initFromAccessContext(access.accessContext!);
      await tester.pumpWidget(
        MaterialApp(
          builder: fallbackMapsBuilder,
          theme: AppTheme.light,
          home: MultiProvider(
            providers: [
              ChangeNotifierProvider<AccessController>.value(value: access),
              ChangeNotifierProvider<BranchContextController>.value(
                value: branches,
              ),
              ChangeNotifierProvider<EmployeeHomeController>.value(
                value: controller,
              ),
              Provider<AttendanceExceptionsRepository>.value(value: exceptions),
            ],
            child: const EmployeeHomeScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tapCheckOut(WidgetTester tester) async {
      final checkOut = find.text('Check Out');
      await tester.ensureVisible(checkOut);
      await tester.pumpAndSettle();
      await tester.tap(checkOut);
      await tester.pumpAndSettle();
    }

    testWidgets('a local limit opens the pop-up without punching', (
      tester,
    ) async {
      final home = _FakeHomeRepository(
        _summary(AttendanceStatus.checkedIn, _openSession()),
      );
      await pumpHome(tester, home, _RecordingExceptions(home));

      // The hero notice warns before anything is tapped.
      expect(find.text('Session limit exceeded'), findsOneWidget);
      expect(find.textContaining('Tap Check Out'), findsOneWidget);

      await tapCheckOut(tester);

      expect(home.punches, isEmpty);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text(
          'Your session from Nov 6 (checked in 9:00 AM) passed the 16-hour '
          'limit, so no check-out was recorded. When did you leave?',
        ),
        findsOneWidget,
      );
      expect(find.text('Left at: Nov 6, 6:00 PM IST'), findsOneWidget);
      expect(find.text('Send correction'), findsOneWidget);
    });

    testWidgets('starting a break past the limit also opens the pop-up', (
      tester,
    ) async {
      final home = _FakeHomeRepository(
        _summary(AttendanceStatus.checkedIn, _openSession()),
      );
      await pumpHome(tester, home, _RecordingExceptions(home));

      final startBreak = find.text('Start Break');
      await tester.ensureVisible(startBreak);
      await tester.pumpAndSettle();
      await tester.tap(startBreak);
      await tester.pumpAndSettle();

      expect(home.punches, isEmpty);
      expect(find.text('Send correction'), findsOneWidget);
    });

    testWidgets('a server session-limit refusal opens the pop-up', (
      tester,
    ) async {
      final home = _FakeHomeRepository(
        _summary(
          AttendanceStatus.checkedIn,
          _openSession(expiresAt: DateTime.utc(2026, 11, 7, 6)),
        ),
      )..punchError = const SessionLimitExceededException();
      await pumpHome(tester, home, _RecordingExceptions(home));
      expect(find.text('Session limit exceeded'), findsNothing);

      await tapCheckOut(tester);

      expect(home.punches, [AttendanceAction.checkOut]);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Send correction'), findsOneWidget);
    });

    testWidgets('other punch failures still show a message', (tester) async {
      final home = _FakeHomeRepository(
        _summary(
          AttendanceStatus.checkedIn,
          _openSession(expiresAt: DateTime.utc(2026, 11, 7, 6)),
        ),
      )..punchError = const NetworkException();
      await pumpHome(tester, home, _RecordingExceptions(home));

      await tapCheckOut(tester);

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
    });

    testWidgets('requires a reason, then sends the chosen time and refreshes', (
      tester,
    ) async {
      final home = _FakeHomeRepository(
        _summary(AttendanceStatus.checkedIn, _openSession()),
      );
      final exceptions = _RecordingExceptions(home);
      await pumpHome(tester, home, exceptions);
      await tapCheckOut(tester);

      await tester.tap(find.text('Send correction'));
      await tester.pumpAndSettle();
      expect(
        find.text('Explain why the check-out needs correcting.'),
        findsOneWidget,
      );
      expect(exceptions.closures, isEmpty);

      // Choose Nov 6, 7:15 PM IST through the pickers.
      await tester.tap(find.byKey(const Key('checkout-correction-time')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pumpAndSettle();
      final timeFields = find.descendant(
        of: find.byType(TimePickerDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(timeFields.at(0), '7');
      await tester.enterText(timeFields.at(1), '15');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Left at: Nov 6, 7:15 PM IST'), findsOneWidget);

      await tester.enterText(_reasonField, '  Phone died, left at 7:15  ');
      await tester.tap(find.text('Send correction'));
      await tester.pumpAndSettle();

      expect(exceptions.closures, hasLength(1));
      expect(
        exceptions.closures.single.checkOutAt,
        DateTime.utc(2026, 11, 6, 13, 45),
      );
      expect(exceptions.closures.single.reason, 'Phone died, left at 7:15');
      expect(home.punches, isEmpty);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.text('Correction sent. You can check in now.'),
        findsOneWidget,
      );
      expect(find.text('Check In Now'), findsOneWidget);
      expect(find.text('Check Out'), findsNothing);
      expect(find.text('Check-outs to correct'), findsNothing);
    });

    testWidgets('a rejected closure stays in the pop-up', (tester) async {
      final home = _FakeHomeRepository(
        _summary(AttendanceStatus.checkedIn, _openSession()),
      );
      await pumpHome(tester, home, _RejectingExceptions(home));
      await tapCheckOut(tester);

      await tester.enterText(_reasonField, 'Forgot to check out');
      await tester.tap(find.text('Send correction'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text('The check-out must be after your last break.'),
        findsOneWidget,
      );
      expect(find.text('Check Out'), findsOneWidget);
    });

    testWidgets('cancel keeps the session open', (tester) async {
      final home = _FakeHomeRepository(
        _summary(AttendanceStatus.checkedIn, _openSession()),
      );
      final exceptions = _RecordingExceptions(home);
      await pumpHome(tester, home, exceptions);
      await tapCheckOut(tester);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(exceptions.closures, isEmpty);
      expect(find.text('Check Out'), findsOneWidget);
    });
  });
}

class _RejectingExceptions extends _RecordingExceptions {
  _RejectingExceptions(super.home);

  @override
  Future<void> closeSessionWithCorrection({
    required UserAccessContext access,
    required DateTime checkOutAt,
    required String reason,
  }) async => throw const DatabaseException(
    'invalid-argument',
    userMessage: 'The check-out must be after your last break.',
  );
}

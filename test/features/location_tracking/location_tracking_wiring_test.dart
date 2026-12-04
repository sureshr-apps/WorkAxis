import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/attendance/domain/models/attendance_entry.dart'
    as attendance;
import 'package:workaxis/features/employee_home/domain/models/employee_attendance_policy.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_attendance_state.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_home_summary.dart';
import 'package:workaxis/features/employee_home/domain/repositories/employee_home_repository.dart';
import 'package:workaxis/features/employee_home/presentation/controllers/employee_home_controller.dart';
import 'package:workaxis/features/location_tracking/data/memory_tracking_storage.dart';
import 'package:workaxis/features/location_tracking/domain/ports/tracking_storage.dart';
import 'package:workaxis/features/location_tracking/domain/services/shift_location_tracker.dart';
import 'package:workaxis/features/location_tracking/presentation/controllers/location_tracking_controller.dart';
import 'package:workaxis/features/location_tracking/presentation/controllers/location_tracking_off_site_listener.dart';
import 'package:workaxis/features/off_site_work/domain/models/off_site_work_assignment.dart';

import '../../helpers/access_fixtures.dart';
import 'location_tracking_fakes.dart';

EmployeeHomeSummary _summary(
  AttendanceStatus status, {
  bool track = true,
  String employeeId = 'emp-1',
  double? latitude,
  int? radius = 150,
}) {
  final open =
      status == AttendanceStatus.checkedIn ||
      status == AttendanceStatus.onBreak;
  final checkIn = DateTime.utc(2026, 3, 2, 4);
  return EmployeeHomeSummary(
    employeeId: employeeId,
    employeeName: 'Test Employee',
    branchName: 'Branch',
    shiftName: 'Day',
    shiftHours: '9-5',
    currentStatus: status,
    workingDuration: '0h',
    shiftProgress: 0,
    locationStatus: '',
    isWithinGeofence: true,
    trackLocationDuringShift: track,
    latitude: latitude ?? branchGeofence.latitude,
    longitude: branchGeofence.longitude,
    geofenceRadiusMeters: radius,
    attendanceEntry: status == AttendanceStatus.notCheckedIn
        ? null
        : attendance.AttendanceEntry(
            id: 'entry-1',
            organizationId: 'org-1',
            branchId: 'branch-1',
            employeeId: employeeId,
            employeeName: 'Test Employee',
            workDate: DateTime.utc(2026, 3, 2),
            status: attendance.AttendanceStatus.present,
            reviewStatus: attendance.AttendanceReviewStatus.none,
            checkInAt: checkIn,
            checkOutAt: open ? null : checkIn.add(const Duration(hours: 8)),
          ),
  );
}

/// Answers each attendance action with the next scripted summary.
class _ScriptedRepository implements EmployeeHomeRepository {
  _ScriptedRepository(this.loaded);

  EmployeeHomeSummary loaded;
  final Map<AttendanceAction, EmployeeHomeSummary> afterAction = {};

  @override
  Future<EmployeeHomeSummary> getEmployeeHomeSummary({
    required UserAccessContext access,
    bool requestLocationPermission = false,
  }) async => loaded;

  @override
  Future<EmployeeAttendancePolicy> getAttendancePolicy({
    required UserAccessContext access,
  }) async => EmployeeAttendancePolicy.defaults;

  @override
  Future<EmployeeHomeSummary> recordAttendanceAction({
    required UserAccessContext access,
    required AttendanceAction action,
    EmployeeAttendancePolicy? policy,
    String? selfieLocalPath,
  }) async => loaded = afterAction[action]!;
}

void main() {
  late FakeLocationSource source;
  late FakeShiftNotifier notifier;
  late FakeAlertReporter reporter;
  late MemoryTrackingStorage storage;
  late TestClock clock;
  late ShiftLocationTracker tracker;
  late LocationTrackingController tracking;

  LocationTrackingController build({bool supported = true}) {
    tracker = ShiftLocationTracker(
      source: source,
      notifier: notifier,
      storage: storage,
      reporter: reporter,
      now: clock.call,
      tickInterval: null,
    );
    return tracking = LocationTrackingController(
      tracker: tracker,
      storage: storage,
      notifier: notifier,
      now: clock.call,
      isSupported: supported,
    );
  }

  setUp(() {
    source = FakeLocationSource();
    notifier = FakeShiftNotifier();
    reporter = FakeAlertReporter();
    storage = MemoryTrackingStorage();
    clock = TestClock();
    build();
  });

  tearDown(() => tracking.dispose());

  Future<void> consent() async {
    storage.values[TrackingStorageKeys.consent('emp-1')] = 'agreed';
  }

  group('consent gating', () {
    test('the first start waits for consent and starts nothing', () async {
      tracking.onSummaryChanged(_summary(AttendanceStatus.checkedIn));
      await tracking.idle;
      expect(tracker.isTracking, isFalse);
      expect(tracking.consentRequest, isNotNull);
      expect(tracking.consentRequest!.alertMinutes, 15);
      expect(source.listenCount, 0);
    });

    test(
      'agreeing stores consent, asks for notifications and starts',
      () async {
        tracking.onSummaryChanged(_summary(AttendanceStatus.checkedIn));
        await tracking.idle;
        await tracking.answerConsent(accepted: true);
        await tracking.idle;
        expect(tracker.isTracking, isTrue);
        expect(notifier.permissionRequests, 1);
        expect(
          storage.values.containsKey(TrackingStorageKeys.consent('emp-1')),
          isTrue,
        );
        expect(tracking.status, LocationTrackingStatus.active);
        expect(tracking.consentRequest, isNull);
      },
    );

    test(
      'later sessions of the same user start without asking again',
      () async {
        await consent();
        tracking.onSummaryChanged(_summary(AttendanceStatus.checkedIn));
        await tracking.idle;
        expect(tracking.consentRequest, isNull);
        expect(tracker.isTracking, isTrue);
      },
    );

    test(
      'declining keeps tracking off, explains why and does not nag',
      () async {
        tracking.onSummaryChanged(_summary(AttendanceStatus.checkedIn));
        await tracking.idle;
        await tracking.answerConsent(accepted: false);
        await tracking.idle;
        expect(tracker.isTracking, isFalse);
        expect(tracking.declinedNotice, contains('organization requires'));
        expect(tracking.declinedNotice, contains('attendance is not affected'));
        expect(
          storage.values.containsKey(TrackingStorageKeys.consent('emp-1')),
          isFalse,
        );

        // The next load of the same session does not ask again.
        tracking.onSummaryChanged(_summary(AttendanceStatus.checkedIn));
        await tracking.idle;
        expect(tracking.consentRequest, isNull);
        expect(tracker.isTracking, isFalse);
      },
    );

    test('a pending prompt is withdrawn when the session ends', () async {
      tracking.onSummaryChanged(_summary(AttendanceStatus.checkedIn));
      await tracking.idle;
      tracking.onSummaryChanged(_summary(AttendanceStatus.checkedOut));
      await tracking.idle;
      expect(tracking.consentRequest, isNull);
    });
  });

  group('when tracking runs', () {
    setUp(consent);

    test('not when the organization has it off', () async {
      tracking.onSummaryChanged(
        _summary(AttendanceStatus.checkedIn, track: false),
      );
      await tracking.idle;
      expect(tracker.isTracking, isFalse);
      expect(tracking.consentRequest, isNull);
    });

    test('not for a branch without coordinates or radius', () async {
      tracking.onSummaryChanged(
        _summary(AttendanceStatus.checkedIn, radius: null),
      );
      await tracking.idle;
      expect(tracker.isTracking, isFalse);
    });

    test('not before check-in or after check-out', () async {
      tracking.onSummaryChanged(_summary(AttendanceStatus.notCheckedIn));
      await tracking.idle;
      expect(tracker.isTracking, isFalse);
      tracking.onSummaryChanged(_summary(AttendanceStatus.checkedOut));
      await tracking.idle;
      expect(tracker.isTracking, isFalse);
    });

    test('nothing happens on unsupported platforms (web, iOS)', () async {
      tracking.dispose();
      build(supported: false);
      tracking.onSummaryChanged(_summary(AttendanceStatus.checkedIn));
      await tracking.idle;
      expect(tracker.isTracking, isFalse);
      expect(tracking.consentRequest, isNull);
      expect(source.listenCount, 0);
    });

    test('resumes for an open session found on load (restart)', () async {
      tracking.onSummaryChanged(_summary(AttendanceStatus.onBreak));
      await tracking.idle;
      expect(tracker.isTracking, isTrue);
      expect(tracker.isPaused, isTrue);
      expect(tracking.status, LocationTrackingStatus.paused);
    });
  });

  group('wired to the Employee Home controller', () {
    late _ScriptedRepository repository;
    late EmployeeHomeController home;

    setUp(() {
      repository = _ScriptedRepository(_summary(AttendanceStatus.notCheckedIn));
      home = EmployeeHomeController(
        repository: repository,
        sessionObserver: tracking,
      );
      repository.afterAction
        ..[AttendanceAction.checkIn] = _summary(AttendanceStatus.checkedIn)
        ..[AttendanceAction.startBreak] = _summary(AttendanceStatus.onBreak)
        ..[AttendanceAction.endBreak] = _summary(AttendanceStatus.checkedIn)
        ..[AttendanceAction.checkOut] = _summary(AttendanceStatus.checkedOut);
      consent();
    });

    tearDown(() => home.dispose());

    test(
      'check-in starts, break pauses, end of break resumes, check-out stops',
      () async {
        await home.loadHomeSummary(access: employeeAccess());
        await tracking.idle;
        expect(tracker.isTracking, isFalse);

        await home.recordAttendanceAction(AttendanceAction.checkIn);
        await tracking.idle;
        expect(tracker.isTracking, isTrue);
        expect(tracker.isPaused, isFalse);
        expect(source.listenCount, 1);

        await home.recordAttendanceAction(AttendanceAction.startBreak);
        await tracking.idle;
        expect(tracker.isPaused, isTrue);

        await home.recordAttendanceAction(AttendanceAction.endBreak);
        await tracking.idle;
        expect(tracker.isPaused, isFalse);
        expect(source.listenCount, 1, reason: 'the same stream keeps running');

        await home.recordAttendanceAction(AttendanceAction.checkOut);
        await tracking.idle;
        expect(tracker.isTracking, isFalse);
        expect(source.isListening, isFalse);
      },
    );

    test(
      'a session closed by the session-limit flow stops tracking on reload',
      () async {
        repository.loaded = _summary(AttendanceStatus.checkedIn);
        await home.loadHomeSummary(access: employeeAccess());
        await tracking.idle;
        expect(tracker.isTracking, isTrue);

        repository.loaded = _summary(AttendanceStatus.checkedOut);
        await home.loadHomeSummary(access: employeeAccess());
        await tracking.idle;
        expect(tracker.isTracking, isFalse);
      },
    );

    test('signing out (reset) stops tracking', () async {
      repository.loaded = _summary(AttendanceStatus.checkedIn);
      await home.loadHomeSummary(access: employeeAccess());
      await tracking.idle;
      home.reset();
      await tracking.idle;
      expect(tracker.isTracking, isFalse);
    });

    test('the controller works with no observer', () async {
      final plain = EmployeeHomeController(repository: repository);
      await plain.loadHomeSummary(access: employeeAccess());
      expect(plain.summary, isNotNull);
      plain.dispose();
    });
  });

  group('off-site assignment', () {
    setUp(consent);

    OffSiteWorkAssignment assignment(
      OffSiteWorkStatus status, {
      String uid = 'emp-1',
    }) => OffSiteWorkAssignment(
      id: 'a-1',
      organizationId: 'org-1',
      branchId: 'branch-1',
      branchName: 'Branch',
      employeeMemberId: 'm-1',
      employeeUid: uid,
      employeeName: 'Test Employee',
      assignedByUid: 'mgr',
      assignedByName: 'Manager',
      title: 'Delivery',
      destination: 'Client',
      status: status,
      createdAt: DateTime.utc(2026, 3, 2),
      updatedAt: DateTime.utc(2026, 3, 2),
    );

    test('starting pauses, finishing resumes (no server call)', () async {
      final listener = LocationTrackingOffSiteListener(tracking);
      tracking.onSummaryChanged(_summary(AttendanceStatus.checkedIn));
      await tracking.idle;

      listener.onAssignmentChanged(assignment(OffSiteWorkStatus.inProgress));
      await tracking.idle;
      expect(tracker.isPaused, isTrue);

      listener.onAssignmentChanged(assignment(OffSiteWorkStatus.arrived));
      await tracking.idle;
      expect(tracker.isPaused, isTrue);

      listener.onAssignmentChanged(assignment(OffSiteWorkStatus.returned));
      await tracking.idle;
      expect(tracker.isPaused, isFalse);
      expect(reporter.attempts, 0);
    });

    test(
      'a break ending does not resume tracking during an assignment',
      () async {
        final listener = LocationTrackingOffSiteListener(tracking);
        tracking.onSummaryChanged(_summary(AttendanceStatus.checkedIn));
        await tracking.idle;
        listener.onAssignmentChanged(assignment(OffSiteWorkStatus.inProgress));
        await tracking.idle;
        tracking.onSummaryChanged(_summary(AttendanceStatus.checkedIn));
        await tracking.idle;
        expect(tracker.isPaused, isTrue);
      },
    );

    test('the pause survives a restart mid-assignment', () async {
      final listener = LocationTrackingOffSiteListener(tracking);
      tracking.onSummaryChanged(_summary(AttendanceStatus.checkedIn));
      await tracking.idle;
      listener.onAssignmentChanged(assignment(OffSiteWorkStatus.inProgress));
      await tracking.idle;

      final restarted = build();
      restarted.onSummaryChanged(_summary(AttendanceStatus.checkedIn));
      await restarted.idle;
      expect(tracker.isPaused, isTrue);
    });

    test('another employee\'s assignment is ignored', () async {
      final listener = LocationTrackingOffSiteListener(tracking);
      tracking.onSummaryChanged(_summary(AttendanceStatus.checkedIn));
      await tracking.idle;
      listener.onAssignmentChanged(
        assignment(OffSiteWorkStatus.inProgress, uid: 'someone-else'),
      );
      await tracking.idle;
      expect(tracker.isPaused, isFalse);
    });
  });
}

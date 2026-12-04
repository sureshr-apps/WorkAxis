import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/attendance/presentation/attendance_time_format.dart';
import 'package:workaxis/features/location_alerts/data/location_alert_mapper.dart';
import 'package:workaxis/features/location_alerts/domain/models/location_alert.dart';
import 'package:workaxis/features/location_alerts/presentation/location_alert_presentation.dart';

void main() {
  final since = DateTime.utc(2026, 11, 7, 4, 0);

  Map<String, dynamic> doc({Map<String, dynamic>? overrides}) => {
    'organizationId': 'org-acme',
    'branchId': 'br-01',
    'employeeId': 'user-emp-01',
    'employeeName': 'Sarah Connor',
    'employeeRole': 'employee',
    'entryId': 'att-1',
    'workDateString': '2026-11-07',
    'reason': 'outside',
    'outsideSince': Timestamp.fromDate(since),
    'alertedAt': Timestamp.fromDate(since.add(const Duration(minutes: 15))),
    'lastLatitude': 12.5,
    'lastLongitude': 77.25,
    'lastAccuracyMeters': 18,
    'status': 'closed',
    'endedAt': Timestamp.fromDate(since.add(const Duration(minutes: 40))),
    'endEstimated': false,
    'durationSeconds': 2400,
    'authorization': 'pending',
    ...?overrides,
  };

  test('maps a closed pending alert from Firestore data', () {
    final alert = LocationAlertMapper.fromData('a1', doc());

    expect(alert.id, 'a1');
    expect(alert.employeeName, 'Sarah Connor');
    expect(alert.isBranchManager, isFalse);
    expect(alert.workDate, DateTime(2026, 11, 7));
    expect(alert.reason, LocationAlertReason.outside);
    expect(alert.outsideSince.toUtc(), since);
    expect(alert.lastAccuracyMeters, 18.0);
    expect(alert.isOpen, isFalse);
    expect(alert.isPending, isTrue);
    expect(alert.durationSeconds, 2400);
    expect(alert.reviewedBy, isNull);
  });

  test('maps an open location-off alert from a Branch Manager', () {
    final alert = LocationAlertMapper.fromData(
      'a2',
      doc(
        overrides: {
          'employeeRole': 'branchManager',
          'reason': 'locationOff',
          'status': 'open',
          'endedAt': null,
          'durationSeconds': null,
          'lastLatitude': null,
        },
      ),
    );

    expect(alert.isBranchManager, isTrue);
    expect(alert.reason, LocationAlertReason.locationOff);
    expect(alert.isOpen, isTrue);
    expect(alert.endedAt, isNull);
    expect(alert.lastLatitude, isNull);
  });

  test('maps review details and an estimated end', () {
    final alert = LocationAlertMapper.fromData(
      'a3',
      doc(
        overrides: {
          'authorization': 'authorized',
          'endEstimated': true,
          'reviewedById': 'user-bm-01',
          'reviewedBy': 'Marcus Chen',
          'reviewedAt': Timestamp.fromDate(since.add(const Duration(hours: 2))),
          'reviewNote': 'Bank errand',
        },
      ),
    );

    expect(alert.authorization, LocationAlertAuthorization.authorized);
    expect(alert.endEstimated, isTrue);
    expect(alert.reviewedBy, 'Marcus Chen');
    expect(alert.reviewNote, 'Bank errand');
    expect(alert.reviewedAt!.toUtc(), since.add(const Duration(hours: 2)));
  });

  test('unknown or missing authorization stays pending', () {
    expect(
      LocationAlertMapper.fromData(
        'a4',
        doc(overrides: {'authorization': 'weird'}),
      ).authorization,
      LocationAlertAuthorization.pending,
    );
    expect(
      LocationAlertMapper.fromData('a5', const {}).authorization,
      LocationAlertAuthorization.pending,
    );
  });

  test('maps the review response', () {
    final result = LocationAlertMapper.resultFromData({
      'alert': {
        'id': 'a1',
        'authorization': 'authorized',
        'unauthorizedOutsideSeconds': 3300,
        'outsideAlertCount': 2,
      },
    });
    expect(result.id, 'a1');
    expect(result.authorization, LocationAlertAuthorization.authorized);
    expect(result.unauthorizedOutsideSeconds, 3300);
    expect(result.outsideAlertCount, 2);
  });

  group('gap alerts', () {
    test('older documents are outside alerts with no counted flag', () {
      final alert = LocationAlertMapper.fromData('a', doc());
      expect(alert.kind, LocationAlertKind.outside);
      expect(alert.isGap, isFalse);
      expect(alert.counted, isNull);
      expect(alert.isVoided, isFalse);
    });

    test('maps kind, counted and the new reasons', () {
      final gap = LocationAlertMapper.fromData(
        'g',
        doc(
          overrides: {
            'kind': 'gap',
            'reason': 'trackingInterrupted',
            'counted': false,
          },
        ),
      );
      expect(gap.kind, LocationAlertKind.gap);
      expect(gap.reason, LocationAlertReason.trackingInterrupted);
      expect(gap.counted, isFalse);

      final mocked = LocationAlertMapper.fromData(
        'm',
        doc(overrides: {'reason': 'mockedLocation'}),
      );
      expect(mocked.reason, LocationAlertReason.mockedLocation);
      expect(mocked.kind, LocationAlertKind.outside);
    });

    test('maps the voided status', () {
      final voided = LocationAlertMapper.fromData(
        'v',
        doc(overrides: {'kind': 'gap', 'status': 'voided'}),
      );
      expect(voided.status, LocationAlertStatus.voided);
      expect(voided.isVoided, isTrue);
      expect(voided.isOpen, isFalse);
    });
  });

  group('presentation', () {
    final now = since.add(const Duration(hours: 1, minutes: 5));

    test('closed alerts show their duration, with an estimated end', () {
      final exact = LocationAlertMapper.fromData('a', doc());
      final estimated = LocationAlertMapper.fromData(
        'b',
        doc(overrides: {'endEstimated': true}),
      );
      expect(exact.durationLabel(now), '40 min');
      expect(estimated.durationLabel(now), '40 min (estimated end)');
    });

    test('open alerts show the time so far', () {
      final open = LocationAlertMapper.fromData(
        'c',
        doc(overrides: {'status': 'open', 'durationSeconds': null}),
      );
      expect(open.durationLabel(now), 'Outside for 1 h 5 min so far');
      expect(open.stateLabel, 'Still outside');
      expect(open.reasonLabel, 'Outside the branch');
    });

    test('reason labels', () {
      String label(String reason, {String kind = 'outside'}) =>
          LocationAlertMapper.fromData(
            'r',
            doc(overrides: {'reason': reason, 'kind': kind}),
          ).reasonLabel;
      expect(label('outside'), 'Outside the branch');
      expect(label('locationOff'), 'Location switched off');
      expect(label('mockedLocation'), 'Fake location detected');
      expect(label('trackingInterrupted', kind: 'gap'), 'Tracking interrupted');
    });

    test('gap details, state and duration', () {
      final from = AttendanceTimeFormat.time(since);
      final to = AttendanceTimeFormat.time(
        since.add(const Duration(minutes: 55)),
      );
      final open = LocationAlertMapper.fromData(
        'o',
        doc(
          overrides: {
            'kind': 'gap',
            'reason': 'trackingInterrupted',
            'status': 'open',
            'endedAt': null,
            'durationSeconds': null,
          },
        ),
      );
      expect(
        open.sinceDetail,
        'No signal from the phone since $from (it may be offline)',
      );
      expect(open.stateLabel, 'No signal');
      expect(open.durationLabel(now), 'Silent for 1 h 5 min so far');
      expect(open.countedNote, isNull);

      final closed = LocationAlertMapper.fromData(
        'c',
        doc(
          overrides: {
            'kind': 'gap',
            'reason': 'trackingInterrupted',
            'endedAt': Timestamp.fromDate(
              since.add(const Duration(minutes: 55)),
            ),
            'durationSeconds': 3300,
            'counted': true,
          },
        ),
      );
      expect(
        closed.sinceDetail,
        'Tracking was off from $from to $to '
        '(phone off, app closed or killed)',
      );
      expect(closed.durationLabel(now), '55 min');
      expect(closed.stateLabel, 'Needs review');
      expect(closed.countedNote, isNull);
    });

    test('shows when a closed period is not counted', () {
      const note = 'Not counted (organization does not count interruptions)';
      Map<String, dynamic> gap(Map<String, dynamic> extra) =>
          doc(overrides: {'kind': 'gap', 'counted': false, ...extra});
      expect(LocationAlertMapper.fromData('a', gap({})).countedNote, note);
      expect(
        LocationAlertMapper.fromData(
          'b',
          gap({'authorization': 'unauthorized'}),
        ).countedNote,
        note,
      );
      // Authorized shows as it does for any alert.
      expect(
        LocationAlertMapper.fromData(
          'c',
          gap({'authorization': 'authorized'}),
        ).countedNote,
        isNull,
      );
      expect(LocationAlertMapper.fromData('d', doc()).countedNote, isNull);
    });

    test('labels the manager verdict', () {
      expect(
        LocationAlertMapper.fromData('d', doc()).stateLabel,
        'Needs review',
      );
      expect(
        LocationAlertMapper.fromData(
          'e',
          doc(overrides: {'authorization': 'authorized'}),
        ).stateLabel,
        'Authorized',
      );
      expect(
        LocationAlertMapper.fromData(
          'f',
          doc(overrides: {'authorization': 'unauthorized'}),
        ).stateLabel,
        'Confirmed unauthorized',
      );
    });
  });
}

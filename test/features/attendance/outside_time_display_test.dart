import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/app/theme/app_theme.dart';
import 'package:workaxis/features/attendance/data/attendance_entry_mapper.dart';
import 'package:workaxis/features/attendance/domain/models/attendance_day_summary.dart';
import 'package:workaxis/features/attendance/domain/models/attendance_entry.dart';
import 'package:workaxis/features/attendance/presentation/attendance_session_presentation.dart';
import 'package:workaxis/features/attendance/presentation/outside_time_label.dart';
import 'package:workaxis/features/attendance/presentation/screens/widgets/attendance_card_item.dart';
import 'package:workaxis/features/attendance/presentation/screens/widgets/attendance_session_details_card.dart';
import 'package:workaxis/features/attendance/presentation/screens/widgets/attendance_table_row.dart';

void main() {
  final day = DateTime(2026, 11, 7);

  AttendanceEntry session(
    String id, {
    int seconds = 0,
    int count = 0,
    int startHour = 9,
  }) => AttendanceEntry(
    id: id,
    organizationId: 'org-1',
    branchId: 'br-01',
    employeeId: 'emp-1',
    employeeName: 'Casey Employee',
    workDate: day,
    status: AttendanceStatus.present,
    reviewStatus: AttendanceReviewStatus.none,
    checkInAt: DateTime.utc(2026, 11, 7, startHour),
    checkOutAt: DateTime.utc(2026, 11, 7, startHour + 3),
    unauthorizedOutsideSeconds: seconds,
    outsideAlertCount: count,
  );

  group('OutsideTimeLabel', () {
    test('formats durations', () {
      expect(OutsideTimeLabel.duration(0), 'under 1 min');
      expect(OutsideTimeLabel.duration(59), 'under 1 min');
      expect(OutsideTimeLabel.duration(60), '1 min');
      expect(OutsideTimeLabel.duration(55 * 60), '55 min');
      expect(OutsideTimeLabel.duration(3600), '1 h');
      expect(OutsideTimeLabel.duration(65 * 60), '1 h 5 min');
    });

    test('formats the summary line and omits it when zero', () {
      expect(
        OutsideTimeLabel.format(seconds: 55 * 60, count: 2),
        'Outside the geofence (unauthorized): 55 min · 2 times',
      );
      expect(
        OutsideTimeLabel.format(seconds: 20 * 60, count: 1),
        'Outside the geofence (unauthorized): 20 min · 1 time',
      );
      expect(OutsideTimeLabel.format(seconds: 0, count: 0), isNull);
    });
  });

  group('AttendanceEntryMapper', () {
    Map<String, dynamic> data([Map<String, dynamic>? extra]) => {
      'organizationId': 'org-1',
      'branchId': 'br-01',
      'employeeId': 'emp-1',
      'employeeName': 'Casey Employee',
      'workDateString': '2026-11-07',
      'status': 'present',
      'checkInAt': Timestamp.fromDate(DateTime.utc(2026, 11, 7, 4)),
      ...?extra,
    };

    test('reads the unauthorized outside totals', () {
      final entry = AttendanceEntryMapper.fromData(
        'e1',
        data({'unauthorizedOutsideSeconds': 3300, 'outsideAlertCount': 2}),
      );
      expect(entry.unauthorizedOutsideSeconds, 3300);
      expect(entry.outsideAlertCount, 2);
      expect(entry.outsideLabel, contains('55 min · 2 times'));
    });

    test('absent, malformed or negative totals read as zero', () {
      expect(
        AttendanceEntryMapper.fromData('e2', data()).unauthorizedOutsideSeconds,
        0,
      );
      final bad = AttendanceEntryMapper.fromData(
        'e3',
        data({'unauthorizedOutsideSeconds': 'x', 'outsideAlertCount': -4}),
      );
      expect(bad.unauthorizedOutsideSeconds, 0);
      expect(bad.outsideAlertCount, 0);
      expect(bad.outsideLabel, isNull);
    });

    test('copyWith keeps the totals', () {
      final copy = session(
        's',
        seconds: 600,
        count: 1,
      ).copyWith(reviewStatus: AttendanceReviewStatus.verified);
      expect(copy.unauthorizedOutsideSeconds, 600);
      expect(copy.outsideAlertCount, 1);
    });
  });

  group('AttendanceDaySummary', () {
    test('sums the totals across the day sessions', () {
      final summary = AttendanceDaySummary.fromEntries([
        session('a', seconds: 1800, count: 1),
        session('b', seconds: 1500, count: 1, startHour: 13),
        session('c', startHour: 18),
      ]).single;

      expect(summary.unauthorizedOutsideSeconds, 3300);
      expect(summary.outsideAlertCount, 2);
      expect(
        summary.outsideLabel,
        'Outside the geofence (unauthorized): 55 min · 2 times',
      );
    });

    test('has no label when nothing is unauthorized', () {
      final summary = AttendanceDaySummary.fromEntries([session('a')]).single;
      expect(summary.unauthorizedOutsideSeconds, 0);
      expect(summary.outsideLabel, isNull);
    });
  });

  group('display', () {
    Future<void> pump(WidgetTester tester, Widget child, double width) async {
      tester.view.physicalSize = Size(width, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      );
      await tester.pumpAndSettle();
    }

    const label = 'Outside the geofence (unauthorized): 55 min · 2 times';

    for (final width in [320.0, 768.0, 1280.0]) {
      testWidgets('day card shows the total at ${width.toInt()}dp', (
        tester,
      ) async {
        final summary = AttendanceDaySummary.fromEntries([
          session('a', seconds: 3300, count: 2),
        ]).single;
        await pump(
          tester,
          AttendanceCardItem(
            summary: summary,
            branchNames: 'Downtown Flagship',
            onDetails: () {},
          ),
          width,
        );
        expect(find.text(label), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('day card omits the line when zero', (tester) async {
      final summary = AttendanceDaySummary.fromEntries([session('a')]).single;
      await pump(
        tester,
        AttendanceCardItem(
          summary: summary,
          branchNames: 'Downtown Flagship',
          onDetails: () {},
        ),
        390,
      );
      expect(find.textContaining('Outside the geofence'), findsNothing);
    });

    testWidgets('session details show that session total', (tester) async {
      await pump(
        tester,
        AttendanceSessionDetailsCard(
          index: 1,
          entry: session('a', seconds: 3300, count: 2),
          branchName: 'Downtown Flagship',
          canReview: false,
          isSaving: false,
          onReview: null,
        ),
        360,
      );
      expect(find.text(label), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('table row shows the day total without overflow', (
      tester,
    ) async {
      final summary = AttendanceDaySummary.fromEntries([
        session('a', seconds: 1800, count: 1),
        session('b', seconds: 1500, count: 1, startHour: 13),
      ]).single;
      await pump(
        tester,
        AttendanceTableRow(
          summary: summary,
          branchNames: 'Downtown Flagship',
          onDetails: () {},
        ),
        1100,
      );
      expect(find.text(label), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/overtime/domain/services/overtime_window.dart';
import 'package:workaxis/features/overtime/presentation/overtime_window_label.dart';

import '../../helpers/fixed_clock.dart';
import 'overtime_fixtures.dart';

void main() {
  group('OvertimeWindow.fromPicks', () {
    test('reads the picks on the business clock, not the device zone', () {
      // 6:00 PM to 8:00 PM IST on Nov 8 is 12:30Z to 14:30Z.
      final window = OvertimeWindow.fromPicks(
        date: DateTime(2026, 11, 8),
        startHour: 18,
        startMinute: 0,
        endHour: 20,
        endMinute: 0,
      );

      expect(window.start, DateTime.utc(2026, 11, 8, 12, 30));
      expect(window.end, DateTime.utc(2026, 11, 8, 14, 30));
    });

    test('an end before the start runs past midnight', () {
      final window = OvertimeWindow.fromPicks(
        date: DateTime(2026, 11, 8),
        startHour: 22,
        startMinute: 0,
        endHour: 2,
        endMinute: 0,
      );

      expect(window.end.difference(window.start), const Duration(hours: 4));
      expect(window.end, DateTime.utc(2026, 11, 8, 20, 30));
    });

    test('an equal end is a full day later, not an empty window', () {
      final window = OvertimeWindow.fromPicks(
        date: DateTime(2026, 11, 8),
        startHour: 9,
        startMinute: 0,
        endHour: 9,
        endMinute: 0,
      );

      expect(window.end.difference(window.start), const Duration(hours: 24));
    });
  });

  group('OvertimeWindow.validate', () {
    test('accepts a window that starts in the future', () {
      expect(
        OvertimeWindow.validate(
          start: windowStart,
          end: windowEnd,
          now: testNow,
        ),
        isNull,
      );
    });

    test('rejects a window that has started or ends before it starts', () {
      expect(
        OvertimeWindow.validate(start: testNow, end: windowEnd, now: testNow),
        contains('future'),
      );
      expect(
        OvertimeWindow.validate(
          start: windowEnd,
          end: windowStart,
          now: testNow,
        ),
        contains('after the start'),
      );
    });
  });

  group('OvertimeWindowLabel', () {
    test('shows the date once and the business-clock times', () {
      expect(
        OvertimeWindowLabel.range(windowStart, windowEnd),
        'Nov 8, 2026 6:00 PM – 8:00 PM',
      );
    });

    test('shows both dates when the window crosses midnight', () {
      final start = DateTime.utc(2026, 11, 8, 16, 30); // 10:00 PM IST
      final end = DateTime.utc(2026, 11, 8, 20, 30); // 2:00 AM IST next day
      expect(
        OvertimeWindowLabel.range(start, end),
        'Nov 8, 2026 10:00 PM – Nov 9, 2026 2:00 AM',
      );
    });

    test('length drops trailing zeros', () {
      expect(
        OvertimeWindowLabel.length(
          overtimeRequest(
            startAt: windowStart,
            endAt: windowStart.add(const Duration(minutes: 90)),
          ),
        ),
        '1.5h',
      );
      expect(OvertimeWindowLabel.length(overtimeRequest()), '2h');
    });
  });
}

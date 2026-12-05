import 'package:workaxis/core/time/business_time.dart';
import 'package:workaxis/features/attendance/presentation/attendance_time_format.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';

/// How an overtime window reads on the business clock (Asia/Kolkata).
abstract final class OvertimeWindowLabel {
  /// e.g. `Dec 12, 2026 6:00 PM – 8:00 PM`, or with the end's date when the
  /// window runs past midnight.
  static String range(DateTime start, DateTime end) {
    final sameDay =
        BusinessTime.keyOfInstant(start) == BusinessTime.keyOfInstant(end);
    return '${AttendanceTimeFormat.dateTime(start)} – '
        '${sameDay ? AttendanceTimeFormat.time(end) : AttendanceTimeFormat.dateTime(end)}';
  }

  /// e.g. `2h`, `1.5h`.
  static String length(OvertimeRequest request) =>
      AttendanceTimeFormat.hours(request.length.inMinutes / 60);
}

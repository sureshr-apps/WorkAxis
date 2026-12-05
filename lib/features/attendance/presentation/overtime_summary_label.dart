import 'package:workaxis/features/attendance/presentation/attendance_time_format.dart';

/// Describes a session's (or day's) overtime: the hours worked inside accepted
/// overtime requests (paid) and the extra time beyond the schedule that no
/// request covers (not paid).
abstract final class OvertimeSummaryLabel {
  /// Below this the hours are rounding noise, not time worth showing.
  static const double _epsilon = 0.005;

  /// Extra time: worked beyond the schedule, less what requests cover.
  static double extraHours({
    required double beyondSchedule,
    required double approved,
  }) {
    final extra = beyondSchedule - approved;
    return extra < _epsilon ? 0 : extra;
  }

  /// e.g. `1.5h OT approved`, `0.5h extra time (unpaid)`, or both joined by
  /// ` · `; null when there is neither.
  static String? format({required double approved, required double extra}) {
    final parts = [
      if (approved >= _epsilon)
        '${AttendanceTimeFormat.hours(approved)} OT approved',
      if (extra >= _epsilon)
        '${AttendanceTimeFormat.hours(extra)} extra time (unpaid)',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }
}

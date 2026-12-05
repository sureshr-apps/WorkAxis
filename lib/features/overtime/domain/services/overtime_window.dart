import 'package:workaxis/core/time/business_time.dart';

/// Builds and checks the overtime window a form collects: a business date and
/// two business-clock times. The business clock (Asia/Kolkata) is used so the
/// window means the same on every device.
abstract final class OvertimeWindow {
  /// The instant [hour]:[minute] on the business [date].
  static DateTime instantOn(DateTime date, int hour, int minute) =>
      BusinessTime.startOfDay(date).add(Duration(hours: hour, minutes: minute));

  /// The window picked on [date]: it starts at [startHour]:[startMinute] and
  /// ends at the next [endHour]:[endMinute] after that, so an end time before
  /// the start runs past midnight into the next day.
  static ({DateTime start, DateTime end}) fromPicks({
    required DateTime date,
    required int startHour,
    required int startMinute,
    required int endHour,
    required int endMinute,
  }) {
    final start = instantOn(date, startHour, startMinute);
    var end = instantOn(date, endHour, endMinute);
    if (!end.isAfter(start)) end = end.add(const Duration(days: 1));
    return (start: start, end: end);
  }

  /// A friendly check before sending: the window must start in the future.
  /// The server enforces the real limits (length, overlaps, the shift).
  static String? validate({
    required DateTime start,
    required DateTime end,
    required DateTime now,
  }) {
    if (!end.isAfter(start)) return 'The end must be after the start.';
    if (!start.isAfter(now)) {
      return 'Overtime has to start in the future. Pick a later time.';
    }
    return null;
  }
}

/// Wording for time spent outside the branch: a duration and the summary line
/// shown on attendance records.
abstract final class OutsideTimeLabel {
  /// `40 min`, `1 h 5 min`, `2 h`; under a minute reads `under 1 min`.
  static String duration(int seconds) {
    final minutes = seconds ~/ 60;
    if (minutes < 1) return 'under 1 min';
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    if (hours == 0) return '$minutes min';
    return rest == 0 ? '$hours h' : '$hours h $rest min';
  }

  /// `Outside the geofence (unauthorized): 55 min · 2 times`; null when there
  /// is no unauthorized time.
  static String? format({required int seconds, required int count}) {
    if (seconds <= 0 && count <= 0) return null;
    final times = count == 1 ? '1 time' : '$count times';
    return 'Outside the geofence (unauthorized): ${duration(seconds)} · $times';
  }
}

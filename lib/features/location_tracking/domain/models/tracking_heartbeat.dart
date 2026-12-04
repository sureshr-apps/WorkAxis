/// What the phone tells the server in a heartbeat.
enum HeartbeatStatus {
  inside('inside'),
  outside('outside'),

  /// Location is off or unavailable while counting.
  unavailable('unavailable'),

  /// Counting is paused (break or off-site assignment).
  paused('paused');

  const HeartbeatStatus(this.wireValue);

  /// The value the server's `ReportTrackingHeartbeat` expects.
  final String wireValue;
}

/// One "tracking is still running" signal. Best effort: never queued, the next
/// one replaces it.
class TrackingHeartbeat {
  const TrackingHeartbeat({
    required this.status,
    required this.trackingSince,
    this.previousRunEndedAt,
  });

  final HeartbeatStatus status;

  /// When the current continuous run of tracking began.
  final DateTime trackingSince;

  /// When the previous run ended; only on the first heartbeat after a restart.
  final DateTime? previousRunEndedAt;
}

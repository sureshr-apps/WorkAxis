import 'package:workaxis/features/location_tracking/domain/models/geofence.dart';

/// What the tracker needs to follow one open attendance session.
class TrackingRequest {
  const TrackingRequest({
    required this.userId,
    required this.entryId,
    required this.geofence,
    required this.warningMinutes,
    required this.alertMinutes,
    this.heartbeatMinutes = defaultHeartbeatMinutes,
  });

  /// Used when the server policy does not say.
  static const int defaultHeartbeatMinutes = 10;

  final String userId;

  /// The open attendance entry.
  final String entryId;
  final Geofence geofence;
  final int warningMinutes;
  final int alertMinutes;

  /// Minutes between "tracking is still running" heartbeats.
  final int heartbeatMinutes;
}

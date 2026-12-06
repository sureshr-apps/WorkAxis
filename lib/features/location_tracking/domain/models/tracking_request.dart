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

  factory TrackingRequest.fromJson(Map<String, dynamic> json) =>
      TrackingRequest(
        userId: json['userId'] as String,
        entryId: json['entryId'] as String,
        geofence: Geofence.fromJson(
          Map<String, dynamic>.from(json['geofence'] as Map),
        ),
        warningMinutes: json['warningMinutes'] as int,
        alertMinutes: json['alertMinutes'] as int,
        heartbeatMinutes: json['heartbeatMinutes'] as int,
      );

  /// Used when the server policy does not say.
  static const int defaultHeartbeatMinutes = 10;

  /// For handing the request to the background tracker and for saving it.
  Map<String, dynamic> toJson() => {
    'userId': userId,
    'entryId': entryId,
    'geofence': geofence.toJson(),
    'warningMinutes': warningMinutes,
    'alertMinutes': alertMinutes,
    'heartbeatMinutes': heartbeatMinutes,
  };

  final String userId;

  /// The open attendance entry.
  final String entryId;
  final Geofence geofence;
  final int warningMinutes;
  final int alertMinutes;

  /// Minutes between "tracking is still running" heartbeats.
  final int heartbeatMinutes;
}

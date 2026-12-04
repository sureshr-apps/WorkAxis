import 'package:workaxis/features/location_tracking/domain/models/tracking_request.dart';

/// Tracking is due to start but the employee has not yet agreed to it.
class ConsentRequest {
  const ConsentRequest({required this.tracking, required this.onBreak});

  final TrackingRequest tracking;

  /// The session is on a break, so tracking starts paused.
  final bool onBreak;

  /// Minutes outside the branch before the manager is alerted.
  int get alertMinutes => tracking.alertMinutes;
}

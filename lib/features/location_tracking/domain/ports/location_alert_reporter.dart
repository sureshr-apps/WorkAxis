import 'package:workaxis/features/location_tracking/domain/models/pending_report.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_heartbeat.dart';

/// The server refused a report for good (invalid, no longer applicable or
/// unknown); retrying cannot help, so the report is dropped.
class LocationReportRejected implements Exception {
  const LocationReportRejected(this.message);

  final String message;

  @override
  String toString() => 'LocationReportRejected: $message';
}

/// The only channel to the server. Any exception other than
/// [LocationReportRejected] (no network, server error) means "try again
/// later". The alert and return calls are idempotent on the server; heartbeats
/// are best effort and never retried.
abstract interface class LocationAlertReporter {
  /// Reports an outside period that reached the alert time; returns the id of
  /// the alert the server created (or already had).
  Future<String> reportAlert(AlertReport report);

  /// Reports that the employee is back inside after alert [alertId].
  ///
  /// [estimated] is true when the phone could not see the real end.
  Future<void> reportReturn({
    required String alertId,
    required DateTime returnedAt,
    bool estimated = false,
  });

  /// Tells the server tracking is still running. Failures are the caller's to
  /// ignore; nothing is retried.
  Future<void> sendHeartbeat(TrackingHeartbeat heartbeat);
}

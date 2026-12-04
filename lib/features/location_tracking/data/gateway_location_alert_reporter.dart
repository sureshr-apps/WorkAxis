import 'package:workaxis/core/backend/data_gateway.dart';
import 'package:workaxis/core/errors/app_exceptions.dart';
import 'package:workaxis/features/location_tracking/domain/models/pending_report.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_heartbeat.dart';
import 'package:workaxis/features/location_tracking/domain/ports/location_alert_reporter.dart';

/// Reports to the server through the `dataOp` callable
/// (`ReportLocationAlert`, `ReportLocationReturn`, `ReportTrackingHeartbeat`).
class GatewayLocationAlertReporter implements LocationAlertReporter {
  const GatewayLocationAlertReporter(this._gateway);

  static const String alertOp = 'ReportLocationAlert';
  static const String returnOp = 'ReportLocationReturn';
  static const String heartbeatOp = 'ReportTrackingHeartbeat';

  final DataGateway _gateway;

  @override
  Future<String> reportAlert(AlertReport report) async {
    final fix = report.fix;
    final Map<String, dynamic> data;
    try {
      data = await _gateway.call(alertOp, {
        'outsideSince': report.outsideSince.toUtc().toIso8601String(),
        'reason': report.reason.wireValue,
        // Position is all-or-nothing on the server.
        if (fix != null) ...{
          'latitude': fix.latitude,
          'longitude': fix.longitude,
          if (fix.accuracyMeters != null) 'accuracyMeters': fix.accuracyMeters,
        },
      });
    } catch (error) {
      throw _classify(error);
    }
    final alert = data['alert'];
    final id = alert is Map ? alert['id'] : null;
    if (id is! String || id.isEmpty) {
      // An answer we cannot use: retry rather than lose the alert.
      throw const DatabaseException('ReportLocationAlert returned no alert id');
    }
    return id;
  }

  @override
  Future<void> reportReturn({
    required String alertId,
    required DateTime returnedAt,
    bool estimated = false,
  }) async {
    try {
      await _gateway.call(returnOp, {
        'alertId': alertId,
        'returnedAt': returnedAt.toUtc().toIso8601String(),
        if (estimated) 'estimated': true,
      });
    } catch (error) {
      throw _classify(error);
    }
  }

  @override
  Future<void> sendHeartbeat(TrackingHeartbeat heartbeat) async {
    final previous = heartbeat.previousRunEndedAt;
    await _gateway.call(heartbeatOp, {
      'status': heartbeat.status.wireValue,
      'trackingSince': heartbeat.trackingSince.toUtc().toIso8601String(),
      if (previous != null)
        'previousRunEndedAt': previous.toUtc().toIso8601String(),
    });
  }

  /// A report the server refused (invalid, no longer applicable, unknown) can
  /// never succeed, so it is [LocationReportRejected]. Offline, timeouts and
  /// server faults are returned unchanged so the report is retried.
  static Object _classify(Object error) {
    if (error is NotFoundException) {
      return LocationReportRejected(error.message);
    }
    if (error is DatabaseException &&
        (error.message == 'Callable invalid-argument' ||
            error.message == 'Callable failed-precondition')) {
      return LocationReportRejected(error.message);
    }
    return error;
  }
}

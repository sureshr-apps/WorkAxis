import 'dart:developer' as developer;

import 'package:workaxis/core/time/clock.dart';
import 'package:workaxis/features/location_tracking/domain/models/pending_report.dart';
import 'package:workaxis/features/location_tracking/domain/models/report_queue.dart';
import 'package:workaxis/features/location_tracking/domain/ports/location_alert_reporter.dart';

enum DeliveryStatus {
  /// The server accepted the report.
  delivered,

  /// The server refused it for good; it is dropped.
  rejected,

  /// Offline or a server error; it stays queued and is retried later.
  failed,
}

/// The outcome of sending one report.
class DeliveryResult {
  const DeliveryResult(this.report, this.status, {this.alertId});

  final PendingReport report;
  final DeliveryStatus status;

  /// The server's alert id, for a delivered alert.
  final String? alertId;
}

/// Sends one queued report and folds the outcome into the [ReportQueue].
/// Splitting the two lets the caller keep the queue consistent while the
/// network call is in flight.
class LocationReportDispatcher {
  LocationReportDispatcher({required this._reporter, required this._now});

  final LocationAlertReporter _reporter;
  final Now _now;

  /// Delay before the next attempt after [failures] consecutive failures:
  /// 30 s, 1 min, 2 min, 4 min, then 5 min.
  static Duration backoff(int failures) {
    final seconds = 30 * (1 << (failures - 1).clamp(0, 4));
    return Duration(seconds: seconds.clamp(30, 300));
  }

  /// Whether [queue] may be sent now: it has a report and no backoff pending
  /// (unless [force]).
  bool isDue(ReportQueue queue, {bool force = false}) {
    if (queue.isEmpty) return false;
    final retryAt = queue.nextAttemptAt;
    return force || retryAt == null || !_now().isBefore(retryAt);
  }

  /// Sends [report]; [alertId] is the id of its alert, needed by a return.
  Future<DeliveryResult> deliver(
    PendingReport report, {
    String? alertId,
  }) async {
    try {
      switch (report) {
        case AlertReport():
          final id = await _reporter.reportAlert(report);
          return DeliveryResult(report, DeliveryStatus.delivered, alertId: id);
        case ReturnReport():
          if (alertId == null) {
            // Its alert was never accepted, so there is nothing to close.
            return DeliveryResult(report, DeliveryStatus.rejected);
          }
          await _reporter.reportReturn(
            alertId: alertId,
            returnedAt: report.returnedAt,
            estimated: report.estimated,
          );
          return DeliveryResult(report, DeliveryStatus.delivered);
      }
    } on LocationReportRejected catch (error) {
      developer.log(
        'Dropped a rejected location report.',
        name: 'workaxis.location_tracking',
        error: error,
      );
      return DeliveryResult(report, DeliveryStatus.rejected);
    } catch (error, stackTrace) {
      developer.log(
        'Location report not delivered; will retry.',
        name: 'workaxis.location_tracking',
        error: error,
        stackTrace: stackTrace,
      );
      return DeliveryResult(report, DeliveryStatus.failed);
    }
  }

  /// The queue after [result].
  ReportQueue apply(ReportQueue queue, DeliveryResult result) {
    final report = result.report;
    if (result.status == DeliveryStatus.failed) {
      final failures = queue.failures + 1;
      return queue.copyWith(
        failures: failures,
        nextAttemptAt: _now().add(backoff(failures)),
      );
    }
    final key = ReportQueue.keyOf(report.outsideSince);
    final ids = {...queue.alertIds};
    if (report is AlertReport && result.alertId != null) {
      ids[key] = result.alertId!;
    }
    // A finished or refused return leaves nothing to look up.
    if (report is ReturnReport) ids.remove(key);
    return queue
        .remove(report)
        .copyWith(alertIds: ids, failures: 0, clearNextAttempt: true);
  }
}

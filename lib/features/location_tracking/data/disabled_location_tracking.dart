import 'package:workaxis/features/location_tracking/domain/models/pending_report.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_heartbeat.dart';
import 'package:workaxis/features/location_tracking/domain/ports/location_alert_reporter.dart';
import 'package:workaxis/features/location_tracking/domain/ports/location_source.dart';
import 'package:workaxis/features/location_tracking/domain/ports/shift_notifier.dart';

/// Demo-mode location source: never reports a position.
class DisabledLocationSource implements LocationSource {
  const DisabledLocationSource();

  @override
  Stream<RawLocationEvent> events() => const Stream.empty();
}

/// Demo-mode notifier: shows nothing.
class DisabledShiftNotifier implements ShiftNotifier {
  const DisabledShiftNotifier();

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<void> showWarning({
    required String title,
    required String body,
  }) async {}

  @override
  Future<void> showInterruption({
    required String title,
    required String body,
  }) async {}
}

/// Demo-mode reporter: nothing is ever sent.
class DisabledLocationAlertReporter implements LocationAlertReporter {
  const DisabledLocationAlertReporter();

  @override
  Future<String> reportAlert(AlertReport report) async => 'demo';

  @override
  Future<void> reportReturn({
    required String alertId,
    required DateTime returnedAt,
    bool estimated = false,
  }) async {}

  @override
  Future<void> sendHeartbeat(TrackingHeartbeat heartbeat) async {}
}

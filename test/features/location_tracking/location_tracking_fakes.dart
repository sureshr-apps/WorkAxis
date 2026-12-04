import 'dart:async';

import 'package:workaxis/features/location_tracking/domain/models/geofence.dart';
import 'package:workaxis/features/location_tracking/domain/models/pending_report.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_heartbeat.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_request.dart';
import 'package:workaxis/features/location_tracking/domain/ports/location_alert_reporter.dart';
import 'package:workaxis/features/location_tracking/domain/ports/location_source.dart';
import 'package:workaxis/features/location_tracking/domain/ports/shift_notifier.dart';

/// Branch at the origin of the test world; fixes are placed by distance north.
const branchGeofence = Geofence(
  latitude: 12.9716,
  longitude: 77.5946,
  radiusMeters: 150,
);

/// One degree of latitude is about 111,195 m.
const double metersPerDegreeLat = 111195;

LocationFixEvent fixAt(
  double metersNorth, {
  double accuracy = 10,
  bool isMocked = false,
}) => LocationFixEvent(
  latitude: branchGeofence.latitude + metersNorth / metersPerDegreeLat,
  longitude: branchGeofence.longitude,
  accuracyMeters: accuracy,
  isMocked: isMocked,
);

final LocationFixEvent insideFix = fixAt(20);
final LocationFixEvent outsideFix = fixAt(600);
const LocationUnavailableEvent noLocation = LocationUnavailableEvent();

/// A mutable clock the test advances by hand.
class TestClock {
  TestClock([DateTime? start]) : value = start ?? DateTime.utc(2026, 3, 2, 4);

  DateTime value;

  DateTime call() => value;

  void advance(Duration by) => value = value.add(by);
}

TrackingRequest trackingRequest({
  String userId = 'emp-1',
  String entryId = 'entry-1',
  int warningMinutes = 10,
  int alertMinutes = 15,
  int heartbeatMinutes = 10,
}) => TrackingRequest(
  userId: userId,
  entryId: entryId,
  geofence: branchGeofence,
  warningMinutes: warningMinutes,
  alertMinutes: alertMinutes,
  heartbeatMinutes: heartbeatMinutes,
);

/// A location stream the test pushes events into.
class FakeLocationSource implements LocationSource {
  StreamController<RawLocationEvent>? _controller;
  int listenCount = 0;

  bool get isListening => _controller?.hasListener ?? false;

  @override
  Stream<RawLocationEvent> events() {
    listenCount++;
    final controller = StreamController<RawLocationEvent>();
    _controller = controller;
    return controller.stream;
  }

  void emit(RawLocationEvent event) => _controller!.add(event);
}

class FakeShiftNotifier implements ShiftNotifier {
  final List<({String title, String body})> warnings = [];
  final List<({String title, String body})> interruptions = [];
  int permissionRequests = 0;

  @override
  Future<void> showInterruption({
    required String title,
    required String body,
  }) async => interruptions.add((title: title, body: body));

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return true;
  }

  @override
  Future<void> showWarning({
    required String title,
    required String body,
  }) async => warnings.add((title: title, body: body));
}

/// Records every report; can be taken offline or made to refuse reports.
class FakeAlertReporter implements LocationAlertReporter {
  final List<AlertReport> alerts = [];
  final List<({String alertId, DateTime returnedAt})> returns = [];

  /// Every attempt fails like a dropped connection while true.
  bool offline = false;

  /// Throws [LocationReportRejected] instead of accepting alerts / returns.
  bool rejectAlerts = false;
  bool rejectReturns = false;

  int attempts = 0;
  int _nextId = 1;

  @override
  Future<String> reportAlert(AlertReport report) async {
    attempts++;
    if (offline) throw StateError('offline');
    if (rejectAlerts) throw const LocationReportRejected('invalid-argument');
    alerts.add(report);
    return 'alert-${_nextId++}';
  }

  @override
  Future<void> reportReturn({
    required String alertId,
    required DateTime returnedAt,
    bool estimated = false,
  }) async {
    attempts++;
    if (offline) throw StateError('offline');
    if (rejectReturns) throw const LocationReportRejected('not-found');
    returns.add((alertId: alertId, returnedAt: returnedAt));
    if (estimated) estimatedReturns.add(alertId);
  }

  /// Alert ids whose return was sent as an estimate.
  final List<String> estimatedReturns = [];

  /// Heartbeats the "server" received (failed ones are not recorded).
  final List<TrackingHeartbeat> heartbeats = [];

  /// Every heartbeat attempt fails while true.
  bool failHeartbeats = false;
  int heartbeatAttempts = 0;

  @override
  Future<void> sendHeartbeat(TrackingHeartbeat heartbeat) async {
    heartbeatAttempts++;
    if (failHeartbeats) throw StateError('heartbeat failed');
    heartbeats.add(heartbeat);
  }
}

import 'dart:developer' as developer;
import 'dart:ui';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:workaxis/core/backend/data_gateway.dart';
import 'package:workaxis/core/time/clock.dart';
import 'package:workaxis/features/location_tracking/data/background/tracker_links.dart';
import 'package:workaxis/features/location_tracking/data/background/tracker_service_host.dart';
import 'package:workaxis/features/location_tracking/data/gateway_location_alert_reporter.dart';
import 'package:workaxis/features/location_tracking/data/geolocator_location_source.dart';
import 'package:workaxis/features/location_tracking/data/local_shift_notifier.dart';
import 'package:workaxis/features/location_tracking/data/shared_preferences_tracking_storage.dart';
import 'package:workaxis/features/location_tracking/domain/services/shift_location_tracker.dart';
import 'package:workaxis/firebase_options.dart';

/// Entry point of the background service's engine (it outlives the app's
/// screen). Builds a tracker from the same pieces the app uses and hands it to
/// a [TrackerServiceHost].
///
/// Firebase is started here again because this engine has its own Dart
/// isolate; the signed-in user is the one the app signed in (the native
/// Firebase session is shared by the process).
@pragma('vm:entry-point')
Future<void> trackingServiceMain(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();
  final endpoint = _ServiceInstanceEndpoint(service);
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    final storage = const SharedPreferencesTrackingStorage();
    final tracker = ShiftLocationTracker(
      // The service's own foreground notification already keeps the process
      // alive, so geolocator must not start a second one.
      source: const GeolocatorLocationSource(
        useGeolocatorForegroundService: false,
      ),
      notifier: LocalShiftNotifier(),
      storage: storage,
      reporter: GatewayLocationAlertReporter(CallableDataGateway()),
      now: systemNow,
    );
    await TrackerServiceHost(
      tracker: tracker,
      storage: storage,
      endpoint: endpoint,
      now: systemNow,
    ).run();
  } catch (error, stackTrace) {
    developer.log(
      'The location tracking service could not start.',
      name: 'workaxis.location_tracking',
      error: error,
      stackTrace: stackTrace,
    );
    await endpoint.stopService();
  }
}

class _ServiceInstanceEndpoint implements TrackerServiceEndpoint {
  const _ServiceInstanceEndpoint(this._service);

  final ServiceInstance _service;

  @override
  void send(String message, [Map<String, dynamic>? data]) =>
      _service.invoke(message, data);

  @override
  Stream<Map<String, dynamic>?> on(String message) => _service.on(message);

  @override
  Future<void> stopService() => _service.stopSelf();
}

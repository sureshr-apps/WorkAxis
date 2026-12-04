import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:workaxis/features/location_tracking/domain/ports/location_source.dart';

/// [LocationSource] on geolocator's position stream. On Android the stream
/// runs inside geolocator's foreground service (type "location", "while in
/// use" access only), so checks continue with the screen off.
///
/// Failures never end the stream: permission or services being off, or a
/// platform error, emit [LocationUnavailableEvent] and the connection is
/// retried every [checkInterval]. Switching location services off is noticed
/// at once through the service-status stream.
class GeolocatorLocationSource implements LocationSource {
  const GeolocatorLocationSource({
    this.checkInterval = const Duration(seconds: 30),
  });

  /// About how often a position is taken.
  final Duration checkInterval;

  static const String notificationTitle = 'WorkAxis';
  static const String notificationText =
      'WorkAxis is checking your location during your shift';

  @override
  Stream<RawLocationEvent> events() {
    late final StreamController<RawLocationEvent> controller;
    StreamSubscription<Position>? positions;
    StreamSubscription<ServiceStatus>? serviceStatus;
    Timer? retry;
    late final Future<void> Function() connect;

    void emit(RawLocationEvent event) {
      if (!controller.isClosed) controller.add(event);
    }

    Future<void> dropPositions() async {
      final current = positions;
      positions = null;
      await current?.cancel();
    }

    void scheduleRetry() {
      retry?.cancel();
      retry = Timer(checkInterval, () => unawaited(connect()));
    }

    void fail() {
      emit(const LocationUnavailableEvent());
      unawaited(dropPositions());
      scheduleRetry();
    }

    Future<void> connectNow() async {
      retry?.cancel();
      if (controller.isClosed || positions != null) return;
      try {
        final permission = await Geolocator.checkPermission();
        final allowed =
            permission == LocationPermission.whileInUse ||
            permission == LocationPermission.always;
        if (!allowed || !await Geolocator.isLocationServiceEnabled()) {
          fail();
          return;
        }
        positions =
            Geolocator.getPositionStream(
              locationSettings: AndroidSettings(
                accuracy: LocationAccuracy.medium,
                distanceFilter: 0,
                intervalDuration: checkInterval,
                foregroundNotificationConfig:
                    const ForegroundNotificationConfig(
                      notificationTitle: notificationTitle,
                      notificationText: notificationText,
                      notificationChannelName: 'Shift location checks',
                      enableWakeLock: true,
                      setOngoing: true,
                    ),
              ),
            ).listen(
              (position) => emit(
                LocationFixEvent(
                  latitude: position.latitude,
                  longitude: position.longitude,
                  accuracyMeters: position.accuracy,
                  isMocked: position.isMocked,
                ),
              ),
              onError: (Object _) => fail(),
            );
      } catch (_) {
        fail();
      }
    }

    connect = connectNow;
    controller = StreamController<RawLocationEvent>(
      onListen: () {
        serviceStatus = Geolocator.getServiceStatusStream().listen((status) {
          if (status == ServiceStatus.disabled) {
            fail();
          } else {
            unawaited(connect());
          }
        }, onError: (Object _) {});
        unawaited(connect());
      },
      onCancel: () async {
        retry?.cancel();
        await serviceStatus?.cancel();
        await dropPositions();
        await controller.close();
      },
    );
    return controller.stream;
  }
}

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:geolocator/geolocator.dart';
import 'package:workaxis/features/location_tracking/data/location_connection_policy.dart';
import 'package:workaxis/features/location_tracking/domain/ports/location_source.dart';

/// [LocationSource] on geolocator's position stream. On Android the stream
/// runs inside geolocator's foreground service (type "location", "while in
/// use" access only), so checks continue with the screen off.
///
/// The stream is never cancelled just because it reported an error or location
/// services were switched off: cancelling stops the foreground service, and
/// Android refuses to start it again from the background, which would leave
/// tracking dead (and the phone free to freeze the app) until the employee
/// opened it again. Such problems emit [LocationUnavailableEvent] and the
/// stream is replaced only when the app is on screen (see
/// [LocationConnectionPolicy]). The state is looked at again every
/// [checkInterval] and whenever the app returns to the foreground.
class GeolocatorLocationSource implements LocationSource {
  const GeolocatorLocationSource({
    this.checkInterval = const Duration(seconds: 30),
    this.useGeolocatorForegroundService = true,
  });

  /// About how often a position is taken.
  final Duration checkInterval;

  /// Whether geolocator runs the stream inside its own foreground service.
  /// The background tracking service has a foreground service of its own and
  /// has no screen (or lifecycle) at all, so it turns this off: the stream is
  /// then never tied to what the app is showing.
  final bool useGeolocatorForegroundService;

  static const String notificationTitle = 'WorkAxis';
  static const String notificationText =
      'WorkAxis is checking your location during your shift';

  bool get _isForeground {
    if (!useGeolocatorForegroundService) return true;
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  @override
  Stream<RawLocationEvent> events() {
    late final StreamController<RawLocationEvent> controller;
    StreamSubscription<Position>? positions;
    StreamSubscription<ServiceStatus>? serviceStatus;
    AppLifecycleListener? lifecycle;
    Timer? retry;
    var errored = false;
    late final Future<void> Function() reconsider;

    void emit(RawLocationEvent event) {
      if (!controller.isClosed) controller.add(event);
    }

    void scheduleCheck() {
      retry?.cancel();
      retry = Timer(checkInterval, () => unawaited(reconsider()));
    }

    void onFix(Position position) {
      errored = false;
      emit(
        LocationFixEvent(
          latitude: position.latitude,
          longitude: position.longitude,
          accuracyMeters: position.accuracy,
          isMocked: position.isMocked,
        ),
      );
    }

    void onStreamError(Object _) {
      errored = true;
      emit(const LocationUnavailableEvent());
      scheduleCheck();
    }

    StreamSubscription<Position> open() => Geolocator.getPositionStream(
      locationSettings: AndroidSettings(
        accuracy: LocationAccuracy.medium,
        distanceFilter: 0,
        intervalDuration: checkInterval,
        foregroundNotificationConfig: useGeolocatorForegroundService
            ? const ForegroundNotificationConfig(
                notificationTitle: notificationTitle,
                notificationText: notificationText,
                notificationChannelName: 'Shift location checks',
                enableWakeLock: true,
                setOngoing: true,
              )
            : null,
      ),
    ).listen(onFix, onError: onStreamError);

    Future<void> reconsiderNow() async {
      retry?.cancel();
      if (controller.isClosed) return;
      try {
        final permission = await Geolocator.checkPermission();
        final action = LocationConnectionPolicy.decide(
          subscribed: positions != null,
          errored: errored,
          permissionGranted:
              permission == LocationPermission.whileInUse ||
              permission == LocationPermission.always,
          servicesEnabled: await Geolocator.isLocationServiceEnabled(),
          foreground: _isForeground,
        );
        switch (action) {
          case ConnectionAction.keep:
            break;
          case ConnectionAction.reportUnavailable:
            emit(const LocationUnavailableEvent());
          case ConnectionAction.subscribe:
            positions = open();
          case ConnectionAction.resubscribe:
            final old = positions;
            errored = false;
            positions = open();
            await old?.cancel();
        }
      } catch (_) {
        errored = true;
        emit(const LocationUnavailableEvent());
      }
      // Keep looking while something is wrong or the stream is not open yet.
      if (positions == null || errored) scheduleCheck();
    }

    reconsider = reconsiderNow;
    controller = StreamController<RawLocationEvent>(
      onListen: () {
        if (useGeolocatorForegroundService) {
          lifecycle = AppLifecycleListener(
            onResume: () => unawaited(reconsider()),
          );
        }
        serviceStatus = Geolocator.getServiceStatusStream().listen((status) {
          if (status == ServiceStatus.disabled) {
            emit(const LocationUnavailableEvent());
          }
          // Switching services back on may need a new stream; the policy only
          // allows that on screen.
          errored = errored || status == ServiceStatus.disabled;
          unawaited(reconsider());
        }, onError: (Object _) {});
        unawaited(reconsider());
      },
      onCancel: () async {
        retry?.cancel();
        lifecycle?.dispose();
        await serviceStatus?.cancel();
        final current = positions;
        positions = null;
        await current?.cancel();
        await controller.close();
      },
    );
    return controller.stream;
  }
}

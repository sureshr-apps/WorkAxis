/// One raw result from the platform's location stream.
sealed class RawLocationEvent {
  const RawLocationEvent();
}

/// A position fix.
class LocationFixEvent extends RawLocationEvent {
  const LocationFixEvent({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    this.isMocked = false,
  });

  final double latitude;
  final double longitude;
  final double accuracyMeters;

  /// The platform says a mock-location app produced this fix (Android).
  final bool isMocked;
}

/// No position could be had (services off, permission gone, platform error).
class LocationUnavailableEvent extends RawLocationEvent {
  const LocationUnavailableEvent();
}

/// Periodic position checks while a shift is being tracked.
///
/// Listening starts the checks (and, on Android, the foreground service that
/// keeps them going with the screen off); cancelling the subscription stops
/// them. Failures never end the stream: they arrive as
/// [LocationUnavailableEvent]s, repeated at the check interval.
abstract interface class LocationSource {
  Stream<RawLocationEvent> events();
}

import 'dart:math' as math;

import 'package:workaxis/features/location_tracking/domain/models/geofence.dart';
import 'package:workaxis/features/location_tracking/domain/models/location_observation.dart';

/// Judges a raw position against a [Geofence].
abstract final class GeofenceEvaluator {
  /// A fix less accurate than this (larger radius) tells us nothing.
  static const double maxAccuracyMeters = 100;

  static const double _earthRadiusMeters = 6371000;

  /// Great-circle (haversine) distance between two coordinates, in meters.
  static double distanceMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    double rad(double degrees) => degrees * math.pi / 180;
    final dLat = rad(lat2 - lat1);
    final dLon = rad(lon2 - lon1);
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(rad(lat1)) *
            math.cos(rad(lat2)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return _earthRadiusMeters * 2 * math.asin(math.min(1, math.sqrt(a)));
  }

  /// The observation for a fix taken at [at]. Inaccurate fixes are
  /// [ObservationKind.unreliable]; the rest are inside when within the radius.
  static LocationObservation evaluate({
    required Geofence geofence,
    required double latitude,
    required double longitude,
    required double accuracyMeters,
    required DateTime at,
    bool isMocked = false,
  }) {
    // A faked position says nothing about where the phone is, so it is never
    // inside, and it is not kept as the "last known" position.
    if (isMocked) {
      return LocationObservation(at: at, kind: ObservationKind.mocked);
    }
    if (accuracyMeters.isNaN || accuracyMeters > maxAccuracyMeters) {
      return LocationObservation(at: at, kind: ObservationKind.unreliable);
    }
    final distance = distanceMeters(
      geofence.latitude,
      geofence.longitude,
      latitude,
      longitude,
    );
    return LocationObservation(
      at: at,
      kind: distance <= geofence.radiusMeters
          ? ObservationKind.inside
          : ObservationKind.outside,
      fix: KnownFix(
        latitude: latitude,
        longitude: longitude,
        accuracyMeters: accuracyMeters,
      ),
    );
  }

  /// The observation for "no position available" at [at].
  static LocationObservation unavailable(DateTime at) =>
      LocationObservation(at: at, kind: ObservationKind.unavailable);
}

import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/location_tracking/domain/models/location_observation.dart';
import 'package:workaxis/features/location_tracking/domain/services/geofence_evaluator.dart';

import 'location_tracking_fakes.dart';

void main() {
  final at = DateTime.utc(2026, 3, 2, 4);

  LocationObservation evaluate(double metersNorth, {double accuracy = 10}) {
    final fix = fixAt(metersNorth, accuracy: accuracy);
    return GeofenceEvaluator.evaluate(
      geofence: branchGeofence,
      latitude: fix.latitude,
      longitude: fix.longitude,
      accuracyMeters: fix.accuracyMeters,
      at: at,
    );
  }

  group('GeofenceEvaluator', () {
    test('measures haversine distance', () {
      final meters = GeofenceEvaluator.distanceMeters(
        12.9716,
        77.5946,
        12.9716 + 1000 / metersPerDegreeLat,
        77.5946,
      );
      expect(meters, closeTo(1000, 1));
    });

    test('a fix within the radius is inside, beyond it outside', () {
      expect(evaluate(100).kind, ObservationKind.inside);
      expect(evaluate(200).kind, ObservationKind.outside);
    });

    test('a fix on the radius is inside', () {
      expect(evaluate(149.9).kind, ObservationKind.inside);
    });

    test('a fix worse than 100 m is ignored, even when far away', () {
      final observation = evaluate(900, accuracy: 100.5);
      expect(observation.kind, ObservationKind.unreliable);
      expect(observation.fix, isNull);
    });

    test('a fix of exactly 100 m is still used', () {
      expect(evaluate(900, accuracy: 100).kind, ObservationKind.outside);
    });

    test('unavailable counts as outside with reason locationOff', () {
      final observation = GeofenceEvaluator.unavailable(at);
      expect(observation.isOutside, isTrue);
      expect(observation.reason.wireValue, 'locationOff');
    });
  });
}

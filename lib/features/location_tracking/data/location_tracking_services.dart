import 'package:workaxis/core/time/clock.dart';
import 'package:workaxis/features/location_tracking/data/disabled_location_tracking.dart';
import 'package:workaxis/features/location_tracking/data/memory_tracking_storage.dart';
import 'package:workaxis/features/location_tracking/domain/ports/location_alert_reporter.dart';
import 'package:workaxis/features/location_tracking/domain/ports/location_source.dart';
import 'package:workaxis/features/location_tracking/domain/ports/shift_notifier.dart';
import 'package:workaxis/features/location_tracking/domain/ports/shift_tracking.dart';
import 'package:workaxis/features/location_tracking/domain/ports/tracking_storage.dart';
import 'package:workaxis/features/location_tracking/domain/services/shift_location_tracker.dart';

/// The platform pieces shift location tracking runs on, chosen once by the
/// backend factory (real device services or the demo-mode stand-ins).
class LocationTrackingServices {
  const LocationTrackingServices({
    required this.source,
    required this.notifier,
    required this.storage,
    required this.reporter,
    required this.isSupported,
    required this.now,
    this.backgroundTracker,
  });

  /// Demo mode and tests: tracking never starts and nothing leaves the app.
  factory LocationTrackingServices.disabled({Now? now}) =>
      LocationTrackingServices(
        source: const DisabledLocationSource(),
        notifier: const DisabledShiftNotifier(),
        storage: MemoryTrackingStorage(),
        reporter: const DisabledLocationAlertReporter(),
        isSupported: false,
        now: now ?? systemNow,
      );

  final LocationSource source;
  final ShiftNotifier notifier;
  final TrackingStorage storage;
  final LocationAlertReporter reporter;

  /// Tracking runs on Android only; elsewhere it is a no-op.
  final bool isSupported;

  /// The clock all tracking timers use.
  final Now now;

  /// Tracking that runs in the Android background service. When set, the app
  /// only talks to it; [source], [reporter] and the tracker's own storage are
  /// then used by the service, not by the app's engine.
  final ShiftTracking? backgroundTracker;

  /// The tracker the app talks to: the background one when there is one, else
  /// a tracker running right here (demo mode and tests).
  ShiftTracking createTracker() =>
      backgroundTracker ??
      ShiftLocationTracker(
        source: source,
        notifier: notifier,
        storage: storage,
        reporter: reporter,
        now: now,
      );
}

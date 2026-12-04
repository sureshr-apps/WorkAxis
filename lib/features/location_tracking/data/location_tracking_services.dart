import 'package:workaxis/core/time/clock.dart';
import 'package:workaxis/features/location_tracking/data/disabled_location_tracking.dart';
import 'package:workaxis/features/location_tracking/data/memory_tracking_storage.dart';
import 'package:workaxis/features/location_tracking/domain/ports/location_alert_reporter.dart';
import 'package:workaxis/features/location_tracking/domain/ports/location_source.dart';
import 'package:workaxis/features/location_tracking/domain/ports/shift_notifier.dart';
import 'package:workaxis/features/location_tracking/domain/ports/tracking_storage.dart';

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
}

import 'package:flutter/foundation.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_request.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_state.dart';

/// What the app asks of shift location tracking: follow a session, pause it,
/// stop it, and read how it is doing.
///
/// `ShiftLocationTracker` does the work in the process that owns it. On Android
/// the app talks to a tracker that lives in a background service instead, so
/// tracking carries on when the screen (and its Flutter engine) is gone.
abstract interface class ShiftTracking implements Listenable {
  /// Whether a session is being followed.
  bool get isTracking;

  /// The session being followed, if any.
  String? get trackedEntryId;

  /// Whether counting is paused (break or off-site assignment).
  bool get isPaused;

  /// The latest position check came from a mock-location app.
  bool get isFakeLocationDetected;

  /// Message to show once after tracking resumed from a long interruption.
  String? get interruptionNotice;

  /// Marks the interruption notice as shown.
  void clearInterruptionNotice();

  /// Completes when everything requested so far is done. For tests.
  Future<void> get idle;

  /// Starts following [request]'s session, or refreshes its settings when it is
  /// already followed. [pausedFor] starts the run already paused.
  Future<void> start(TrackingRequest request, {PauseReason? pausedFor});

  Future<void> pause(PauseReason reason);

  Future<void> resume(PauseReason reason);

  /// Ends tracking (check-out, session closed, sign-out).
  Future<void> stop();

  /// The app came back to the foreground: retry waiting reports at once.
  Future<void> onAppResumed();

  void dispose();
}

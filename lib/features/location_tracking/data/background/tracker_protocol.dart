/// Messages between the app (UI engine) and the tracker running in the Android
/// background service (its own engine). Everything crosses as JSON.
abstract final class TrackerMessages {
  // App -> service.
  /// "Are you there?" The service answers with [ready].
  static const String hello = 'tracker.hello';
  static const String start = 'tracker.start';
  static const String pause = 'tracker.pause';
  static const String resume = 'tracker.resume';
  static const String stop = 'tracker.stop';
  static const String appResumed = 'tracker.app_resumed';
  static const String clearNotice = 'tracker.clear_notice';

  // Service -> app.
  /// The service is listening for commands; carries a [TrackerSnapshot].
  static const String ready = 'tracker.ready';

  /// How tracking stands now; sent after every change.
  static const String snapshot = 'tracker.snapshot';
}

/// How tracking stands in the service, as the app shows it.
class TrackerSnapshot {
  const TrackerSnapshot({
    this.tracking = false,
    this.entryId,
    this.paused = false,
    this.fakeLocation = false,
    this.interruptionNotice,
  });

  factory TrackerSnapshot.fromJson(Map<String, dynamic>? json) {
    if (json == null) return idle;
    return TrackerSnapshot(
      tracking: json['tracking'] == true,
      entryId: json['entryId'] as String?,
      paused: json['paused'] == true,
      fakeLocation: json['fakeLocation'] == true,
      interruptionNotice: json['interruptionNotice'] as String?,
    );
  }

  static const TrackerSnapshot idle = TrackerSnapshot();

  final bool tracking;
  final String? entryId;
  final bool paused;
  final bool fakeLocation;
  final String? interruptionNotice;

  Map<String, dynamic> toJson() => {
    'tracking': tracking,
    'entryId': entryId,
    'paused': paused,
    'fakeLocation': fakeLocation,
    'interruptionNotice': interruptionNotice,
  };

  TrackerSnapshot withoutNotice() => TrackerSnapshot(
    tracking: tracking,
    entryId: entryId,
    paused: paused,
    fakeLocation: fakeLocation,
  );
}

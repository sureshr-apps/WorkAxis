/// Tiny persistent string store for tracking state, the report queue and the
/// consent record. Values must survive the app being killed.
abstract interface class TrackingStorage {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> remove(String key);
}

/// Storage keys, one set per user so accounts never share state.
abstract final class TrackingStorageKeys {
  static String state(String userId) => 'location_tracking.state.$userId';

  static String queue(String userId) => 'location_tracking.queue.$userId';

  static String consent(String userId) => 'location_tracking.consent.$userId';

  /// The session whose consent prompt the employee declined.
  static String declined(String userId) => 'location_tracking.declined.$userId';

  /// The request the background tracker is following, so it can carry on when
  /// the system restarts it without the app. One at a time: a phone follows a
  /// single session.
  static const String serviceRequest = 'location_tracking.service_request';
}

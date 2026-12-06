/// The app's end of the link to the tracker service.
abstract interface class TrackerChannel {
  /// Whether the Android service is running (its engine may still be starting).
  Future<bool> isServiceRunning();

  /// Starts the service. It answers with `TrackerMessages.ready` once it is
  /// listening.
  Future<void> startService();

  void send(String message, [Map<String, dynamic>? data]);

  Stream<Map<String, dynamic>?> on(String message);
}

/// The service's end of the link.
abstract interface class TrackerServiceEndpoint {
  void send(String message, [Map<String, dynamic>? data]);

  Stream<Map<String, dynamic>?> on(String message);

  /// Ends the service and removes its notification.
  Future<void> stopService();
}

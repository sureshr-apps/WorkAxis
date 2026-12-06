/// What the location source should do about its position stream.
enum ConnectionAction {
  /// Leave the stream as it is.
  keep,

  /// Say that no position can be had (permission or location services are off)
  /// and look again later; the stream is not touched.
  reportUnavailable,

  /// Open the position stream (which starts the Android foreground service).
  subscribe,

  /// Replace a stream that reported an error with a fresh one.
  resubscribe,
}

/// When the position stream may be opened or replaced.
///
/// On Android the foreground service that keeps tracking alive with the screen
/// off can only be started while the app is on screen. Cancelling the stream
/// stops that service, and opening a new one from the background is refused, so
/// a stream is only ever replaced in the foreground and is never cancelled
/// merely because it reported an error: the old one keeps running until a new
/// one can safely take over.
abstract final class LocationConnectionPolicy {
  static ConnectionAction decide({
    required bool subscribed,
    required bool errored,
    required bool permissionGranted,
    required bool servicesEnabled,
    required bool foreground,
  }) {
    if (!permissionGranted || !servicesEnabled) {
      return ConnectionAction.reportUnavailable;
    }
    if (!subscribed) {
      return foreground ? ConnectionAction.subscribe : ConnectionAction.keep;
    }
    if (errored && foreground) return ConnectionAction.resubscribe;
    return ConnectionAction.keep;
  }
}

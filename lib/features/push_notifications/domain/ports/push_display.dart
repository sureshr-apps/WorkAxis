import 'package:workaxis/features/push_notifications/domain/models/push_message.dart';

/// Shows push messages that arrive while the app is open (the system only
/// shows them itself when the app is in the background).
abstract interface class PushDisplay {
  /// Creates the notification channel the server targets.
  Future<void> prepare();

  /// Shows [message] as a local notification carrying its route.
  Future<void> show(PushMessage message);

  /// Routes of notifications the user tapped while the app was running.
  Stream<String> get taps;
}

import 'package:workaxis/features/push_notifications/domain/models/push_message.dart';

/// The push transport (Firebase Cloud Messaging on Android).
abstract interface class PushMessaging {
  /// One-time setup at app start (background handler registration).
  Future<void> prepare();

  /// Asks for the notification permission where the OS requires it. Returns
  /// whether notifications may be shown. A denial is not an error.
  Future<bool> requestPermission();

  /// This device's push token, or null when none is available.
  Future<String?> getToken();

  /// Emits a new token whenever the transport rotates it.
  Stream<String> get onTokenRefresh;

  /// Messages received while the app is in the foreground.
  Stream<PushMessage> get onForegroundMessage;

  /// The user tapped a notification while the app was in the background.
  Stream<PushMessage> get onOpenedFromBackground;

  /// The notification that started the app from a terminated state, if any.
  Future<PushMessage?> getInitialMessage();
}

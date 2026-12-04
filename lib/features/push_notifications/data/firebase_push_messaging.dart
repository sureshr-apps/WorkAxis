import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:workaxis/features/push_notifications/domain/models/push_message.dart';
import 'package:workaxis/features/push_notifications/domain/ports/push_messaging.dart';

/// Registered with Firebase as the background handler. Messages with a
/// notification payload are shown by the system itself, so there is nothing to
/// do; the handler exists so the plugin can deliver them while the app is not
/// running.
@pragma('vm:entry-point')
Future<void> pushBackgroundHandler(RemoteMessage message) async {}

/// [PushMessaging] on Firebase Cloud Messaging.
class FirebasePushMessaging implements PushMessaging {
  FirebasePushMessaging({FirebaseMessaging? messaging})
    : _customMessaging = messaging;

  final FirebaseMessaging? _customMessaging;

  /// Resolved lazily so building the repository graph does not require an
  /// initialised Firebase app.
  FirebaseMessaging get _messaging =>
      _customMessaging ?? FirebaseMessaging.instance;

  @override
  Future<void> prepare() async {
    FirebaseMessaging.onBackgroundMessage(pushBackgroundHandler);
  }

  @override
  Future<bool> requestPermission() async {
    final settings = await _messaging.requestPermission();
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  // getToken/onTokenRefresh are deprecated in favour of the Firebase
  // Installation ID API, but the server sends to classic FCM registration
  // tokens (the `token` field of the FCM send API), which only these return.
  // ignore_for_file: deprecated_member_use

  @override
  Future<String?> getToken() => _messaging.getToken();

  @override
  Stream<String> get onTokenRefresh => _messaging.onTokenRefresh;

  @override
  Stream<PushMessage> get onForegroundMessage =>
      FirebaseMessaging.onMessage.map(_toMessage);

  @override
  Stream<PushMessage> get onOpenedFromBackground =>
      FirebaseMessaging.onMessageOpenedApp.map(_toMessage);

  @override
  Future<PushMessage?> getInitialMessage() async {
    final message = await _messaging.getInitialMessage();
    return message == null ? null : _toMessage(message);
  }

  static PushMessage _toMessage(RemoteMessage message) {
    final data = message.data;
    final type = data['type'];
    final route = data['route'];
    return PushMessage(
      title: message.notification?.title ?? '',
      body: message.notification?.body ?? '',
      type: type is String ? type : null,
      route: route is String ? route : null,
    );
  }
}

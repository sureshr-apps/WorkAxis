import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workaxis/core/notifications/local_notifications_host.dart';
import 'package:workaxis/features/push_notifications/domain/models/push_message.dart';
import 'package:workaxis/features/push_notifications/domain/ports/push_display.dart';

/// [PushDisplay] showing local Android notifications on the `workaxis_alerts`
/// channel that the server's push messages target.
class LocalPushDisplay implements PushDisplay {
  LocalPushDisplay(this._host);

  /// Must match `android.notification.channelId` sent by the server and the
  /// default channel declared in the Android manifest.
  static const String channelId = 'workaxis_alerts';
  static const String channelName = 'WorkAxis alerts';

  static const int _firstId = 5000;
  static const int _lastId = 5999;

  final LocalNotificationsHost _host;
  int _nextId = _firstId;

  @override
  Stream<String> get taps => _host.taps;

  @override
  Future<void> prepare() async {
    await _host.ensureInitialized();
    await _host.android?.createNotificationChannel(
      const AndroidNotificationChannel(
        channelId,
        channelName,
        description: 'Attendance, leave, return and location alerts.',
        importance: Importance.high,
      ),
    );
  }

  @override
  Future<void> show(PushMessage message) async {
    await _host.ensureInitialized();
    // Distinct ids so alerts stack; the range stays clear of the location
    // warning ids.
    final id = _nextId;
    _nextId = _nextId >= _lastId ? _firstId : _nextId + 1;
    await _host.plugin.show(
      id: id,
      title: message.title,
      body: message.body,
      payload: message.route,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          channelName,
          importance: Importance.high,
          priority: Priority.high,
          styleInformation: BigTextStyleInformation(message.body),
        ),
      ),
    );
  }
}

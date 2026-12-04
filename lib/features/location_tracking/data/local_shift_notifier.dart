import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workaxis/core/notifications/local_notifications_host.dart';
import 'package:workaxis/features/location_tracking/domain/ports/shift_notifier.dart';

/// [ShiftNotifier] showing a local Android notification (no server involved).
class LocalShiftNotifier implements ShiftNotifier {
  LocalShiftNotifier({LocalNotificationsHost? host})
    : _host = host ?? LocalNotificationsHost();

  static const String _channelId = 'location_warnings';
  static const int _warningNotificationId = 4101;
  static const int _interruptionNotificationId = 4102;

  final LocalNotificationsHost _host;

  Future<void> _ensureInitialized() => _host.ensureInitialized();

  AndroidFlutterLocalNotificationsPlugin? get _android => _host.android;

  @override
  Future<bool> requestPermission() async {
    await _ensureInitialized();
    return await _android?.requestNotificationsPermission() ?? false;
  }

  @override
  Future<void> showWarning({required String title, required String body}) =>
      _show(_warningNotificationId, title, body);

  @override
  Future<void> showInterruption({
    required String title,
    required String body,
  }) => _show(_interruptionNotificationId, title, body);

  Future<void> _show(int id, String title, String body) async {
    await _ensureInitialized();
    await _host.plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          'Location warnings',
          channelDescription:
              'Warns you when you have been outside the branch for a while.',
          importance: Importance.high,
          priority: Priority.high,
          styleInformation: BigTextStyleInformation(body),
        ),
      ),
    );
  }
}

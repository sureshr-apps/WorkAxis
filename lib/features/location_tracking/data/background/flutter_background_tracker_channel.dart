import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workaxis/core/notifications/local_notifications_host.dart';
import 'package:workaxis/features/location_tracking/data/background/tracker_links.dart';
import 'package:workaxis/features/location_tracking/data/background/tracking_service_main.dart';

/// [TrackerChannel] over `flutter_background_service` (Android).
class FlutterBackgroundTrackerChannel implements TrackerChannel {
  FlutterBackgroundTrackerChannel({
    required this._notifications,
    FlutterBackgroundService? service,
  }) : _service = service ?? FlutterBackgroundService();

  static const String notificationChannelId = 'workaxis_shift_tracking';
  static const int notificationId = 4103;
  static const String notificationTitle = 'WorkAxis';
  static const String notificationText =
      'WorkAxis is checking your location during your shift';

  final LocalNotificationsHost _notifications;
  final FlutterBackgroundService _service;
  Future<void>? _configured;

  /// The service needs its notification channel before it can go foreground.
  Future<void> _configure() => _configured ??= () async {
    await _notifications.ensureInitialized();
    await _notifications.android?.createNotificationChannel(
      const AndroidNotificationChannel(
        notificationChannelId,
        'Shift location checks',
        description:
            'Shown while WorkAxis checks your location during a shift.',
        importance: Importance.low,
      ),
    );
    await _service.configure(
      androidConfiguration: AndroidConfiguration(
        onStart: trackingServiceMain,
        autoStart: false,
        autoStartOnBoot: true,
        isForegroundMode: true,
        notificationChannelId: notificationChannelId,
        initialNotificationTitle: notificationTitle,
        initialNotificationContent: notificationText,
        foregroundServiceNotificationId: notificationId,
        foregroundServiceTypes: [AndroidForegroundType.location],
      ),
      iosConfiguration: IosConfiguration(),
    );
  }();

  @override
  Future<bool> isServiceRunning() async {
    await _configure();
    return _service.isRunning();
  }

  @override
  Future<void> startService() async {
    await _configure();
    await _service.startService();
  }

  @override
  void send(String message, [Map<String, dynamic>? data]) =>
      _service.invoke(message, data);

  @override
  Stream<Map<String, dynamic>?> on(String message) => _service.on(message);
}

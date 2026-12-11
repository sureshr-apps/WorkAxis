import 'dart:async';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// The one `flutter_local_notifications` plugin instance of the app.
///
/// The plugin must be initialised exactly once; features that show local
/// notifications (location warnings, push messages received in the foreground)
/// share this host instead of initialising their own copy.
class LocalNotificationsHost {
  LocalNotificationsHost({FlutterLocalNotificationsPlugin? plugin})
    : plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin plugin;
  final StreamController<String> _taps = StreamController<String>.broadcast();
  Future<void>? _initialized;

  /// Payloads of notifications the user tapped while the app was running.
  Stream<String> get taps => _taps.stream;

  AndroidFlutterLocalNotificationsPlugin? get android => plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  /// Initialises the plugin on first use; later calls reuse the same future.
  Future<void> ensureInitialized() => _initialized ??= plugin.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    ),
    onDidReceiveNotificationResponse: (response) {
      final payload = response.payload;
      if (payload != null && payload.isNotEmpty) _taps.add(payload);
    },
  );

  /// Closes the tap stream controller when tearing down the host.
  Future<void> dispose() => _taps.close();
}

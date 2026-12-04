import 'package:workaxis/core/backend/data_gateway.dart';
import 'package:workaxis/core/notifications/local_notifications_host.dart';
import 'package:workaxis/features/push_notifications/data/disabled_push_notifications.dart';
import 'package:workaxis/features/push_notifications/data/firebase_push_messaging.dart';
import 'package:workaxis/features/push_notifications/data/gateway_device_token_registry.dart';
import 'package:workaxis/features/push_notifications/data/local_push_display.dart';
import 'package:workaxis/features/push_notifications/data/shared_preferences_push_registration_store.dart';
import 'package:workaxis/features/push_notifications/domain/ports/device_token_registry.dart';
import 'package:workaxis/features/push_notifications/domain/ports/push_display.dart';
import 'package:workaxis/features/push_notifications/domain/ports/push_messaging.dart';
import 'package:workaxis/features/push_notifications/domain/ports/push_registration_store.dart';

/// The pieces push notifications run on, chosen once by the backend factory
/// (real Firebase services on Android, stand-ins everywhere else).
class PushNotificationServices {
  const PushNotificationServices({
    required this.messaging,
    required this.display,
    required this.registry,
    required this.store,
    required this.isSupported,
  });

  /// Demo mode, web, other platforms and tests: nothing is sent or shown.
  factory PushNotificationServices.disabled() => PushNotificationServices(
    messaging: const DisabledPushMessaging(),
    display: const DisabledPushDisplay(),
    registry: const DisabledDeviceTokenRegistry(),
    store: MemoryPushRegistrationStore(),
    isSupported: false,
  );

  /// Firebase Cloud Messaging for the signed-in customer, over [gateway].
  /// Returns the [disabled] bundle unless [isAndroid].
  factory PushNotificationServices.firebase({
    required DataGateway gateway,
    required LocalNotificationsHost notifications,
    required bool isAndroid,
  }) {
    if (!isAndroid) return PushNotificationServices.disabled();
    return PushNotificationServices(
      messaging: FirebasePushMessaging(),
      display: LocalPushDisplay(notifications),
      registry: GatewayDeviceTokenRegistry(gateway),
      store: const SharedPreferencesPushRegistrationStore(),
      isSupported: true,
    );
  }

  final PushMessaging messaging;
  final PushDisplay display;
  final DeviceTokenRegistry registry;
  final PushRegistrationStore store;

  /// Push runs on Android only; elsewhere the controller does nothing.
  final bool isSupported;
}

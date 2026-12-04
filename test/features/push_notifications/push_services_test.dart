import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/app/bootstrap/backend_factory.dart';
import 'package:workaxis/core/backend/data_gateway.dart';
import 'package:workaxis/core/notifications/local_notifications_host.dart';
import 'package:workaxis/features/push_notifications/data/disabled_push_notifications.dart';
import 'package:workaxis/features/push_notifications/data/firebase_push_messaging.dart';
import 'package:workaxis/features/push_notifications/data/gateway_device_token_registry.dart';
import 'package:workaxis/features/push_notifications/data/push_notification_services.dart';

class _RecordingGateway implements DataGateway {
  final List<(String, Map<String, dynamic>)> calls = [];

  @override
  Future<Map<String, dynamic>> call(
    String op, [
    Map<String, dynamic> vars = const {},
  ]) async {
    calls.add((op, vars));
    return {'registered': true};
  }
}

void main() {
  test('registry sends the token with platform android', () async {
    final gateway = _RecordingGateway();
    final registry = GatewayDeviceTokenRegistry(gateway);
    await registry.register('abc');
    await registry.unregister('abc');
    expect(gateway.calls[0].$1, 'RegisterDeviceToken');
    expect(gateway.calls[0].$2, {'token': 'abc', 'platform': 'android'});
    expect(gateway.calls[1].$1, 'UnregisterDeviceToken');
    expect(gateway.calls[1].$2, {'token': 'abc'});
  });

  test('Firebase services are used on Android', () {
    final services = PushNotificationServices.firebase(
      gateway: _RecordingGateway(),
      notifications: LocalNotificationsHost(),
      isAndroid: true,
    );
    expect(services.isSupported, isTrue);
    expect(services.messaging, isA<FirebasePushMessaging>());
    expect(services.registry, isA<GatewayDeviceTokenRegistry>());
  });

  test('web and other platforms get the disabled implementation', () {
    final services = PushNotificationServices.firebase(
      gateway: _RecordingGateway(),
      notifications: LocalNotificationsHost(),
      isAndroid: false,
    );
    expect(services.isSupported, isFalse);
    expect(services.messaging, isA<DisabledPushMessaging>());
    expect(services.display, isA<DisabledPushDisplay>());
    expect(services.registry, isA<DisabledDeviceTokenRegistry>());
  });

  test('demo mode gets the disabled implementation', () {
    final services = BackendFactory.createMockRepositories(delay: Duration.zero)
        .pushNotifications;
    expect(services.isSupported, isFalse);
    expect(services.messaging, isA<DisabledPushMessaging>());
  });
}

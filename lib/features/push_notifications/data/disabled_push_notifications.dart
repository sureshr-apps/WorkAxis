import 'package:workaxis/features/push_notifications/domain/models/push_message.dart';
import 'package:workaxis/features/push_notifications/domain/models/push_registration.dart';
import 'package:workaxis/features/push_notifications/domain/ports/device_token_registry.dart';
import 'package:workaxis/features/push_notifications/domain/ports/push_display.dart';
import 'package:workaxis/features/push_notifications/domain/ports/push_messaging.dart';
import 'package:workaxis/features/push_notifications/domain/ports/push_registration_store.dart';

/// Demo mode, web and non-Android platforms: no push transport.
class DisabledPushMessaging implements PushMessaging {
  const DisabledPushMessaging();

  @override
  Future<void> prepare() async {}

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<String?> getToken() async => null;

  @override
  Stream<String> get onTokenRefresh => const Stream.empty();

  @override
  Stream<PushMessage> get onForegroundMessage => const Stream.empty();

  @override
  Stream<PushMessage> get onOpenedFromBackground => const Stream.empty();

  @override
  Future<PushMessage?> getInitialMessage() async => null;
}

class DisabledPushDisplay implements PushDisplay {
  const DisabledPushDisplay();

  @override
  Future<void> prepare() async {}

  @override
  Future<void> show(PushMessage message) async {}

  @override
  Stream<String> get taps => const Stream.empty();
}

class DisabledDeviceTokenRegistry implements DeviceTokenRegistry {
  const DisabledDeviceTokenRegistry();

  @override
  Future<void> register(String token) async {}

  @override
  Future<void> unregister(String token) async {}
}

/// In-memory store for the disabled bundle and tests.
class MemoryPushRegistrationStore implements PushRegistrationStore {
  PushRegistration? _value;

  @override
  Future<PushRegistration?> read() async => _value;

  @override
  Future<void> write(PushRegistration registration) async =>
      _value = registration;

  @override
  Future<void> clear() async => _value = null;
}

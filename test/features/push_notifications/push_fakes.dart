import 'dart:async';

import 'package:workaxis/features/push_notifications/data/disabled_push_notifications.dart';
import 'package:workaxis/features/push_notifications/data/push_notification_services.dart';
import 'package:workaxis/features/push_notifications/domain/models/push_message.dart';
import 'package:workaxis/features/push_notifications/domain/ports/device_token_registry.dart';
import 'package:workaxis/features/push_notifications/domain/ports/push_display.dart';
import 'package:workaxis/features/push_notifications/domain/ports/push_messaging.dart';

class FakePushMessaging implements PushMessaging {
  bool permissionGranted = true;
  String? token = 'token-1';
  PushMessage? initialMessage;
  int permissionRequests = 0;
  bool prepared = false;
  final tokenRefresh = StreamController<String>.broadcast();
  final foreground = StreamController<PushMessage>.broadcast();
  final opened = StreamController<PushMessage>.broadcast();

  @override
  Future<void> prepare() async => prepared = true;

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return permissionGranted;
  }

  @override
  Future<String?> getToken() async => token;

  @override
  Stream<String> get onTokenRefresh => tokenRefresh.stream;

  @override
  Stream<PushMessage> get onForegroundMessage => foreground.stream;

  @override
  Stream<PushMessage> get onOpenedFromBackground => opened.stream;

  @override
  Future<PushMessage?> getInitialMessage() async => initialMessage;
}

class FakePushDisplay implements PushDisplay {
  bool prepared = false;
  final List<PushMessage> shown = [];
  final tapStream = StreamController<String>.broadcast();

  @override
  Future<void> prepare() async => prepared = true;

  @override
  Future<void> show(PushMessage message) async => shown.add(message);

  @override
  Stream<String> get taps => tapStream.stream;
}

class FakeDeviceTokenRegistry implements DeviceTokenRegistry {
  final List<String> registered = [];
  final List<String> unregistered = [];
  bool failRegister = false;
  bool failUnregister = false;

  @override
  Future<void> register(String token) async {
    if (failRegister) throw StateError('offline');
    registered.add(token);
  }

  @override
  Future<void> unregister(String token) async {
    if (failUnregister) throw StateError('offline');
    unregistered.add(token);
  }
}

/// Everything a controller needs, with fakes the test can drive.
class PushFixture {
  PushFixture({bool isSupported = true}) {
    services = PushNotificationServices(
      messaging: messaging,
      display: display,
      registry: registry,
      store: store,
      isSupported: isSupported,
    );
  }

  final messaging = FakePushMessaging();
  final display = FakePushDisplay();
  final registry = FakeDeviceTokenRegistry();
  final store = MemoryPushRegistrationStore();
  late final PushNotificationServices services;
}

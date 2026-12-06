import 'dart:async';

import 'package:workaxis/features/location_tracking/data/background/tracker_links.dart';

typedef FakeTrackerMessage = ({String name, Map<String, dynamic>? data});

/// An in-memory stand-in for the link between the app and the background
/// service: [app] is the app's end, [service] the service's.
class FakeTrackerBus {
  final StreamController<FakeTrackerMessage> _toService =
      StreamController<FakeTrackerMessage>.broadcast(sync: true);
  final StreamController<FakeTrackerMessage> _toApp =
      StreamController<FakeTrackerMessage>.broadcast(sync: true);

  /// Everything each side sent, in order.
  final List<FakeTrackerMessage> sentByApp = [];
  final List<FakeTrackerMessage> sentByService = [];

  late final FakeAppChannel app = FakeAppChannel._(this);
  late final FakeServiceEndpoint service = FakeServiceEndpoint._(this);

  bool serviceRunning = false;
  int startCalls = 0;
  int stopCalls = 0;

  /// Called when the app starts the service; a test uses it to bring up the
  /// service side (a host) the way the real engine would.
  void Function()? onServiceStart;

  List<String> namesSentByApp() => [for (final m in sentByApp) m.name];

  Map<String, dynamic>? lastSentByApp(String name) {
    for (final message in sentByApp.reversed) {
      if (message.name == name) return message.data;
    }
    return null;
  }

  Future<void> close() async {
    await _toService.close();
    await _toApp.close();
  }
}

class FakeAppChannel implements TrackerChannel {
  FakeAppChannel._(this._bus);

  final FakeTrackerBus _bus;

  @override
  Future<bool> isServiceRunning() async => _bus.serviceRunning;

  @override
  Future<void> startService() async {
    _bus.startCalls++;
    _bus.serviceRunning = true;
    _bus.onServiceStart?.call();
  }

  @override
  void send(String message, [Map<String, dynamic>? data]) {
    _bus.sentByApp.add((name: message, data: data));
    _bus._toService.add((name: message, data: data));
  }

  @override
  Stream<Map<String, dynamic>?> on(String message) =>
      _bus._toApp.stream.where((m) => m.name == message).map((m) => m.data);
}

class FakeServiceEndpoint implements TrackerServiceEndpoint {
  FakeServiceEndpoint._(this._bus);

  final FakeTrackerBus _bus;

  @override
  void send(String message, [Map<String, dynamic>? data]) {
    _bus.sentByService.add((name: message, data: data));
    _bus._toApp.add((name: message, data: data));
  }

  @override
  Stream<Map<String, dynamic>?> on(String message) =>
      _bus._toService.stream.where((m) => m.name == message).map((m) => m.data);

  @override
  Future<void> stopService() async {
    _bus.stopCalls++;
    _bus.serviceRunning = false;
  }
}

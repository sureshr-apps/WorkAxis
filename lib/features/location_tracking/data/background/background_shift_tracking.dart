import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:workaxis/features/location_tracking/data/background/tracker_links.dart';
import 'package:workaxis/features/location_tracking/data/background/tracker_protocol.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_request.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_state.dart';
import 'package:workaxis/features/location_tracking/domain/ports/shift_tracking.dart';

/// [ShiftTracking] for the app: the tracker itself runs in the background
/// service, in its own engine, so closing the screen or swiping the app away
/// does not stop it. This only sends the service its commands and mirrors how
/// it says tracking stands.
///
/// Disposing it leaves the service running on purpose: it belongs to the
/// session, not to the screen.
class BackgroundShiftTracking extends ChangeNotifier implements ShiftTracking {
  BackgroundShiftTracking({
    required this._channel,
    this.helloTimeout = const Duration(seconds: 2),
    this.startTimeout = const Duration(seconds: 20),
    this.helloEvery = const Duration(milliseconds: 500),
  });

  final TrackerChannel _channel;

  /// How long to wait for an already running service to answer.
  final Duration helloTimeout;

  /// How long to wait for a newly started service to come up.
  final Duration startTimeout;
  final Duration helloEvery;

  final List<StreamSubscription<Object?>> _subscriptions = [];
  TrackerSnapshot _snapshot = TrackerSnapshot.idle;
  bool _ready = false;
  Future<void> _work = Future.value();

  /// Starts following the service's messages the first time anyone listens or
  /// a command is sent, so building this touches no platform plugin.
  void _listen() {
    if (_subscriptions.isNotEmpty) return;
    _subscriptions
      ..add(
        _channel
            .on(TrackerMessages.snapshot)
            .listen((data) => _apply(TrackerSnapshot.fromJson(data))),
      )
      ..add(
        _channel.on(TrackerMessages.ready).listen((data) {
          _ready = true;
          _apply(TrackerSnapshot.fromJson(data));
        }),
      );
  }

  @override
  void addListener(VoidCallback listener) {
    _listen();
    super.addListener(listener);
  }

  @override
  bool get isTracking => _snapshot.tracking;

  @override
  String? get trackedEntryId => _snapshot.entryId;

  @override
  bool get isPaused => _snapshot.paused;

  @override
  bool get isFakeLocationDetected => !isPaused && _snapshot.fakeLocation;

  @override
  String? get interruptionNotice => _snapshot.interruptionNotice;

  @override
  Future<void> get idle async {
    Future<void> work;
    do {
      work = _work;
      await work;
    } while (!identical(work, _work));
  }

  @override
  void clearInterruptionNotice() {
    if (_snapshot.interruptionNotice == null) return;
    _snapshot = _snapshot.withoutNotice();
    notifyListeners();
    _channel.send(TrackerMessages.clearNotice);
  }

  @override
  Future<void> start(TrackingRequest request, {PauseReason? pausedFor}) =>
      _enqueue(() async {
        if (!await _ensureService()) {
          throw StateError('The location tracking service did not start.');
        }
        _channel.send(TrackerMessages.start, {
          'request': request.toJson(),
          if (pausedFor != null) 'pausedFor': pausedFor.name,
        });
      });

  @override
  Future<void> pause(PauseReason reason) => _enqueue(
    () => _sendIfRunning(TrackerMessages.pause, {'reason': reason.name}),
  );

  @override
  Future<void> resume(PauseReason reason) => _enqueue(
    () => _sendIfRunning(TrackerMessages.resume, {'reason': reason.name}),
  );

  @override
  Future<void> stop() => _enqueue(() async {
    if (!await _channel.isServiceRunning()) {
      _ready = false;
      _apply(TrackerSnapshot.idle);
      return;
    }
    _channel.send(TrackerMessages.stop);
    _apply(TrackerSnapshot.idle);
  });

  @override
  Future<void> onAppResumed() => _enqueue(() async {
    if (!await _channel.isServiceRunning()) {
      _ready = false;
      _apply(TrackerSnapshot.idle);
      return;
    }
    // Retries waiting reports and brings the mirror up to date (the service
    // may have noticed an interruption while the screen was away).
    _channel
      ..send(TrackerMessages.hello)
      ..send(TrackerMessages.appResumed);
  });

  Future<void> _sendIfRunning(String message, Map<String, dynamic> data) async {
    if (!await _channel.isServiceRunning()) return;
    _channel.send(message, data);
  }

  /// Makes sure the service is up and listening.
  Future<bool> _ensureService() async {
    final running = await _channel.isServiceRunning();
    if (running && _ready) return true;
    _ready = false;
    if (running && await _handshake(helloTimeout)) return true;
    if (!running) await _channel.startService();
    return _handshake(startTimeout);
  }

  /// Greets the service until it answers `ready` or [timeout] passes.
  Future<bool> _handshake(Duration timeout) async {
    final answered = Completer<void>();
    final subscription = _channel.on(TrackerMessages.ready).listen((_) {
      if (!answered.isCompleted) answered.complete();
    });
    final timer = Timer.periodic(helloEvery, (_) {
      _channel.send(TrackerMessages.hello);
    });
    _channel.send(TrackerMessages.hello);
    try {
      await answered.future.timeout(timeout);
      return true;
    } on TimeoutException {
      return false;
    } finally {
      timer.cancel();
      await subscription.cancel();
    }
  }

  void _apply(TrackerSnapshot snapshot) {
    final changed =
        snapshot.tracking != _snapshot.tracking ||
        snapshot.entryId != _snapshot.entryId ||
        snapshot.paused != _snapshot.paused ||
        snapshot.fakeLocation != _snapshot.fakeLocation ||
        snapshot.interruptionNotice != _snapshot.interruptionNotice;
    _snapshot = snapshot;
    if (changed) notifyListeners();
  }

  /// Runs steps one after another so commands keep their order.
  Future<void> _enqueue(Future<void> Function() job) {
    _listen();
    final next = _work.then((_) => job());
    _work = next.catchError((Object _) {});
    return next;
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    super.dispose();
  }
}

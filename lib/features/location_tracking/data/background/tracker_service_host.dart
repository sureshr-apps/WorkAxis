import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:workaxis/core/time/clock.dart';
import 'package:workaxis/features/location_tracking/data/background/tracker_links.dart';
import 'package:workaxis/features/location_tracking/data/background/tracker_protocol.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_request.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_state.dart';
import 'package:workaxis/features/location_tracking/domain/ports/tracking_storage.dart';
import 'package:workaxis/features/location_tracking/domain/services/shift_location_tracker.dart';

/// Runs inside the background service: owns the [ShiftLocationTracker], obeys
/// the app's commands and tells the app how tracking stands.
///
/// The followed request is saved, so when the system restarts the service
/// without the app (after the task was swiped away, say) tracking carries on
/// by itself. The service ends itself after a stop, once reports still waiting
/// for the network have had a chance to go out.
class TrackerServiceHost {
  TrackerServiceHost({
    required this._tracker,
    required this._storage,
    required this._endpoint,
    required this._now,
    this.maxRequestAge = const Duration(hours: 24),
    this.idleGrace = const Duration(minutes: 2),
    this.reportFlushWindow = const Duration(minutes: 5),
    this.reportRetryEvery = const Duration(seconds: 30),
  });

  /// A saved request older than this is stale (the session cannot still be
  /// open) and is dropped instead of resumed.
  final Duration maxRequestAge;

  /// How long a service with nothing to track waits for the app's first
  /// command before ending itself.
  final Duration idleGrace;

  /// How long, after a stop, to keep retrying reports that did not go out.
  final Duration reportFlushWindow;
  final Duration reportRetryEvery;

  final ShiftLocationTracker _tracker;
  final TrackingStorage _storage;
  final TrackerServiceEndpoint _endpoint;
  final Now _now;

  final List<StreamSubscription<Object?>> _subscriptions = [];
  Timer? _idleTimer;
  int _epoch = 0;
  Future<void> _commands = Future.value();

  /// Starts listening, tells the app it can talk, and resumes a saved request.
  Future<void> run() async {
    _subscriptions
      ..add(_endpoint.on(TrackerMessages.hello).listen((_) => _announce()))
      ..add(
        _endpoint
            .on(TrackerMessages.start)
            .listen((data) => _queue(_start, data)),
      )
      ..add(
        _endpoint
            .on(TrackerMessages.pause)
            .listen((data) => _queue(_pause, data)),
      )
      ..add(
        _endpoint
            .on(TrackerMessages.resume)
            .listen((data) => _queue(_resume, data)),
      )
      ..add(
        _endpoint
            .on(TrackerMessages.stop)
            .listen((data) => _queue(_stop, data)),
      )
      ..add(
        _endpoint
            .on(TrackerMessages.appResumed)
            .listen((_) => unawaited(_tracker.onAppResumed())),
      )
      ..add(
        _endpoint
            .on(TrackerMessages.clearNotice)
            .listen((_) => _tracker.clearInterruptionNotice()),
      );
    _tracker.addListener(_publish);
    _announce();
    await _resumeSaved();
    _idleTimer = Timer(idleGrace, _endIfIdle);
  }

  /// Stops listening. For tests and for the end of the service.
  Future<void> dispose() async {
    _idleTimer?.cancel();
    _tracker.removeListener(_publish);
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
  }

  TrackerSnapshot get _snapshot => TrackerSnapshot(
    tracking: _tracker.isTracking,
    entryId: _tracker.trackedEntryId,
    paused: _tracker.isPaused,
    fakeLocation: _tracker.isFakeLocationDetected,
    interruptionNotice: _tracker.interruptionNotice,
  );

  void _announce() => _endpoint.send(TrackerMessages.ready, _snapshot.toJson());

  void _publish() =>
      _endpoint.send(TrackerMessages.snapshot, _snapshot.toJson());

  /// Runs commands one after another, logging (never throwing) failures.
  void _queue(
    Future<void> Function(Map<String, dynamic>?) command,
    Map<String, dynamic>? data,
  ) {
    _commands = _commands.then((_) => command(data)).catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      developer.log(
        'Tracker service command failed.',
        name: 'workaxis.location_tracking',
        error: error,
        stackTrace: stackTrace,
      );
    });
  }

  Future<void> _start(Map<String, dynamic>? data) async {
    if (data == null) return;
    _epoch++;
    _idleTimer?.cancel();
    final request = TrackingRequest.fromJson(
      Map<String, dynamic>.from(data['request'] as Map),
    );
    final pausedFor = _pauseReason(data['pausedFor'] as String?);
    await _saveRequest(request);
    await _tracker.start(request, pausedFor: pausedFor);
    _publish();
  }

  Future<void> _pause(Map<String, dynamic>? data) async {
    final reason = _pauseReason(data?['reason'] as String?);
    if (reason != null) await _tracker.pause(reason);
  }

  Future<void> _resume(Map<String, dynamic>? data) async {
    final reason = _pauseReason(data?['reason'] as String?);
    if (reason != null) await _tracker.resume(reason);
  }

  Future<void> _stop(Map<String, dynamic>? data) async {
    final epoch = ++_epoch;
    await _tracker.stop();
    await _storage.remove(TrackingStorageKeys.serviceRequest);
    _publish();
    // Not awaited: a start that follows right away must not wait behind the
    // retries (it keeps the service going instead).
    unawaited(_finishStop(epoch));
  }

  Future<void> _finishStop(int epoch) async {
    try {
      await _flushReports(epoch);
    } catch (error, stackTrace) {
      developer.log(
        'Final location report retries failed.',
        name: 'workaxis.location_tracking',
        error: error,
        stackTrace: stackTrace,
      );
    }
    if (epoch == _epoch) await _endService();
  }

  /// Gives reports still waiting for the network a few more tries; the rest
  /// stay on disk for the next shift's service.
  Future<void> _flushReports(int epoch) async {
    final deadline = _now().add(reportFlushWindow);
    await _tracker.idle;
    while (epoch == _epoch &&
        _tracker.hasPendingReports &&
        _now().isBefore(deadline)) {
      await Future<void>.delayed(reportRetryEvery);
      await _tracker.onAppResumed();
      await _tracker.idle;
    }
  }

  Future<void> _resumeSaved() async {
    final raw = await _storage.read(TrackingStorageKeys.serviceRequest);
    if (raw == null) return;
    try {
      final saved = jsonDecode(raw) as Map<String, dynamic>;
      final savedAt = DateTime.parse(saved['savedAt'] as String);
      if (_now().difference(savedAt) > maxRequestAge) {
        await _storage.remove(TrackingStorageKeys.serviceRequest);
        return;
      }
      final request = TrackingRequest.fromJson(
        Map<String, dynamic>.from(saved['request'] as Map),
      );
      await _tracker.start(request);
      _publish();
    } catch (error, stackTrace) {
      developer.log(
        'Discarded an unreadable saved tracking request.',
        name: 'workaxis.location_tracking',
        error: error,
        stackTrace: stackTrace,
      );
      await _storage.remove(TrackingStorageKeys.serviceRequest);
    }
  }

  Future<void> _saveRequest(TrackingRequest request) => _storage.write(
    TrackingStorageKeys.serviceRequest,
    jsonEncode({
      'request': request.toJson(),
      'savedAt': _now().toUtc().toIso8601String(),
    }),
  );

  void _endIfIdle() {
    if (!_tracker.isTracking) unawaited(_endService());
  }

  Future<void> _endService() async {
    await dispose();
    await _endpoint.stopService();
  }

  static PauseReason? _pauseReason(String? name) {
    for (final reason in PauseReason.values) {
      if (reason.name == name) return reason;
    }
    return null;
  }
}

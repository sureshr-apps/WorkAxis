import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:workaxis/core/time/clock.dart';
import 'package:workaxis/features/location_tracking/domain/models/location_observation.dart';
import 'package:workaxis/features/location_tracking/domain/models/outside_reason.dart';
import 'package:workaxis/features/location_tracking/domain/models/pending_report.dart';
import 'package:workaxis/features/location_tracking/domain/models/report_queue.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_heartbeat.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_request.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_state.dart';
import 'package:workaxis/features/location_tracking/domain/ports/location_alert_reporter.dart';
import 'package:workaxis/features/location_tracking/domain/ports/location_source.dart';
import 'package:workaxis/features/location_tracking/domain/ports/shift_notifier.dart';
import 'package:workaxis/features/location_tracking/domain/ports/shift_tracking.dart';
import 'package:workaxis/features/location_tracking/domain/ports/tracking_storage.dart';
import 'package:workaxis/features/location_tracking/domain/services/geofence_evaluator.dart';
import 'package:workaxis/features/location_tracking/domain/services/interruption_message.dart';
import 'package:workaxis/features/location_tracking/domain/services/location_report_dispatcher.dart';
import 'package:workaxis/features/location_tracking/domain/services/shift_location_engine.dart';

/// Runs location tracking for one open session: feeds the platform's position
/// checks to the [ShiftLocationEngine], keeps its state and the report queue on
/// disk, shows the local warning and delivers the two reports.
///
/// Nothing here calls the server except through [LocationAlertReporter], and
/// that is only for an alert, a return or a best-effort heartbeat.
class ShiftLocationTracker extends ChangeNotifier implements ShiftTracking {
  ShiftLocationTracker({
    required this._source,
    required this._notifier,
    required this._storage,
    required this._reporter,
    required this._now,
    this._tickInterval = const Duration(seconds: 30),
    this._engine = const ShiftLocationEngine(),
  }) : _dispatcher = LocationReportDispatcher(reporter: _reporter, now: _now);

  final LocationSource _source;
  final ShiftNotifier _notifier;
  final TrackingStorage _storage;
  final LocationAlertReporter _reporter;
  final Now _now;
  final Duration? _tickInterval;
  final ShiftLocationEngine _engine;
  final LocationReportDispatcher _dispatcher;

  TrackingState? _state;
  ReportQueue _queue = const ReportQueue();
  String? _queueOwner;
  StreamSubscription<RawLocationEvent>? _subscription;
  Timer? _timer;
  Future<void> _work = Future.value();
  Future<void>? _flushRun;
  bool _flushAgain = false;
  bool _flushForced = false;
  Duration _heartbeatInterval = const Duration(
    minutes: TrackingRequest.defaultHeartbeatMinutes,
  );
  DateTime? _lastHeartbeatAt;
  Future<void>? _heartbeatRun;
  bool _latestFixMocked = false;
  String? _interruptionNotice;

  @override
  bool get isTracking => _state != null;

  @override
  String? get trackedEntryId => _state?.entryId;

  @override
  bool get isPaused => _state?.isPaused ?? false;

  @override
  bool get isFakeLocationDetected => !isPaused && _latestFixMocked;

  @override
  String? get interruptionNotice => _interruptionNotice;

  /// Whether reports are still waiting to reach the server (offline, or
  /// waiting for a retry). They stay on disk until delivered.
  bool get hasPendingReports => !_queue.isEmpty;

  @override
  void clearInterruptionNotice() {
    if (_interruptionNotice == null) return;
    _interruptionNotice = null;
    notifyListeners();
  }

  /// Completes when everything requested so far (steps, deliveries and
  /// heartbeats) is done. For tests.
  @override
  Future<void> get idle async {
    while (true) {
      final work = _work;
      final flush = _flushRun;
      final heartbeat = _heartbeatRun;
      await work;
      if (flush != null) await flush;
      if (heartbeat != null) await heartbeat;
      if (identical(work, _work) &&
          _flushRun == null &&
          _heartbeatRun == null) {
        return;
      }
    }
  }

  /// Starts following [request]'s session, or refreshes its settings when it
  /// is already followed. State saved by an earlier run of the same session
  /// (app restarted mid-shift) is continued; when tracking was down for longer
  /// than the engine's tolerance the interruption is settled first
  /// ([ShiftLocationEngine.recover]). [pausedFor] starts the run already
  /// paused, so its first heartbeat says so.
  @override
  Future<void> start(TrackingRequest request, {PauseReason? pausedFor}) =>
      _enqueue(() async {
        final current = _state;
        _heartbeatInterval = Duration(minutes: request.heartbeatMinutes);
        if (current != null &&
            current.entryId == request.entryId &&
            current.userId == request.userId) {
          _state = current.withSettings(
            geofence: request.geofence,
            warningMinutes: request.warningMinutes,
            alertMinutes: request.alertMinutes,
          );
          await _saveState();
          return;
        }
        if (current != null) await _halt();

        final now = _now();
        final saved = await _loadState(request.userId);
        var result = saved != null && saved.entryId == request.entryId
            ? _engine.recover(
                saved.withSettings(
                  geofence: request.geofence,
                  warningMinutes: request.warningMinutes,
                  alertMinutes: request.alertMinutes,
                ),
                now,
              )
            : EngineResult(
                TrackingState.fresh(
                  userId: request.userId,
                  entryId: request.entryId,
                  geofence: request.geofence,
                  warningMinutes: request.warningMinutes,
                  alertMinutes: request.alertMinutes,
                  startedAt: now,
                ),
              );
        if (pausedFor != null) {
          final paused = _engine.pause(result.state, pausedFor, now);
          result = EngineResult(paused.state, [
            ...result.effects,
            ...paused.effects,
          ]);
        }
        _state = result.state;
        if (_queueOwner != request.userId) {
          _queue = await _loadQueue(request.userId);
          _queueOwner = request.userId;
        }
        await _saveState();
        await _runEffects(result.effects);
        _subscription = _source.events().listen(_onEvent);
        final interval = _tickInterval;
        if (interval != null) {
          _timer = Timer.periodic(interval, (_) => unawaited(tick()));
        }
        notifyListeners();
        _requestFlush(force: true);
        _lastHeartbeatAt = null;
        _sendHeartbeatIfDue();
      });

  /// Stops counting (break, off-site). Ends an open period; when its alert
  /// was reported, queues the return at the current time.
  @override
  Future<void> pause(PauseReason reason) => _enqueue(() async {
    final state = _state;
    if (state == null) return;
    await _apply(_engine.pause(state, reason, _now()));
    notifyListeners();
  });

  /// Counts again once no pause remains.
  @override
  Future<void> resume(PauseReason reason) => _enqueue(() async {
    final state = _state;
    if (state == null) return;
    await _apply(_engine.resume(state, reason));
    notifyListeners();
  });

  /// Ends tracking (check-out, session closed, sign-out). Reports still
  /// waiting for the network stay queued and are retried later.
  @override
  Future<void> stop() => _enqueue(() async {
    if (_state == null) return;
    await _halt();
    notifyListeners();
  });

  /// The app came back to the foreground: retry waiting reports at once.
  @override
  Future<void> onAppResumed() => _enqueue(() async {
    _requestFlush(force: true);
  });

  /// Re-checks the timers (the periodic timer calls this) and retries any
  /// report whose backoff has passed.
  Future<void> tick() => _enqueue(() async {
    final state = _state;
    if (state != null) {
      await _apply(_engine.tick(state, _now()));
      _sendHeartbeatIfDue();
    }
    _requestFlush();
  });

  void _onEvent(RawLocationEvent event) {
    final receivedAt = _now();
    unawaited(
      _enqueue(() async {
        final state = _state;
        if (state == null) return;
        final observation = switch (event) {
          LocationFixEvent() => GeofenceEvaluator.evaluate(
            geofence: state.geofence,
            latitude: event.latitude,
            longitude: event.longitude,
            accuracyMeters: event.accuracyMeters,
            at: receivedAt,
            isMocked: event.isMocked,
          ),
          LocationUnavailableEvent() => GeofenceEvaluator.unavailable(
            receivedAt,
          ),
        };
        final mocked = observation.kind == ObservationKind.mocked;
        await _apply(_engine.observe(state, observation));
        if (mocked != _latestFixMocked) {
          _latestFixMocked = mocked;
          notifyListeners();
        }
        _requestFlush();
      }),
    );
  }

  Future<void> _apply(EngineResult result) async {
    // A new run (tracking was down) must announce itself at once.
    if (result.state.runStartedAt != _state?.runStartedAt) {
      _lastHeartbeatAt = null;
    }
    _state = result.state;
    await _saveState();
    await _runEffects(result.effects);
  }

  Future<void> _runEffects(List<EngineEffect> effects) async {
    for (final effect in effects) {
      switch (effect) {
        case ShowWarning():
          await _showWarning(effect.minutesUntilAlert);
        case QueueReport():
          _queue = _queue.add(effect.report);
          await _saveQueue();
          _requestFlush(force: true);
        case TrackingInterrupted():
          await _announceInterruption(effect.from, effect.to);
      }
    }
  }

  /// Tells the employee about a gap long enough for the manager to be told.
  Future<void> _announceInterruption(DateTime from, DateTime to) async {
    final state = _state;
    if (state == null) return;
    if (to.difference(from) < Duration(minutes: state.alertMinutes)) return;
    final message = interruptionMessage(from, to);
    _interruptionNotice = message;
    notifyListeners();
    try {
      await _notifier.showInterruption(
        title: 'Location tracking was interrupted',
        body: message,
      );
    } catch (error, stackTrace) {
      developer.log(
        'Could not show the tracking interruption notice.',
        name: 'workaxis.location_tracking',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Sends a heartbeat when the interval has passed since the last attempt.
  /// The call runs outside the serialized steps and is never retried; the
  /// next one replaces a lost one.
  void _sendHeartbeatIfDue() {
    final state = _state;
    if (state == null || _heartbeatRun != null) return;
    final now = _now();
    final last = _lastHeartbeatAt;
    if (last != null && now.difference(last) < _heartbeatInterval) return;
    _lastHeartbeatAt = now;
    final runStartedAt = state.runStartedAt ?? now;
    final heartbeat = TrackingHeartbeat(
      status: _engine.heartbeatStatus(state),
      trackingSince: runStartedAt,
      previousRunEndedAt: state.previousRunEndedAt,
    );
    _heartbeatRun = _deliverHeartbeat(
      state.entryId,
      heartbeat,
    ).whenComplete(() => _heartbeatRun = null);
  }

  Future<void> _deliverHeartbeat(
    String entryId,
    TrackingHeartbeat heartbeat,
  ) async {
    try {
      await _reporter.sendHeartbeat(heartbeat);
    } catch (error, stackTrace) {
      developer.log(
        'Tracking heartbeat not delivered; the next one replaces it.',
        name: 'workaxis.location_tracking',
        error: error,
        stackTrace: stackTrace,
      );
      return;
    }
    if (heartbeat.previousRunEndedAt == null) return;
    // The server has the previous run's end now; do not send it again.
    unawaited(
      _enqueue(() async {
        final state = _state;
        if (state == null ||
            state.entryId != entryId ||
            state.runStartedAt != heartbeat.trackingSince) {
          return;
        }
        _state = state.withPreviousRunReported();
        await _saveState();
      }),
    );
  }

  Future<void> _showWarning(int minutesUntilAlert) async {
    final state = _state;
    if (state == null) return;
    final locationOff = state.lastReason == OutsideReason.locationOff;
    try {
      await _notifier.showWarning(
        title: locationOff
            ? 'Location access unavailable'
            : 'You are outside the branch',
        body: locationOff
            ? 'WorkAxis cannot read your location for more than '
                  '${state.warningMinutes} minutes. Turn on location services '
                  'or your manager will be alerted in $minutesUntilAlert '
                  'minutes.'
            : "You've been outside the branch location for more than "
                  '${state.warningMinutes} minutes. Return to the branch or '
                  'your manager will be alerted in $minutesUntilAlert minutes.',
      );
    } catch (error, stackTrace) {
      developer.log(
        'Could not show the location warning.',
        name: 'workaxis.location_tracking',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Ends the session being followed. Queued reports stay on disk and are
  /// delivered in the background.
  Future<void> _halt() async {
    final state = _state;
    _timer?.cancel();
    _timer = null;
    final subscription = _subscription;
    _subscription = null;
    _state = null;
    _lastHeartbeatAt = null;
    _lastSavedStateJson = null;
    _latestFixMocked = false;
    await subscription?.cancel();
    if (state != null) {
      await _storage.remove(TrackingStorageKeys.state(state.userId));
      // Alert ids only matter to a return still waiting to be sent.
      if (!_queue.items.any((item) => item is ReturnReport)) {
        _queue = _queue.copyWith(alertIds: const {});
        await _saveQueue();
      }
      _requestFlush(force: true);
    }
  }

  /// Serializes steps so observations, pauses and queue changes never
  /// interleave.
  Future<void> _enqueue(Future<void> Function() job) {
    final next = _work.then((_) async {
      try {
        await job();
      } catch (error, stackTrace) {
        developer.log(
          'Location tracking step failed.',
          name: 'workaxis.location_tracking',
          error: error,
          stackTrace: stackTrace,
        );
      }
    });
    _work = next;
    return next;
  }

  void _requestFlush({bool force = false}) {
    if (_queue.isEmpty) return;
    _flushForced = _flushForced || force;
    if (_flushRun != null) {
      _flushAgain = true;
      return;
    }
    _flushRun = _runFlush().whenComplete(() => _flushRun = null);
  }

  /// Sends queued reports one by one. The network call runs outside the
  /// serialized steps (a slow network never delays the position checks); each
  /// outcome is folded back in as a step so the queue stays consistent.
  Future<void> _runFlush() async {
    try {
      await _deliverQueued();
    } catch (error, stackTrace) {
      developer.log(
        'Delivering location reports failed.',
        name: 'workaxis.location_tracking',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _deliverQueued() async {
    do {
      _flushAgain = false;
      final force = _flushForced;
      _flushForced = false;
      while (true) {
        final next = await _enqueueResult(() async {
          if (!_dispatcher.isDue(_queue, force: force)) return null;
          final report = _queue.items.first;
          return (
            report: report,
            alertId: _queue.alertIds[ReportQueue.keyOf(report.outsideSince)],
          );
        });
        if (next == null) break;
        final result = await _dispatcher.deliver(
          next.report,
          alertId: next.alertId,
        );
        await _enqueue(() async {
          _queue = _dispatcher.apply(_queue, result);
          await _saveQueue();
        });
        if (result.status == DeliveryStatus.failed) break;
      }
    } while (_flushAgain);
  }

  Future<T> _enqueueResult<T>(Future<T> Function() job) {
    final completer = Completer<T>();
    unawaited(
      _enqueue(() async {
        try {
          completer.complete(await job());
        } catch (error, stackTrace) {
          completer.completeError(error, stackTrace);
          rethrow;
        }
      }),
    );
    return completer.future;
  }

  Future<TrackingState?> _loadState(String userId) async {
    final raw = await _storage.read(TrackingStorageKeys.state(userId));
    if (raw == null) return null;
    try {
      return TrackingState.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (error, stackTrace) {
      developer.log(
        'Discarded unreadable tracking state.',
        name: 'workaxis.location_tracking',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  Future<ReportQueue> _loadQueue(String userId) async {
    final raw = await _storage.read(TrackingStorageKeys.queue(userId));
    if (raw == null) return const ReportQueue();
    try {
      return ReportQueue.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (error, stackTrace) {
      developer.log(
        'Discarded unreadable report queue.',
        name: 'workaxis.location_tracking',
        error: error,
        stackTrace: stackTrace,
      );
      return const ReportQueue();
    }
  }

  Future<void> _saveState() async {
    final state = _state;
    if (state == null) return;
    final encoded = jsonEncode(state.toJson());
    if (encoded == _lastSavedStateJson) return;
    await _storage.write(TrackingStorageKeys.state(state.userId), encoded);
    _lastSavedStateJson = encoded;
  }

  String? _lastSavedStateJson;

  Future<void> _saveQueue() async {
    final owner = _queueOwner;
    if (owner == null) return;
    final key = TrackingStorageKeys.queue(owner);
    if (_queue.isEmpty && _queue.alertIds.isEmpty) {
      await _storage.remove(key);
    } else {
      await _storage.write(key, jsonEncode(_queue.toJson()));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}

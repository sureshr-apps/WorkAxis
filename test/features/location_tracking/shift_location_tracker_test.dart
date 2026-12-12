import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/core/backend/data_gateway.dart';
import 'package:workaxis/core/errors/app_exceptions.dart';
import 'package:workaxis/features/location_tracking/data/gateway_location_alert_reporter.dart';
import 'package:workaxis/features/location_tracking/data/memory_tracking_storage.dart';
import 'package:workaxis/features/location_tracking/domain/models/outside_reason.dart';
import 'package:workaxis/features/location_tracking/domain/models/pending_report.dart';
import 'package:workaxis/features/location_tracking/domain/models/report_queue.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_heartbeat.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_state.dart';
import 'package:workaxis/features/location_tracking/domain/ports/location_alert_reporter.dart';
import 'package:workaxis/features/location_tracking/domain/ports/location_source.dart';
import 'package:workaxis/features/location_tracking/domain/ports/tracking_storage.dart';
import 'package:workaxis/features/location_tracking/domain/services/location_report_dispatcher.dart';
import 'package:workaxis/features/location_tracking/domain/services/shift_location_tracker.dart';

import '../../helpers/fake_data_gateway.dart';
import 'location_tracking_fakes.dart';

class _GatedStorage extends MemoryTrackingStorage {
  Completer<void>? gate;

  @override
  Future<void> write(String key, String value) async {
    final pending = gate;
    gate = null;
    await pending?.future;
    await super.write(key, value);
  }
}

/// A tracker on fakes, with a hand-driven clock and no periodic timer.
class _Rig {
  _Rig({
    FakeAlertReporter? reporter,
    MemoryTrackingStorage? storage,
    TestClock? clock,
    LocationAlertReporter? customReporter,
  }) : reporter = reporter ?? FakeAlertReporter(),
       storage = storage ?? MemoryTrackingStorage(),
       clock = clock ?? TestClock() {
    tracker = ShiftLocationTracker(
      source: source,
      notifier: notifier,
      storage: this.storage,
      reporter: customReporter ?? this.reporter,
      now: this.clock.call,
      tickInterval: null,
    );
  }

  final FakeAlertReporter reporter;
  final MemoryTrackingStorage storage;
  final TestClock clock;
  final source = FakeLocationSource();
  final notifier = FakeShiftNotifier();
  late final ShiftLocationTracker tracker;

  /// Feeds [event] and lets everything it triggers finish.
  Future<void> feed(RawLocationEvent event) async {
    source.emit(event);
    await tracker.idle;
  }

  /// Observations every 30 s for [minutes], the clock advancing before each.
  Future<void> feedFor(RawLocationEvent event, num minutes) async {
    final steps = (minutes * 2).round();
    for (var i = 0; i < steps; i++) {
      clock.advance(const Duration(seconds: 30));
      await feed(event);
    }
  }

  /// The periodic timer firing every 30 s for [minutes] with a quiet stream.
  Future<void> tickFor(num minutes) async {
    final steps = (minutes * 2).round();
    for (var i = 0; i < steps; i++) {
      clock.advance(const Duration(seconds: 30));
      await tracker.tick();
      await tracker.idle;
    }
  }

  Future<void> dispose() async => tracker.dispose();
}

/// A second app run on the same storage after the first one was killed and
/// [away] passed (nothing was stopped, nothing saved on exit).
Future<_Rig> _restartedAfter(
  _Rig killed,
  Duration away, {
  FakeAlertReporter? reporter,
  PauseReason? pausedFor,
  int alertMinutes = 15,
}) async {
  killed.clock.advance(away);
  final restarted = _Rig(
    storage: killed.storage,
    reporter: reporter ?? FakeAlertReporter(),
    clock: killed.clock,
  );
  await restarted.tracker.start(
    trackingRequest(alertMinutes: alertMinutes),
    pausedFor: pausedFor,
  );
  await restarted.tracker.idle;
  return restarted;
}

void main() {
  late _Rig rig;

  setUp(() async {
    rig = _Rig();
    await rig.tracker.start(trackingRequest());
    await rig.tracker.idle;
  });

  tearDown(() => rig.dispose());

  test(
    'an observation keeps its reception time while a write is queued',
    () async {
      final storage = _GatedStorage();
      final delayed = _Rig(storage: storage);
      addTearDown(delayed.dispose);
      await delayed.tracker.start(trackingRequest());
      await delayed.tracker.idle;
      final write = storage.gate = Completer<void>();
      delayed.source.emit(insideFix);
      await Future<void>.delayed(Duration.zero);
      delayed.clock.advance(const Duration(minutes: 1));
      final outsideAt = delayed.clock.value;
      delayed.source.emit(outsideFix);
      await Future<void>.delayed(Duration.zero);
      delayed.clock.advance(const Duration(seconds: 30));
      delayed.source.emit(outsideFix);
      await Future<void>.delayed(Duration.zero);
      delayed.clock.advance(const Duration(minutes: 9));
      write.complete();
      await delayed.tracker.idle;
      final state = jsonDecode(
        storage.values[TrackingStorageKeys.state('emp-1')]!,
      ) as Map<String, dynamic>;
      expect(state['outsideSince'], outsideAt.toIso8601String());
    },
  );

  test(
    'starting the same session after a stop persists fresh tracking state',
    () async {
      final key = TrackingStorageKeys.state('emp-1');
      expect(rig.storage.values, contains(key));
      await rig.tracker.stop();
      expect(rig.storage.values, isNot(contains(key)));
      await rig.tracker.start(trackingRequest());
      expect(rig.storage.values, contains(key));
    },
  );

  group('outside period', () {
    test('warns once at the warning time with the remaining minutes', () async {
      await rig.feed(outsideFix);
      await rig.feedFor(outsideFix, 9.5);
      expect(rig.notifier.warnings, isEmpty);
      await rig.feedFor(outsideFix, 0.5);
      expect(rig.notifier.warnings, hasLength(1));
      expect(
        rig.notifier.warnings.single.body,
        "You've been outside the branch location for more than 10 minutes. "
        'Return to the branch or your manager will be alerted in 5 minutes.',
      );
      await rig.feedFor(outsideFix, 3);
      expect(rig.notifier.warnings, hasLength(1));
    });

    test('reports one alert at the alert time, dated from the first outside reading', () async {
      final start = rig.clock.value.add(const Duration(seconds: 30));
      await rig.feed(insideFix);
      await rig.feedFor(outsideFix, 16);
      expect(rig.reporter.alerts, hasLength(1));
      final alert = rig.reporter.alerts.single;
      expect(alert.outsideSince, start);
      expect(alert.reason, OutsideReason.outside);
      expect(alert.fix, isNotNull);
      await rig.feedFor(outsideFix, 5);
      expect(rig.reporter.alerts, hasLength(1));
    });

    test(
      'location switched off counts as outside (reason locationOff)',
      () async {
        await rig.feedFor(noLocation, 16);
        expect(rig.reporter.alerts, hasLength(1));
        expect(rig.reporter.alerts.single.reason, OutsideReason.locationOff);
        expect(rig.reporter.alerts.single.fix, isNull);
      },
    );

    test('inaccurate fixes are ignored: no period starts', () async {
      await rig.feedFor(fixAt(900, accuracy: 250), 30);
      expect(rig.reporter.alerts, isEmpty);
      expect(rig.notifier.warnings, isEmpty);
    });

    test(
      'returning sends the return after an alert, with the first inside time',
      () async {
        await rig.feedFor(outsideFix, 16);
        rig.clock.advance(const Duration(seconds: 30));
        final firstInside = rig.clock.value;
        await rig.feed(insideFix);
        rig.clock.advance(const Duration(seconds: 30));
        await rig.feed(insideFix);
        expect(rig.reporter.returns, hasLength(1));
        expect(rig.reporter.returns.single.alertId, 'alert-1');
        expect(rig.reporter.returns.single.returnedAt, firstInside);
      },
    );

    test('a short outing sends nothing to the server', () async {
      await rig.feedFor(outsideFix, 8);
      await rig.feedFor(insideFix, 2);
      expect(rig.reporter.alerts, isEmpty);
      expect(rig.reporter.returns, isEmpty);
      expect(rig.reporter.attempts, 0);
    });

    test('the periodic tick fires the warning with a quiet stream', () async {
      await rig.feed(outsideFix);
      await rig.feed(outsideFix);
      await rig.tickFor(11);
      expect(rig.notifier.warnings, hasLength(1));
      expect(rig.notifier.warnings.single.title, 'You are outside the branch');
    });

    test(
      'unavailable location warns about location access, not outside branch',
      () async {
        await rig.feedFor(const LocationUnavailableEvent(), 11);
        expect(rig.notifier.warnings, hasLength(1));
        expect(
          rig.notifier.warnings.single.title,
          'Location access unavailable',
        );
      },
    );
  });

  group('no server calls except reports and heartbeats', () {
    test('observations, warning and resets never touch the gateway', () async {
      final gateway = FakeDataGateway()
        ..respond('ReportLocationAlert', {
          'alert': {'id': 'a-1', 'status': 'open'},
        })
        ..respond('ReportLocationReturn', {
          'alert': {'id': 'a-1', 'status': 'closed'},
        })
        ..respond('ReportTrackingHeartbeat', {'tracking': 'on', 'gap': false});
      final gatewayRig = _Rig(
        customReporter: GatewayLocationAlertReporter(gateway),
      );
      await gatewayRig.tracker.start(trackingRequest());
      await gatewayRig.tracker.idle;
      // The run's first heartbeat is the only call so far.
      List<String> ops() => [for (final call in gateway.calls) call.op];
      expect(ops(), ['ReportTrackingHeartbeat']);

      // A short outing, reset by two inside readings, then a warned outing
      // that returns before the alert time: warnings but nothing to report.
      await gatewayRig.feedFor(outsideFix, 5);
      await gatewayRig.feedFor(insideFix, 2);
      await gatewayRig.feedFor(outsideFix, 11);
      await gatewayRig.feedFor(insideFix, 2);
      expect(gatewayRig.notifier.warnings, hasLength(1));
      expect(ops(), ['ReportTrackingHeartbeat']);

      // Only a full alert period produces calls, and only the reports.
      await gatewayRig.feedFor(outsideFix, 16);
      await gatewayRig.feedFor(insideFix, 2);
      expect(
        gateway.calls
            .map((c) => c.op)
            .where((op) => op != 'ReportTrackingHeartbeat'),
        ['ReportLocationAlert', 'ReportLocationReturn'],
      );
      expect(
        gateway.calls.map((c) => c.op),
        everyElement(
          isIn([
            'ReportLocationAlert',
            'ReportLocationReturn',
            'ReportTrackingHeartbeat',
          ]),
        ),
      );
      gateway.calls.removeWhere((c) => c.op == 'ReportTrackingHeartbeat');
      expect(
        gateway.calls.first.vars.keys,
        containsAll(['outsideSince', 'reason']),
      );
      expect(gateway.calls.first.vars['reason'], 'outside');
      expect(gateway.calls.first.vars['latitude'], isA<double>());
      expect(gateway.calls.first.vars['longitude'], isA<double>());
      expect(gateway.calls.last.vars['alertId'], 'a-1');
      await gatewayRig.dispose();
    });

    test('a location-off alert sends neither latitude nor longitude', () async {
      final gateway = FakeDataGateway()
        ..respond('ReportLocationAlert', {
          'alert': {'id': 'a-1', 'status': 'open'},
        });
      final reporter = GatewayLocationAlertReporter(gateway);
      await reporter.reportAlert(
        AlertReport(
          outsideSince: DateTime.utc(2026, 3, 2, 4),
          reason: OutsideReason.locationOff,
        ),
      );
      final vars = gateway.singleVarsOf('ReportLocationAlert');
      expect(vars.containsKey('latitude'), isFalse);
      expect(vars.containsKey('longitude'), isFalse);
      expect(vars['outsideSince'], '2026-03-02T04:00:00.000Z');
    });
  });

  group('pauses', () {
    test('a break pauses counting and resuming starts fresh', () async {
      await rig.feedFor(outsideFix, 8);
      await rig.tracker.pause(PauseReason.breakTime);
      await rig.feedFor(outsideFix, 30);
      expect(rig.notifier.warnings, isEmpty);
      expect(rig.reporter.attempts, 0);
      expect(rig.tracker.isPaused, isTrue);

      await rig.tracker.resume(PauseReason.breakTime);
      expect(rig.tracker.isPaused, isFalse);
      await rig.feedFor(outsideFix, 5);
      expect(rig.notifier.warnings, isEmpty);
      await rig.feedFor(outsideFix, 6);
      expect(rig.notifier.warnings, hasLength(1));
    });

    test('pausing after an alert sends the return at the pause time', () async {
      await rig.feedFor(outsideFix, 16);
      rig.clock.advance(const Duration(minutes: 1));
      final pausedAt = rig.clock.value;
      await rig.tracker.pause(PauseReason.offSite);
      await rig.tracker.idle;
      expect(rig.reporter.returns, hasLength(1));
      expect(rig.reporter.returns.single.returnedAt, pausedAt);
    });

    test('pausing before the alert sends nothing', () async {
      await rig.feedFor(outsideFix, 12);
      await rig.tracker.pause(PauseReason.breakTime);
      await rig.tracker.idle;
      expect(rig.reporter.attempts, 0);
    });
  });

  group('restart mid-shift', () {
    test('continues the same outside period with its timers', () async {
      final start = rig.clock.value.add(const Duration(seconds: 30));
      await rig.feedFor(outsideFix, 8);
      // The app is killed here (no stop); a new tracker starts from the
      // state the first one saved.
      final restarted = _Rig(
        storage: rig.storage,
        reporter: rig.reporter,
        clock: rig.clock,
      );
      await restarted.tracker.start(trackingRequest());
      await restarted.tracker.idle;

      await restarted.feedFor(outsideFix, 3);
      expect(restarted.notifier.warnings, hasLength(1));
      expect(restarted.reporter.alerts, isEmpty);
      await restarted.feedFor(outsideFix, 5);
      expect(restarted.reporter.alerts.single.outsideSince, start);
      await restarted.dispose();
    });

    test('state is saved after each observation and removed on stop', () async {
      final key = TrackingStorageKeys.state('emp-1');
      await rig.feed(outsideFix);
      final saved = TrackingState.fromJson(
        jsonDecode(rig.storage.values[key]!) as Map<String, dynamic>,
      );
      expect(saved.entryId, 'entry-1');
      expect(saved.outsideStreak, 1);
      await rig.tracker.stop();
      expect(rig.storage.values.containsKey(key), isFalse);
    });

    test('a saved state of another session is discarded', () async {
      await rig.feedFor(outsideFix, 5);
      await rig.tracker.stop();
      rig.storage.values[TrackingStorageKeys.state('emp-1')] = jsonEncode(
        TrackingState.fresh(
              userId: 'emp-1',
              entryId: 'yesterday',
              geofence: branchGeofence,
              warningMinutes: 10,
              alertMinutes: 15,
            )
            .withOutsideSince(
              rig.clock.value.subtract(const Duration(hours: 5)),
            )
            .toJson(),
      );
      await rig.tracker.start(trackingRequest());
      await rig.tracker.idle;
      expect(rig.tracker.trackedEntryId, 'entry-1');
      await rig.feed(outsideFix);
      expect(rig.notifier.warnings, isEmpty);
    });

    test('starting the same session again keeps the running state', () async {
      await rig.feedFor(outsideFix, 8);
      await rig.tracker.start(trackingRequest(warningMinutes: 9));
      await rig.tracker.idle;
      expect(rig.source.listenCount, 1);
      await rig.feedFor(outsideFix, 2);
      // The refreshed warning time (9) applies to the same period.
      expect(rig.notifier.warnings, hasLength(1));
    });
  });

  group('offline queue', () {
    test(
      'keeps the alert while offline and sends it once online, once',
      () async {
        rig.reporter.offline = true;
        await rig.feedFor(outsideFix, 16);
        expect(rig.reporter.alerts, isEmpty);
        expect(_queuedItems(rig.storage), 1);

        rig.reporter.offline = false;
        await rig.tracker.onAppResumed();
        await rig.tracker.idle;
        expect(rig.reporter.alerts, hasLength(1));
        expect(_queuedItems(rig.storage), 0);

        await rig.tracker.onAppResumed();
        await rig.tracker.idle;
        expect(rig.reporter.alerts, hasLength(1));
      },
    );

    test('retries on later ticks only after the backoff', () async {
      rig.reporter.offline = true;
      await rig.feedFor(outsideFix, 15.5);
      final attempts = rig.reporter.attempts;
      expect(attempts, greaterThan(0));

      // Still within the backoff: no new attempt.
      rig.reporter.offline = false;
      await rig.tracker.tick();
      await rig.tracker.idle;
      expect(rig.reporter.alerts, isEmpty);

      rig.clock.advance(const Duration(minutes: 6));
      await rig.tracker.tick();
      await rig.tracker.idle;
      expect(rig.reporter.alerts, hasLength(1));
    });

    test(
      'delivers the alert before the return, in order, without duplicates',
      () async {
        rig.reporter.offline = true;
        await rig.feedFor(outsideFix, 16);
        await rig.feedFor(insideFix, 1);
        expect(rig.reporter.alerts, isEmpty);
        expect(rig.reporter.returns, isEmpty);

        rig.reporter.offline = false;
        await rig.tracker.onAppResumed();
        await rig.tracker.idle;
        expect(rig.reporter.alerts, hasLength(1));
        expect(rig.reporter.returns, hasLength(1));
        expect(rig.reporter.returns.single.alertId, 'alert-1');
      },
    );

    test(
      'the queue survives a restart and is delivered by the new run',
      () async {
        rig.reporter.offline = true;
        await rig.feedFor(outsideFix, 16);
        await rig.tracker.stop();

        final online = FakeAlertReporter();
        final restarted = _Rig(
          storage: rig.storage,
          reporter: online,
          clock: rig.clock,
        );
        await restarted.tracker.start(trackingRequest(entryId: 'entry-2'));
        await restarted.tracker.idle;
        expect(online.alerts, hasLength(1));
        await restarted.dispose();
      },
    );

    test('a permanently rejected alert is dropped, not retried', () async {
      rig.reporter.rejectAlerts = true;
      await rig.feedFor(outsideFix, 16);
      expect(rig.reporter.attempts, 1);
      rig.clock.advance(const Duration(minutes: 10));
      await rig.tracker.tick();
      await rig.tracker.onAppResumed();
      await rig.tracker.idle;
      expect(rig.reporter.attempts, 1);
      expect(_queuedItems(rig.storage), 0);
    });

    test('a return whose alert was dropped is dropped too', () async {
      rig.reporter.rejectAlerts = true;
      await rig.feedFor(outsideFix, 16);
      await rig.feedFor(insideFix, 1);
      await rig.tracker.idle;
      expect(rig.reporter.returns, isEmpty);
      expect(_queuedItems(rig.storage), 0);
    });

    test('a permanently rejected return is dropped', () async {
      rig.reporter.rejectReturns = true;
      await rig.feedFor(outsideFix, 16);
      await rig.feedFor(insideFix, 1);
      await rig.tracker.idle;
      expect(rig.reporter.alerts, hasLength(1));
      expect(rig.reporter.returns, isEmpty);
      expect(_queuedItems(rig.storage), 0);
    });
  });

  group('stopping', () {
    test('cancels the location stream and ignores later events', () async {
      await rig.tracker.stop();
      expect(rig.tracker.isTracking, isFalse);
      expect(rig.source.isListening, isFalse);
    });
  });

  group('report queue and backoff', () {
    test('backoff grows to a cap', () {
      expect(LocationReportDispatcher.backoff(1), const Duration(seconds: 30));
      expect(LocationReportDispatcher.backoff(2), const Duration(minutes: 1));
      expect(LocationReportDispatcher.backoff(3), const Duration(minutes: 2));
      expect(LocationReportDispatcher.backoff(4), const Duration(minutes: 4));
      expect(LocationReportDispatcher.backoff(9), const Duration(minutes: 5));
    });

    test('the queue ignores a duplicate report and round-trips as JSON', () {
      final alert = AlertReport(
        outsideSince: DateTime.utc(2026, 3, 2, 4),
        reason: OutsideReason.outside,
      );
      final queue = const ReportQueue().add(alert).add(alert);
      expect(queue.items, hasLength(1));
      final restored = ReportQueue.fromJson(
        jsonDecode(
          jsonEncode(
            queue.copyWith(alertIds: {'k': 'v'}, failures: 2).toJson(),
          ),
        ) as Map<String, dynamic>,
      );
      expect(restored.items, hasLength(1));
      expect(restored.alertIds, {'k': 'v'});
      expect(restored.failures, 2);
    });
  });

  group('GatewayLocationAlertReporter error handling', () {
    final alert = AlertReport(
      outsideSince: DateTime.utc(2026, 3, 2, 4),
      reason: OutsideReason.outside,
    );

    Future<Object?> failWith(Object error) async {
      final gateway = _ThrowingGateway(error);
      try {
        await GatewayLocationAlertReporter(gateway).reportAlert(alert);
      } catch (caught) {
        return caught;
      }
      return null;
    }

    test(
      'invalid-argument, failed-precondition and not-found are permanent',
      () async {
        expect(
          await failWith(const DatabaseException('Callable invalid-argument')),
          isA<LocationReportRejected>(),
        );
        expect(
          await failWith(
            const DatabaseException('Callable failed-precondition'),
          ),
          isA<LocationReportRejected>(),
        );
        expect(
          await failWith(const NotFoundException('Callable not-found')),
          isA<LocationReportRejected>(),
        );
      },
    );

    test('network, timeout and server errors are retried', () async {
      expect(await failWith(const NetworkException()), isA<NetworkException>());
      expect(
        await failWith(const RequestTimeoutException()),
        isA<RequestTimeoutException>(),
      );
      expect(
        await failWith(const DatabaseException('Callable internal')),
        isA<DatabaseException>(),
      );
    });
  });

  group('heartbeat', () {
    final start = DateTime.utc(2026, 3, 2, 4);

    test('is sent as soon as the run starts', () {
      final heartbeat = rig.reporter.heartbeats.single;
      expect(heartbeat.status, HeartbeatStatus.inside);
      expect(heartbeat.trackingSince, start);
      expect(heartbeat.previousRunEndedAt, isNull);
    });

    test('is repeated every heartbeat interval, not before', () async {
      await rig.tickFor(9.5);
      expect(rig.reporter.heartbeats, hasLength(1));
      await rig.tickFor(0.5);
      expect(rig.reporter.heartbeats, hasLength(2));
      await rig.tickFor(10);
      expect(rig.reporter.heartbeats, hasLength(3));
      // The run did not restart: trackingSince stays put.
      expect(
        rig.reporter.heartbeats.map((h) => h.trackingSince),
        everyElement(start),
      );
    });

    test('follows the interval of the request', () async {
      final quick = _Rig();
      await quick.tracker.start(trackingRequest(heartbeatMinutes: 2));
      await quick.tracker.idle;
      await quick.tickFor(4);
      expect(quick.reporter.heartbeats, hasLength(3));
      await quick.dispose();
    });

    test('keeps going while paused, with status paused', () async {
      await rig.tracker.pause(PauseReason.breakTime);
      await rig.tickFor(10);
      expect(rig.reporter.heartbeats, hasLength(2));
      expect(rig.reporter.heartbeats.last.status, HeartbeatStatus.paused);
      await rig.tracker.resume(PauseReason.breakTime);
      await rig.tracker.pause(PauseReason.offSite);
      await rig.tickFor(10);
      expect(rig.reporter.heartbeats.last.status, HeartbeatStatus.paused);
    });

    test('a run started on a break says paused at once', () async {
      final onBreak = _Rig();
      await onBreak.tracker.start(
        trackingRequest(),
        pausedFor: PauseReason.breakTime,
      );
      await onBreak.tracker.idle;
      expect(onBreak.reporter.heartbeats.single.status, HeartbeatStatus.paused);
      await onBreak.dispose();
    });

    test('reports outside, then unavailable, from the engine view', () async {
      await rig.feedFor(outsideFix, 11);
      await rig.tracker.tick();
      await rig.tracker.idle;
      expect(rig.reporter.heartbeats.last.status, HeartbeatStatus.outside);

      await rig.feedFor(noLocation, 10);
      await rig.tracker.tick();
      await rig.tracker.idle;
      expect(rig.reporter.heartbeats, hasLength(3));
      expect(rig.reporter.heartbeats.last.status, HeartbeatStatus.unavailable);

      await rig.feedFor(insideFix, 10);
      await rig.tracker.tick();
      await rig.tracker.idle;
      expect(rig.reporter.heartbeats.last.status, HeartbeatStatus.inside);
    });

    test(
      'a failure is dropped: not retried, nothing else is affected',
      () async {
        final flaky = _Rig(
          reporter: FakeAlertReporter()..failHeartbeats = true,
        );
        await flaky.tracker.start(trackingRequest());
        await flaky.tracker.idle;
        expect(flaky.reporter.heartbeatAttempts, 1);
        expect(flaky.reporter.heartbeats, isEmpty);

        // Observation, warning and the alert are untouched.
        await flaky.feedFor(outsideFix, 16);
        expect(flaky.notifier.warnings, hasLength(1));
        expect(flaky.reporter.alerts, hasLength(1));
        // No retry between intervals, and nothing queued for it.
        await flaky.tickFor(2);
        expect(flaky.reporter.heartbeatAttempts, lessThanOrEqualTo(2));
        final attempts = flaky.reporter.heartbeatAttempts;
        await flaky.tickFor(1);
        expect(flaky.reporter.heartbeatAttempts, attempts);
        expect(_queuedItems(flaky.storage), 0);

        // A later heartbeat goes through once the network is back.
        flaky.reporter.failHeartbeats = false;
        await flaky.tickFor(10);
        expect(flaky.reporter.heartbeats, hasLength(1));
        await flaky.dispose();
      },
    );

    test('the heartbeat is stopped with tracking', () async {
      await rig.tracker.stop();
      await rig.tickFor(30);
      expect(rig.reporter.heartbeats, hasLength(1));
    });

    test('the wire format carries status, trackingSince and the previous '
        'run end only when set', () async {
      final gateway = FakeDataGateway()
        ..respond('ReportTrackingHeartbeat', {'tracking': 'on', 'gap': false});
      final reporter = GatewayLocationAlertReporter(gateway);
      await reporter.sendHeartbeat(
        TrackingHeartbeat(
          status: HeartbeatStatus.outside,
          trackingSince: DateTime.utc(2026, 3, 2, 4),
        ),
      );
      await reporter.sendHeartbeat(
        TrackingHeartbeat(
          status: HeartbeatStatus.paused,
          trackingSince: DateTime.utc(2026, 3, 2, 5),
          previousRunEndedAt: DateTime.utc(2026, 3, 2, 4, 30),
        ),
      );
      final calls = gateway.varsOf('ReportTrackingHeartbeat');
      expect(calls.first, {
        'status': 'outside',
        'trackingSince': '2026-03-02T04:00:00.000Z',
      });
      expect(calls.last, {
        'status': 'paused',
        'trackingSince': '2026-03-02T05:00:00.000Z',
        'previousRunEndedAt': '2026-03-02T04:30:00.000Z',
      });
    });
  });

  group('interruption', () {
    test('a reported alert becomes an estimated return at the last active '
        'time and the period is cleared', () async {
      await rig.feedFor(outsideFix, 16);
      expect(rig.reporter.alerts, hasLength(1));
      final lastActive = rig.clock.value;

      final restarted = await _restartedAfter(rig, const Duration(minutes: 30));
      expect(restarted.reporter.returns, hasLength(1));
      expect(restarted.reporter.returns.single.alertId, 'alert-1');
      expect(restarted.reporter.returns.single.returnedAt, lastActive);
      expect(restarted.reporter.estimatedReturns, ['alert-1']);

      // The period does not come back: no warning, no second alert.
      await restarted.tickFor(2);
      expect(restarted.notifier.warnings, isEmpty);
      expect(restarted.reporter.alerts, isEmpty);
      await restarted.dispose();
    });

    test(
      'the estimated return is sent with estimated true on the wire',
      () async {
        final gateway = FakeDataGateway()
          ..respond('ReportLocationReturn', {
            'alert': {'id': 'a-1', 'status': 'closed'},
          });
        final reporter = GatewayLocationAlertReporter(gateway);
        await reporter.reportReturn(
          alertId: 'a-1',
          returnedAt: DateTime.utc(2026, 3, 2, 4, 16),
          estimated: true,
        );
        await reporter.reportReturn(
          alertId: 'a-2',
          returnedAt: DateTime.utc(2026, 3, 2, 4, 16),
        );
        final calls = gateway.varsOf('ReportLocationReturn');
        expect(calls.first['estimated'], isTrue);
        expect(calls.last.containsKey('estimated'), isFalse);
      },
    );

    test('an unreported period is discarded and no alert fires from stale '
        'timers', () async {
      await rig.feedFor(outsideFix, 8);
      final restarted = await _restartedAfter(rig, const Duration(minutes: 30));
      expect(restarted.reporter.alerts, isEmpty);
      expect(restarted.reporter.returns, isEmpty);
      await restarted.tracker.tick();
      await restarted.tracker.idle;
      expect(restarted.reporter.alerts, isEmpty);
      expect(restarted.notifier.warnings, isEmpty);

      // A new period starts from scratch.
      await restarted.feedFor(outsideFix, 9);
      expect(restarted.notifier.warnings, isEmpty);
      await restarted.feedFor(outsideFix, 2);
      expect(restarted.notifier.warnings, hasLength(1));
      await restarted.dispose();
    });

    test('the first heartbeat of the new run carries the previous run end, '
        'once, and trackingSince is the new run start', () async {
      await rig.feedFor(outsideFix, 2);
      final lastActive = rig.clock.value;
      final restarted = await _restartedAfter(rig, const Duration(minutes: 30));
      final runStart = restarted.clock.value;

      final first = restarted.reporter.heartbeats.single;
      expect(first.trackingSince, runStart);
      expect(first.previousRunEndedAt, lastActive);

      await restarted.tickFor(10);
      expect(restarted.reporter.heartbeats, hasLength(2));
      expect(restarted.reporter.heartbeats.last.previousRunEndedAt, isNull);
      expect(restarted.reporter.heartbeats.last.trackingSince, runStart);
      await restarted.dispose();
    });

    test('a first heartbeat that failed is repeated with the previous run '
        'end until one gets through', () async {
      await rig.feedFor(outsideFix, 2);
      final lastActive = rig.clock.value;
      final reporter = FakeAlertReporter()..failHeartbeats = true;
      final restarted = await _restartedAfter(
        rig,
        const Duration(minutes: 30),
        reporter: reporter,
      );
      expect(reporter.heartbeats, isEmpty);
      reporter.failHeartbeats = false;
      await restarted.tickFor(10);
      expect(reporter.heartbeats.single.previousRunEndedAt, lastActive);
      await restarted.tickFor(10);
      expect(reporter.heartbeats.last.previousRunEndedAt, isNull);
      await restarted.dispose();
    });

    test('a short gap restores unchanged, with no previous run end', () async {
      await rig.feedFor(outsideFix, 8);
      final restarted = await _restartedAfter(rig, const Duration(minutes: 2));
      final heartbeat = restarted.reporter.heartbeats.single;
      expect(
        heartbeat.trackingSince,
        rig.clock.value.subtract(const Duration(minutes: 10)),
      );
      expect(heartbeat.previousRunEndedAt, isNull);
      expect(restarted.notifier.interruptions, isEmpty);
      expect(restarted.reporter.returns, isEmpty);
      await restarted.dispose();
    });

    test(
      'a paused state keeps its pause and reports no previous run end',
      () async {
        await rig.tracker.pause(PauseReason.breakTime);
        await rig.tickFor(1);
        final restarted = await _restartedAfter(rig, const Duration(hours: 1));
        expect(restarted.tracker.isPaused, isTrue);
        final heartbeat = restarted.reporter.heartbeats.single;
        expect(heartbeat.status, HeartbeatStatus.paused);
        expect(heartbeat.previousRunEndedAt, isNull);
        expect(restarted.notifier.interruptions, isEmpty);
        expect(restarted.tracker.interruptionNotice, isNull);
        await restarted.dispose();
      },
    );

    test(
      'the employee is told only when the gap reaches the alert time',
      () async {
        await rig.feedFor(insideFix, 1);
        // 14 minutes: past the tolerance, short of the 15 minute alert time.
        final short = await _restartedAfter(rig, const Duration(minutes: 14));
        expect(short.notifier.interruptions, isEmpty);
        expect(short.tracker.interruptionNotice, isNull);
        expect(short.reporter.heartbeats.single.previousRunEndedAt, isNotNull);
        await short.dispose();

        final long = await _restartedAfter(rig, const Duration(minutes: 15));
        expect(long.notifier.interruptions, hasLength(1));
        await long.dispose();
      },
    );

    test(
      'the notice names the gap in business time and is shown once',
      () async {
        await rig.feedFor(insideFix, 16);
        // 04:16 UTC is 09:46 in Asia/Kolkata; back at 05:01 UTC = 10:31.
        final restarted = await _restartedAfter(
          rig,
          const Duration(minutes: 45),
        );
        const text =
            'Location tracking was interrupted from 09:46 to 10:31 (phone off '
            'or app closed). Your manager can see this.';
        expect(restarted.notifier.interruptions.single.body, text);
        expect(restarted.tracker.interruptionNotice, text);
        restarted.tracker.clearInterruptionNotice();
        expect(restarted.tracker.interruptionNotice, isNull);
        await restarted.dispose();
      },
    );

    test('a fresh session has no previous run end and no notice', () {
      expect(rig.reporter.heartbeats.single.previousRunEndedAt, isNull);
      expect(rig.notifier.interruptions, isEmpty);
    });

    test('run bookkeeping is persisted with the state', () async {
      await rig.feedFor(insideFix, 1);
      final saved = TrackingState.fromJson(
        jsonDecode(rig.storage.values[TrackingStorageKeys.state('emp-1')]!)
            as Map<String, dynamic>,
      );
      expect(saved.runStartedAt, DateTime.utc(2026, 3, 2, 4));
      expect(saved.lastActiveAt, rig.clock.value);
    });

    test('state saved by an older version starts a new run quietly', () async {
      await rig.tracker.stop();
      rig.storage.values[TrackingStorageKeys.state('emp-1')] = jsonEncode(
        // A fresh state with no start time is what an old version saved.
        TrackingState.fresh(
          userId: 'emp-1',
          entryId: 'entry-1',
          geofence: branchGeofence,
          warningMinutes: 10,
          alertMinutes: 15,
        ).toJson(),
      );
      rig.clock.advance(const Duration(hours: 1));
      await rig.tracker.start(trackingRequest());
      await rig.tracker.idle;
      expect(rig.notifier.interruptions, isEmpty);
      expect(rig.reporter.heartbeats.last.trackingSince, rig.clock.value);
      expect(rig.reporter.heartbeats.last.previousRunEndedAt, isNull);
    });
  });

  group('fake location', () {
    final mockedInside = fixAt(20, isMocked: true);

    test('a mocked fix counts as outside whatever its coordinates', () async {
      await rig.feedFor(mockedInside, 16);
      expect(rig.reporter.alerts, hasLength(1));
      final alert = rig.reporter.alerts.single;
      expect(alert.reason, OutsideReason.mockedLocation);
      expect(alert.fix, isNull);
      expect(rig.tracker.isFakeLocationDetected, isTrue);
    });

    test('a mocked fix never resets an outside period', () async {
      await rig.feedFor(outsideFix, 5);
      await rig.feedFor(mockedInside, 5);
      await rig.feedFor(outsideFix, 5.5);
      expect(rig.reporter.alerts, hasLength(1));
      expect(rig.reporter.returns, isEmpty);
    });

    test('the hint follows the latest fix', () async {
      expect(rig.tracker.isFakeLocationDetected, isFalse);
      await rig.feed(mockedInside);
      expect(rig.tracker.isFakeLocationDetected, isTrue);
      await rig.feed(insideFix);
      expect(rig.tracker.isFakeLocationDetected, isFalse);
    });

    test('the alert is sent with reason mockedLocation on the wire', () async {
      final gateway = FakeDataGateway()
        ..respond('ReportLocationAlert', {
          'alert': {'id': 'a-1', 'status': 'open'},
        });
      await GatewayLocationAlertReporter(gateway).reportAlert(
        AlertReport(
          outsideSince: DateTime.utc(2026, 3, 2, 4),
          reason: OutsideReason.mockedLocation,
        ),
      );
      expect(
        gateway.singleVarsOf('ReportLocationAlert')['reason'],
        'mockedLocation',
      );
    });
  });

  test('every event kind reaches the tracker as an observation', () async {
    await rig.feed(const LocationUnavailableEvent());
    await rig.feed(insideFix);
    expect(rig.tracker.isTracking, isTrue);
  });
}

/// Reports waiting in the persisted queue.
int _queuedItems(MemoryTrackingStorage storage) {
  final raw = storage.values[TrackingStorageKeys.queue('emp-1')];
  if (raw == null) return 0;
  return ReportQueue.fromJson(jsonDecode(raw) as Map<String, dynamic>)
      .items
      .length;
}

class _ThrowingGateway implements DataGateway {
  _ThrowingGateway(this.error);

  final Object error;

  @override
  Future<Map<String, dynamic>> call(
    String op, [
    Map<String, dynamic> vars = const {},
  ]) async => throw error;
}

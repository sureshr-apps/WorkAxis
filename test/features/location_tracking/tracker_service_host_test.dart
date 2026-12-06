import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/location_tracking/data/background/tracker_protocol.dart';
import 'package:workaxis/features/location_tracking/data/background/tracker_service_host.dart';
import 'package:workaxis/features/location_tracking/data/memory_tracking_storage.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_state.dart';
import 'package:workaxis/features/location_tracking/domain/ports/tracking_storage.dart';
import 'package:workaxis/features/location_tracking/domain/services/shift_location_tracker.dart';

import 'background_tracking_fakes.dart';
import 'location_tracking_fakes.dart';

/// The service side on fakes: a real tracker and host, wired to a fake bus.
class _ServiceRig {
  _ServiceRig({
    MemoryTrackingStorage? storage,
    TestClock? clock,
    Duration idleGrace = const Duration(minutes: 2),
    Duration reportFlushWindow = const Duration(minutes: 5),
  }) : storage = storage ?? MemoryTrackingStorage(),
       clock = clock ?? TestClock() {
    tracker = ShiftLocationTracker(
      source: source,
      notifier: notifier,
      storage: this.storage,
      reporter: reporter,
      now: this.clock.call,
      tickInterval: null,
    );
    host = TrackerServiceHost(
      tracker: tracker,
      storage: this.storage,
      endpoint: bus.service,
      // Each look at the clock is a second later, so the flush window runs out
      // after a few hundred retries.
      now: () {
        hostClock = hostClock.add(const Duration(seconds: 1));
        return hostClock;
      },
      idleGrace: idleGrace,
      reportFlushWindow: reportFlushWindow,
      reportRetryEvery: const Duration(milliseconds: 1),
    );
  }

  final bus = FakeTrackerBus();
  final MemoryTrackingStorage storage;
  final TestClock clock;
  final source = FakeLocationSource();
  final notifier = FakeShiftNotifier();
  final reporter = FakeAlertReporter();
  DateTime hostClock = DateTime.utc(2026, 3, 2, 4);
  late final ShiftLocationTracker tracker;
  late final TrackerServiceHost host;

  /// What the app would send to begin tracking.
  Map<String, dynamic> get startCommand => {
    'request': trackingRequest().toJson(),
  };

  void command(String name, [Map<String, dynamic>? data]) =>
      bus.app.send(name, data);

  /// Lets queued commands and the tracker settle.
  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
      await tracker.idle;
    }
  }

  Future<void> dispose() async {
    await host.dispose();
    tracker.dispose();
    await bus.close();
  }
}

void main() {
  late _ServiceRig rig;

  setUp(() async {
    rig = _ServiceRig();
    await rig.host.run();
  });

  tearDown(() => rig.dispose());

  TrackerSnapshot lastSnapshot() => TrackerSnapshot.fromJson(
    rig.bus.sentByService
        .lastWhere(
          (m) =>
              m.name == TrackerMessages.snapshot ||
              m.name == TrackerMessages.ready,
        )
        .data,
  );

  group('TrackerServiceHost', () {
    test('says it is ready on start and answers hello', () async {
      expect(rig.bus.sentByService.first.name, TrackerMessages.ready);
      rig.bus.sentByService.clear();
      rig.command(TrackerMessages.hello);
      expect(rig.bus.sentByService.single.name, TrackerMessages.ready);
    });

    test(
      'start follows the session, saves the request and reports it',
      () async {
        rig.command(TrackerMessages.start, rig.startCommand);
        await rig.settle();

        expect(rig.tracker.isTracking, isTrue);
        final snapshot = lastSnapshot();
        expect(snapshot.tracking, isTrue);
        expect(snapshot.entryId, 'entry-1');
        final saved = await rig.storage.read(
          TrackingStorageKeys.serviceRequest,
        );
        expect(saved, isNotNull);
        expect(
          (jsonDecode(saved!) as Map<String, dynamic>)['request']['entryId'],
          'entry-1',
        );
        // The service stays: the idle timer must not end a tracking service.
        expect(rig.bus.stopCalls, 0);
      },
    );

    test('pause and resume follow the app\'s commands', () async {
      rig.command(TrackerMessages.start, rig.startCommand);
      rig.command(TrackerMessages.pause, {
        'reason': PauseReason.breakTime.name,
      });
      await rig.settle();
      expect(lastSnapshot().paused, isTrue);

      rig.command(TrackerMessages.resume, {
        'reason': PauseReason.breakTime.name,
      });
      await rig.settle();
      expect(lastSnapshot().paused, isFalse);
    });

    test('start can begin already paused', () async {
      rig.command(TrackerMessages.start, {
        ...rig.startCommand,
        'pausedFor': PauseReason.breakTime.name,
      });
      await rig.settle();
      expect(rig.tracker.isPaused, isTrue);
    });

    test('ignores unknown pause reasons', () async {
      rig.command(TrackerMessages.start, rig.startCommand);
      rig.command(TrackerMessages.pause, {'reason': 'lunch'});
      await rig.settle();
      expect(rig.tracker.isPaused, isFalse);
    });

    test(
      'stop ends tracking, forgets the request and ends the service',
      () async {
        rig.command(TrackerMessages.start, rig.startCommand);
        await rig.settle();

        rig.command(TrackerMessages.stop);
        await rig.settle();

        expect(rig.tracker.isTracking, isFalse);
        expect(
          await rig.storage.read(TrackingStorageKeys.serviceRequest),
          isNull,
        );
        expect(lastSnapshot().tracking, isFalse);
        expect(rig.bus.stopCalls, 1);
      },
    );

    test('stop keeps retrying reports that are still waiting', () async {
      rig.command(TrackerMessages.start, rig.startCommand);
      await rig.settle();
      rig.reporter.offline = true;
      for (var i = 0; i < 40; i++) {
        rig.clock.advance(const Duration(seconds: 30));
        rig.source.emit(outsideFix);
        await rig.tracker.idle;
      }
      expect(rig.tracker.hasPendingReports, isTrue);
      final attemptsBefore = rig.reporter.attempts;

      rig.command(TrackerMessages.stop);
      await rig.settle();
      // Back online while the service is still retrying.
      rig.reporter.offline = false;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await rig.settle();

      expect(rig.reporter.attempts, greaterThan(attemptsBefore));
      expect(rig.reporter.alerts, isNotEmpty);
      expect(rig.bus.stopCalls, 1);
    });

    test('a start during the final retries keeps the service alive', () async {
      rig.command(TrackerMessages.start, rig.startCommand);
      await rig.settle();
      rig.reporter.offline = true;
      for (var i = 0; i < 40; i++) {
        rig.clock.advance(const Duration(seconds: 30));
        rig.source.emit(outsideFix);
        await rig.tracker.idle;
      }

      rig.command(TrackerMessages.stop);
      rig.command(TrackerMessages.start, rig.startCommand);
      await rig.settle();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await rig.settle();

      expect(rig.tracker.isTracking, isTrue);
      expect(rig.bus.stopCalls, 0);
    });

    test('clear notice reaches the tracker', () async {
      rig.command(TrackerMessages.clearNotice);
      await rig.settle();
      expect(rig.tracker.interruptionNotice, isNull);
    });
  });

  group('TrackerServiceHost without the app', () {
    test('carries on with a saved request', () async {
      final clock = TestClock();
      final storage = MemoryTrackingStorage();
      await storage.write(
        TrackingStorageKeys.serviceRequest,
        jsonEncode({
          'request': trackingRequest().toJson(),
          'savedAt': DateTime.utc(2026, 3, 2, 3).toIso8601String(),
        }),
      );
      final restarted = _ServiceRig(storage: storage, clock: clock);
      restarted.hostClock = DateTime.utc(2026, 3, 2, 4);
      await restarted.host.run();
      await restarted.settle();

      expect(restarted.tracker.isTracking, isTrue);
      expect(restarted.tracker.trackedEntryId, 'entry-1');
      await restarted.dispose();
    });

    test('drops a stale saved request', () async {
      final storage = MemoryTrackingStorage();
      await storage.write(
        TrackingStorageKeys.serviceRequest,
        jsonEncode({
          'request': trackingRequest().toJson(),
          'savedAt': DateTime.utc(2026, 2, 1).toIso8601String(),
        }),
      );
      final restarted = _ServiceRig(storage: storage);
      await restarted.host.run();
      await restarted.settle();

      expect(restarted.tracker.isTracking, isFalse);
      expect(await storage.read(TrackingStorageKeys.serviceRequest), isNull);
      await restarted.dispose();
    });

    test('drops an unreadable saved request', () async {
      final storage = MemoryTrackingStorage();
      await storage.write(TrackingStorageKeys.serviceRequest, 'not json');
      final restarted = _ServiceRig(storage: storage);
      await restarted.host.run();

      expect(restarted.tracker.isTracking, isFalse);
      expect(await storage.read(TrackingStorageKeys.serviceRequest), isNull);
      await restarted.dispose();
    });

    test('ends itself when nothing arrives to track', () async {
      final idle = _ServiceRig(idleGrace: const Duration(milliseconds: 20));
      await idle.host.run();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(idle.bus.stopCalls, 1);
      await idle.dispose();
    });
  });
}

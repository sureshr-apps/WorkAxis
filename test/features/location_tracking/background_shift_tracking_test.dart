import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/location_tracking/data/background/background_shift_tracking.dart';
import 'package:workaxis/features/location_tracking/data/background/tracker_protocol.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_request.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_state.dart';

import 'background_tracking_fakes.dart';
import 'location_tracking_fakes.dart';

void main() {
  late FakeTrackerBus bus;
  late BackgroundShiftTracking tracking;

  /// Plays the service: answers every hello with ready, like the host does.
  void answerHellos() {
    bus.service.on(TrackerMessages.hello).listen((_) {
      bus.service.send(TrackerMessages.ready, TrackerSnapshot.idle.toJson());
    });
  }

  setUp(() {
    bus = FakeTrackerBus();
    tracking = BackgroundShiftTracking(
      channel: bus.app,
      helloTimeout: const Duration(milliseconds: 40),
      startTimeout: const Duration(milliseconds: 200),
      helloEvery: const Duration(milliseconds: 10),
    );
    // Like the controller, which listens as soon as it is built.
    tracking.addListener(() {});
  });

  tearDown(() async {
    tracking.dispose();
    await bus.close();
  });

  group('BackgroundShiftTracking', () {
    test('starts the service, waits for it, then sends the request', () async {
      bus.onServiceStart = answerHellos;

      await tracking.start(trackingRequest());

      expect(bus.startCalls, 1);
      final sent = bus.lastSentByApp(TrackerMessages.start)!;
      expect(
        TrackingRequest.fromJson(
          Map<String, dynamic>.from(sent['request'] as Map),
        ).entryId,
        'entry-1',
      );
      expect(sent.containsKey('pausedFor'), isFalse);
    });

    test('does not start a service that is already running', () async {
      bus.serviceRunning = true;
      answerHellos();

      await tracking.start(trackingRequest(), pausedFor: PauseReason.breakTime);

      expect(bus.startCalls, 0);
      expect(
        bus.lastSentByApp(TrackerMessages.start)!['pausedFor'],
        PauseReason.breakTime.name,
      );
    });

    test(
      'talks without a new handshake once the service has answered',
      () async {
        bus.serviceRunning = true;
        answerHellos();
        await tracking.start(trackingRequest());
        final hellos = bus.namesSentByApp().where(
          (n) => n == TrackerMessages.hello,
        );

        await tracking.start(trackingRequest(warningMinutes: 9));

        expect(
          bus.namesSentByApp().where((n) => n == TrackerMessages.hello).length,
          hellos.length,
        );
        expect(
          bus.namesSentByApp().where((n) => n == TrackerMessages.start).length,
          2,
        );
      },
    );

    test('fails when the service never answers', () async {
      // Nobody answers, even after the service is started.
      await expectLater(
        tracking.start(trackingRequest()),
        throwsA(isA<StateError>()),
      );
      expect(bus.startCalls, 1);
      expect(bus.lastSentByApp(TrackerMessages.start), isNull);
    });

    test('later commands still run after one failed', () async {
      final failed = tracking.start(trackingRequest());
      await expectLater(failed, throwsA(isA<StateError>()));
      bus.serviceRunning = true;
      answerHellos();

      await tracking.start(trackingRequest());

      expect(bus.lastSentByApp(TrackerMessages.start), isNotNull);
    });

    test('mirrors the service\'s snapshots and tells listeners', () async {
      var notifications = 0;
      tracking.addListener(() => notifications++);

      bus.service.send(
        TrackerMessages.snapshot,
        const TrackerSnapshot(
          tracking: true,
          entryId: 'entry-7',
          paused: true,
          fakeLocation: true,
          interruptionNotice: 'It was down.',
        ).toJson(),
      );

      expect(tracking.isTracking, isTrue);
      expect(tracking.trackedEntryId, 'entry-7');
      expect(tracking.isPaused, isTrue);
      // Counting is paused, so a mock location does not matter.
      expect(tracking.isFakeLocationDetected, isFalse);
      expect(tracking.interruptionNotice, 'It was down.');
      expect(notifications, 1);

      // The same snapshot again changes nothing.
      bus.service.send(
        TrackerMessages.snapshot,
        const TrackerSnapshot(
          tracking: true,
          entryId: 'entry-7',
          paused: true,
          fakeLocation: true,
          interruptionNotice: 'It was down.',
        ).toJson(),
      );
      expect(notifications, 1);
    });

    test('clearing the notice clears it here and in the service', () async {
      bus.service.send(
        TrackerMessages.snapshot,
        const TrackerSnapshot(
          tracking: true,
          interruptionNotice: 'It was down.',
        ).toJson(),
      );

      tracking.clearInterruptionNotice();

      expect(tracking.interruptionNotice, isNull);
      expect(bus.namesSentByApp(), contains(TrackerMessages.clearNotice));
    });

    test('pause and resume go to a running service', () async {
      bus.serviceRunning = true;

      await tracking.pause(PauseReason.offSite);
      await tracking.resume(PauseReason.offSite);

      expect(bus.lastSentByApp(TrackerMessages.pause), {
        'reason': PauseReason.offSite.name,
      });
      expect(bus.lastSentByApp(TrackerMessages.resume), {
        'reason': PauseReason.offSite.name,
      });
    });

    test('commands never start a service that is not running', () async {
      await tracking.pause(PauseReason.breakTime);
      await tracking.resume(PauseReason.breakTime);
      await tracking.stop();
      await tracking.onAppResumed();

      expect(bus.startCalls, 0);
      expect(bus.sentByApp, isEmpty);
    });

    test('stop tells the service and forgets the session at once', () async {
      bus.serviceRunning = true;
      bus.service.send(
        TrackerMessages.snapshot,
        const TrackerSnapshot(tracking: true, entryId: 'entry-1').toJson(),
      );

      await tracking.stop();

      expect(bus.namesSentByApp(), contains(TrackerMessages.stop));
      expect(tracking.isTracking, isFalse);
    });

    test('a vanished service clears the mirror', () async {
      bus.service.send(
        TrackerMessages.snapshot,
        const TrackerSnapshot(tracking: true, entryId: 'entry-1').toJson(),
      );
      expect(tracking.isTracking, isTrue);
      bus.serviceRunning = false;

      await tracking.onAppResumed();

      expect(tracking.isTracking, isFalse);
    });

    test('coming back to the app asks the service to catch up', () async {
      bus.serviceRunning = true;

      await tracking.onAppResumed();

      expect(
        bus.namesSentByApp(),
        containsAll([TrackerMessages.hello, TrackerMessages.appResumed]),
      );
    });
  });
}

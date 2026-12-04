import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/location_tracking/domain/models/location_observation.dart';
import 'package:workaxis/features/location_tracking/domain/models/outside_reason.dart';
import 'package:workaxis/features/location_tracking/domain/models/pending_report.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_heartbeat.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_state.dart';
import 'package:workaxis/features/location_tracking/domain/services/shift_location_engine.dart';

import 'location_tracking_fakes.dart';

final _t0 = DateTime.utc(2026, 3, 2, 4);

/// Drives the engine with observations at offsets from [_t0].
class _Run {
  _Run({int warning = 10, int alert = 15})
    : state = TrackingState.fresh(
        userId: 'emp-1',
        entryId: 'entry-1',
        geofence: branchGeofence,
        warningMinutes: warning,
        alertMinutes: alert,
      );

  static const engine = ShiftLocationEngine();
  TrackingState state;
  final List<int> warnings = [];
  final List<PendingReport> reports = [];

  List<AlertReport> get alerts => reports.whereType<AlertReport>().toList();
  List<ReturnReport> get returns => reports.whereType<ReturnReport>().toList();

  DateTime at(num minutes) =>
      _t0.add(Duration(milliseconds: (minutes * 60000).round()));

  void _take(EngineResult result) {
    state = result.state;
    for (final effect in result.effects) {
      switch (effect) {
        case ShowWarning():
          warnings.add(effect.minutesUntilAlert);
        case QueueReport():
          reports.add(effect.report);
        case TrackingInterrupted():
          interruptions.add((from: effect.from, to: effect.to));
      }
    }
  }

  final List<({DateTime from, DateTime to})> interruptions = [];

  /// Timer ticks every 30 s from [from] to [to] minutes inclusive (a quiet
  /// position stream, the periodic timer still running).
  void quiet(num from, num to) {
    for (var m = from; m <= to; m += 0.5) {
      tick(m);
    }
  }

  void observe(
    ObservationKind kind,
    num minutes, {
    double lat = 12.98,
    double lon = 77.6,
  }) => _take(
    engine.observe(
      state,
      LocationObservation(
        at: at(minutes),
        kind: kind,
        fix: kind == ObservationKind.inside || kind == ObservationKind.outside
            ? KnownFix(latitude: lat, longitude: lon, accuracyMeters: 12)
            : null,
      ),
    ),
  );

  void outside(num minutes, {double lat = 12.98}) =>
      observe(ObservationKind.outside, minutes, lat: lat);
  void inside(num minutes) => observe(ObservationKind.inside, minutes);
  void off(num minutes) => observe(ObservationKind.unavailable, minutes);
  void blurry(num minutes) => observe(ObservationKind.unreliable, minutes);
  void mocked(num minutes) => observe(ObservationKind.mocked, minutes);

  /// What a restart at [minutes] does ([ShiftLocationEngine.recover]).
  void restartAt(num minutes) => _take(engine.recover(state, at(minutes)));
  void tick(num minutes) => _take(engine.tick(state, at(minutes)));
  void pause(PauseReason reason, num minutes) =>
      _take(engine.pause(state, reason, at(minutes)));
  void resume(PauseReason reason) => _take(engine.resume(state, reason));

  /// Outside observations every 30 s from [from] to [to] minutes inclusive.
  void outsideUntil(num from, num to) {
    for (var m = from; m <= to; m += 0.5) {
      outside(m);
    }
  }
}

void main() {
  group('starting an outside period', () {
    test('needs two outside observations in a row', () {
      final run = _Run()..outside(0);
      expect(run.state.outsideSince, isNull);
      run.outside(0.5);
      expect(run.state.outsideSince, run.at(0));
    });

    test('an inside observation in between restarts the count', () {
      final run = _Run()
        ..outside(0)
        ..inside(0.5)
        ..outside(1);
      expect(run.state.outsideSince, isNull);
      run.outside(1.5);
      expect(run.state.outsideSince, run.at(1));
    });

    test('an ignored (inaccurate) fix neither starts nor resets', () {
      final run = _Run()
        ..outside(0)
        ..blurry(0.5);
      expect(run.state.outsideSince, isNull);
      run.outside(1);
      expect(run.state.outsideSince, run.at(0));

      final reset = _Run()
        ..outside(0)
        ..outside(0.5)
        ..inside(1)
        ..blurry(1.5);
      expect(reset.state.outsideSince, run.at(0));
      expect(reset.state.insideStreak, 1);
    });

    test('unavailable location counts as outside', () {
      final run = _Run()
        ..off(0)
        ..off(0.5);
      expect(run.state.outsideSince, run.at(0));
    });

    test('inside readings alone never start a period', () {
      final run = _Run();
      for (var m = 0.0; m < 30; m += 0.5) {
        run.inside(m);
      }
      expect(run.state.outsideSince, isNull);
      expect(run.reports, isEmpty);
      expect(run.warnings, isEmpty);
    });
  });

  group('warning', () {
    test(
      'fires once, at the warning time, with the time left to the alert',
      () {
        final run = _Run()..outsideUntil(0, 9.5);
        expect(run.warnings, isEmpty);
        run.outside(10);
        expect(run.warnings, [5]);
        run.outsideUntil(10.5, 14);
        expect(run.warnings, [5]);
      },
    );

    test('is counted from the first outside observation', () {
      final run = _Run()
        ..outside(2)
        ..outside(2.5)
        ..quiet(3, 11.5)
        ..outside(11.9);
      expect(run.warnings, isEmpty);
      run.outside(12);
      expect(run.warnings, [5]);
    });

    test('is not repeated for a later period unless it is a new one', () {
      final run = _Run()
        ..outsideUntil(0, 11)
        ..inside(12)
        ..inside(12.5)
        ..outsideUntil(20, 31);
      expect(run.warnings, [5, 5]);
    });

    test('tick fires it when no observation arrives', () {
      final run = _Run()
        ..outside(0)
        ..outside(0.5)
        ..quiet(1, 10);
      expect(run.warnings, [5]);
    });
  });

  group('alert', () {
    test('is reported once at the alert time with the period start', () {
      final run = _Run()..outsideUntil(1, 14.5);
      expect(run.alerts, isEmpty);
      run.outside(16);
      expect(run.alerts, hasLength(1));
      expect(run.alerts.single.outsideSince, run.at(1));
      expect(run.alerts.single.reason, OutsideReason.outside);
      run.outsideUntil(16.5, 25);
      expect(run.alerts, hasLength(1));
    });

    test('carries the last known good fix', () {
      final run = _Run()
        ..outside(0, lat: 12.98)
        ..outside(0.5, lat: 12.981)
        ..quiet(1, 9.5)
        ..outside(10, lat: 12.982)
        ..quiet(10.5, 14.5)
        ..outside(15, lat: 12.983);
      expect(run.alerts.single.fix!.latitude, 12.983);
    });

    test('locationOff reports reason locationOff and keeps the old fix', () {
      final run = _Run()
        ..outside(0, lat: 12.98)
        ..outside(0.5, lat: 12.981);
      for (var m = 1.0; m <= 15; m += 0.5) {
        run.off(m);
      }
      expect(run.alerts.single.reason, OutsideReason.locationOff);
      expect(run.alerts.single.fix!.latitude, 12.981);
    });

    test('the reason is that of the latest observation', () {
      final run = _Run()
        ..outside(0)
        ..off(0.5)
        ..quiet(1, 14.5)
        ..outside(14.9)
        ..off(15);
      expect(run.alerts.single.reason, OutsideReason.locationOff);
    });

    test('locationOff alone, with no fix ever, has no position', () {
      final run = _Run();
      for (var m = 0.0; m <= 15; m += 0.5) {
        run.off(m);
      }
      expect(run.alerts.single.fix, isNull);
    });

    test('a late discovery sends the alert without the warning', () {
      // Observations were sparse (within the tolerance) but the clock ran on.
      final run = _Run()
        ..outside(0)
        ..outside(0.5)
        ..tick(3)
        ..tick(6)
        ..tick(9)
        ..tick(12)
        ..tick(15)
        ..tick(18);
      expect(run.alerts, hasLength(1));
      expect(run.warnings, [5]);
    });
  });

  group('returning', () {
    test('needs two inside observations in a row', () {
      final run = _Run()
        ..outsideUntil(0, 5)
        ..inside(5.5)
        ..outside(6);
      expect(run.state.outsideSince, run.at(0));
      expect(run.state.insideStreak, 0);
    });

    test(
      'after an alert, sends the return at the first inside observation',
      () {
        final run = _Run()
          ..outsideUntil(0, 20)
          ..inside(20.5)
          ..inside(21);
        expect(run.state.outsideSince, isNull);
        expect(run.returns, hasLength(1));
        expect(run.returns.single.outsideSince, run.at(0));
        expect(run.returns.single.returnedAt, run.at(20.5));
        // Alert first, then the return.
        expect(run.reports.map((r) => r.runtimeType), [
          AlertReport,
          ReturnReport,
        ]);
      },
    );

    test('drift back inside the fence for one reading does not end it', () {
      final run = _Run()
        ..outsideUntil(0, 12)
        ..inside(12.5)
        ..outside(13)
        ..inside(13.5)
        ..outside(14)
        ..outside(15.5);
      expect(run.state.outsideSince, run.at(0));
      expect(run.alerts, hasLength(1));
      expect(run.returns, isEmpty);
    });

    test('a short outing sends nothing at all', () {
      final run = _Run()
        ..outsideUntil(0, 6)
        ..inside(6.5)
        ..inside(7);
      expect(run.state.outsideSince, isNull);
      expect(run.reports, isEmpty);
      expect(run.warnings, isEmpty);
    });

    test('an outing that warned but never alerted sends no reports', () {
      final run = _Run()
        ..outsideUntil(0, 12)
        ..inside(12.5)
        ..inside(13);
      expect(run.warnings, [5]);
      expect(run.reports, isEmpty);
    });

    test('leaving again starts a fresh period with its own timers', () {
      final run = _Run()
        ..outsideUntil(0, 16)
        ..inside(17)
        ..inside(17.5)
        ..outsideUntil(30, 46);
      expect(run.alerts, hasLength(2));
      expect(run.alerts.last.outsideSince, run.at(30));
    });

    test(
      'the alert is not lost when the return is confirmed at the alert time',
      () {
        final run = _Run()
          ..outsideUntil(0, 14)
          ..inside(15)
          ..inside(15.5);
        expect(run.alerts, hasLength(1));
        expect(run.returns, hasLength(1));
      },
    );

    test('a return confirmed just before the alert time sends nothing', () {
      final run = _Run()
        ..outsideUntil(0, 14)
        ..inside(14.5)
        ..inside(15);
      expect(run.reports, isEmpty);
    });
  });

  group('pausing', () {
    test(
      'a pause clears an open period without a report when no alert was sent',
      () {
        final run = _Run()
          ..outsideUntil(0, 8)
          ..pause(PauseReason.breakTime, 9);
        expect(run.state.outsideSince, isNull);
        expect(run.reports, isEmpty);
        expect(run.state.isPaused, isTrue);
      },
    );

    test('a pause after an alert sends the return at the pause time', () {
      final run = _Run()
        ..outsideUntil(0, 16)
        ..pause(PauseReason.offSite, 17);
      expect(run.returns, hasLength(1));
      expect(run.returns.single.returnedAt, run.at(17));
      expect(run.returns.single.outsideSince, run.at(0));
    });

    test('observations are ignored while paused', () {
      final run = _Run()..pause(PauseReason.breakTime, 0);
      for (var m = 1.0; m < 40; m += 0.5) {
        run.outside(m);
      }
      expect(run.state.outsideSince, isNull);
      expect(run.reports, isEmpty);
      expect(run.warnings, isEmpty);
      run.tick(60);
      expect(run.reports, isEmpty);
    });

    test('resuming starts counting from scratch', () {
      final run = _Run()
        ..outsideUntil(0, 8)
        ..pause(PauseReason.breakTime, 9)
        ..resume(PauseReason.breakTime)
        ..outside(30)
        ..outside(30.5);
      expect(run.state.outsideSince, run.at(30));
      run
        ..quiet(31, 39.5)
        ..outside(40);
      expect(run.warnings, [5]);
    });

    test('stays paused until every reason is resumed', () {
      final run = _Run()
        ..pause(PauseReason.breakTime, 0)
        ..pause(PauseReason.offSite, 1)
        ..resume(PauseReason.breakTime)
        ..outside(2)
        ..outside(2.5);
      expect(run.state.outsideSince, isNull);
      run.resume(PauseReason.offSite);
      run
        ..outside(3)
        ..outside(3.5);
      expect(run.state.outsideSince, run.at(3));
    });

    test('a second pause reason while paused sends nothing extra', () {
      final run = _Run()
        ..outsideUntil(0, 16)
        ..pause(PauseReason.breakTime, 17)
        ..pause(PauseReason.offSite, 18);
      expect(run.returns, hasLength(1));
    });
  });

  group('persistence', () {
    test(
      'state survives a JSON round trip mid-outing and keeps its timers',
      () {
        final run = _Run()
          ..outsideUntil(0, 6)
          ..outside(7, lat: 12.9912);
        final restored = TrackingState.fromJson(
          jsonDecode(jsonEncode(run.state.toJson())) as Map<String, dynamic>,
        );
        expect(restored.outsideSince, run.at(0));
        expect(restored.lastFix!.latitude, 12.9912);

        final after = _Run()..state = restored;
        after
          ..quiet(7.5, 9.5)
          ..outside(10);
        expect(after.warnings, [5]);
        after
          ..quiet(10.5, 14.5)
          ..outside(15);
        expect(after.alerts.single.outsideSince, run.at(0));
      },
    );

    test('pauses, streaks and flags are preserved', () {
      final state = TrackingState.fromJson(
        jsonDecode(
          jsonEncode(
            (_Run()
                  ..outsideUntil(0, 16)
                  ..inside(17)
                  ..pause(PauseReason.offSite, 18))
                .state
                .toJson(),
          ),
        ) as Map<String, dynamic>,
      );
      expect(state.pauses, {PauseReason.offSite});
      expect(state.outsideSince, isNull);

      final flagged = TrackingState.fromJson(
        jsonDecode(jsonEncode((_Run()..outsideUntil(0, 16)).state.toJson()))
            as Map<String, dynamic>,
      );
      expect(flagged.warned, isTrue);
      expect(flagged.alertReported, isTrue);
    });

    test('run bookkeeping survives a JSON round trip', () {
      final run = _Run()
        ..outside(0)
        ..restartAt(20);
      final restored = TrackingState.fromJson(
        jsonDecode(jsonEncode(run.state.toJson())) as Map<String, dynamic>,
      );
      expect(restored.runStartedAt, run.at(20));
      expect(restored.lastActiveAt, run.at(20));
      expect(restored.previousRunEndedAt, run.at(0));
    });

    test('state saved by an older version loads without the new fields', () {
      final json = _Run().state.toJson()
        ..remove('runStartedAt')
        ..remove('lastActiveAt')
        ..remove('previousRunEndedAt');
      final restored = TrackingState.fromJson(json);
      expect(restored.runStartedAt, isNull);
      expect(restored.lastActiveAt, isNull);
      expect(restored.previousRunEndedAt, isNull);
      final run = _Run()..state = restored;
      run.restartAt(5);
      // Nothing is known about the gap: a new run starts, nothing is reported.
      expect(run.state.runStartedAt, run.at(5));
      expect(run.state.previousRunEndedAt, isNull);
      expect(run.reports, isEmpty);
      expect(run.interruptions, isEmpty);
    });

    test('reports survive a JSON round trip', () {
      final alert = AlertReport(
        outsideSince: _t0,
        reason: OutsideReason.locationOff,
        fix: const KnownFix(latitude: 1, longitude: 2, accuracyMeters: 3),
      );
      final ret = ReturnReport(
        outsideSince: _t0,
        returnedAt: _t0.add(const Duration(minutes: 20)),
      );
      final a = PendingReport.fromJson(alert.toJson()) as AlertReport;
      final r = PendingReport.fromJson(ret.toJson()) as ReturnReport;
      expect(a.reason, OutsideReason.locationOff);
      expect(a.fix!.accuracyMeters, 3);
      expect(r.returnedAt, ret.returnedAt);
      expect(r.estimated, isFalse);
      expect(ret.toJson().containsKey('estimated'), isFalse);
      final estimated = ReturnReport(
        outsideSince: _t0,
        returnedAt: _t0,
        estimated: true,
      );
      expect(estimated.toJson()['estimated'], isTrue);
      expect(
        (PendingReport.fromJson(estimated.toJson()) as ReturnReport).estimated,
        isTrue,
      );
    });
  });

  group('interruption (restart after the app or phone was down)', () {
    test('a reported alert is closed as an estimated return at the last '
        'active time and the period is cleared', () {
      final run = _Run()
        ..outsideUntil(0, 16)
        ..restartAt(60);
      expect(run.returns, hasLength(1));
      expect(run.returns.single.estimated, isTrue);
      expect(run.returns.single.outsideSince, run.at(0));
      expect(run.returns.single.returnedAt, run.at(16));
      expect(run.state.outsideSince, isNull);
      expect(run.state.alertReported, isFalse);
      expect(run.state.warned, isFalse);
      expect(run.state.outsideStreak, 0);
      expect(run.state.runStartedAt, run.at(60));
      expect(run.state.previousRunEndedAt, run.at(16));
      expect(run.interruptions.single.from, run.at(16));
      expect(run.interruptions.single.to, run.at(60));
    });

    test('an unreported period is discarded and nothing fires afterwards', () {
      final run = _Run()
        ..outsideUntil(0, 8)
        ..restartAt(40);
      expect(run.reports, isEmpty);
      expect(run.state.outsideSince, isNull);
      expect(run.state.warned, isFalse);
      // A stale timer must not alert or warn.
      run.tick(40.5);
      expect(run.reports, isEmpty);
      expect(run.warnings, isEmpty);
    });

    test('a half-confirmed streak is discarded too', () {
      final run = _Run()
        ..outside(0)
        ..restartAt(30);
      expect(run.state.outsideStreak, 0);
      run.outside(30.5);
      expect(run.state.outsideSince, isNull);
    });

    test('a short gap (at most 3 minutes) restores everything unchanged', () {
      final run = _Run()..outsideUntil(0, 8);
      final before = run.state;
      run.restartAt(11);
      expect(identical(run.state, before), isTrue);
      expect(run.state.runStartedAt, run.at(0));
      expect(run.state.previousRunEndedAt, isNull);
      expect(run.state.outsideSince, run.at(0));
      expect(run.reports, isEmpty);
      expect(run.interruptions, isEmpty);
    });

    test('a gap just over 3 minutes is an interruption', () {
      final run = _Run()
        ..outside(0)
        ..restartAt(3.1);
      expect(run.state.runStartedAt, run.at(3.1));
      expect(run.state.previousRunEndedAt, run.at(0));
    });

    test('a paused state keeps its pause and reports no previous run', () {
      final run = _Run()
        ..outside(0)
        ..pause(PauseReason.breakTime, 1)
        ..restartAt(90);
      expect(run.state.isPaused, isTrue);
      expect(run.state.runStartedAt, run.at(90));
      expect(run.state.previousRunEndedAt, isNull);
      expect(run.interruptions, isEmpty);
      expect(run.reports, isEmpty);
    });

    test('a tick that finds the tracker long suspended settles it first', () {
      final run = _Run()..outsideUntil(0, 16);
      run.tick(120);
      expect(run.alerts, hasLength(1));
      expect(run.returns.single.estimated, isTrue);
      expect(run.returns.single.returnedAt, run.at(16));
      expect(run.state.outsideSince, isNull);
    });

    test('every observation and tick records the last active time', () {
      final run = _Run()
        ..outside(0)
        ..tick(1)
        ..pause(PauseReason.breakTime, 2);
      expect(run.state.lastActiveAt, run.at(2));
      run.tick(2.5);
      expect(run.state.lastActiveAt, run.at(2.5));
      run.outside(3);
      expect(run.state.lastActiveAt, run.at(3));
    });
  });

  group('fake location', () {
    test('a mocked fix is outside with reason mockedLocation', () {
      final run = _Run()
        ..mocked(0)
        ..mocked(0.5);
      expect(run.state.outsideSince, run.at(0));
      expect(run.state.lastReason, OutsideReason.mockedLocation);
      run.quiet(1, 15);
      expect(run.alerts.single.reason, OutsideReason.mockedLocation);
      expect(run.alerts.single.outsideSince, run.at(0));
    });

    test('follows the same two-in-a-row start rule', () {
      final run = _Run()
        ..mocked(0)
        ..inside(0.5)
        ..mocked(1);
      expect(run.state.outsideSince, isNull);
    });

    test('never resets an outside period, whatever it says', () {
      final run = _Run()
        ..outsideUntil(0, 5)
        ..mocked(5.5)
        ..mocked(6)
        ..mocked(6.5);
      expect(run.state.outsideSince, run.at(0));
      expect(run.state.insideStreak, 0);
    });

    test('does not replace the last real position', () {
      final run = _Run()
        ..outside(0, lat: 12.98)
        ..outside(0.5, lat: 12.981)
        ..mocked(1);
      expect(run.state.lastFix!.latitude, 12.981);
    });
  });

  group('heartbeat status', () {
    test('inside, outside, unavailable and paused', () {
      final run = _Run()..inside(0);
      expect(_Run.engine.heartbeatStatus(run.state), HeartbeatStatus.inside);
      run.outside(1);
      // Not confirmed yet: still inside.
      expect(_Run.engine.heartbeatStatus(run.state), HeartbeatStatus.inside);
      run.outside(1.5);
      expect(_Run.engine.heartbeatStatus(run.state), HeartbeatStatus.outside);
      run.off(2);
      expect(
        _Run.engine.heartbeatStatus(run.state),
        HeartbeatStatus.unavailable,
      );
      run.mocked(2.5);
      expect(_Run.engine.heartbeatStatus(run.state), HeartbeatStatus.outside);
      run.pause(PauseReason.offSite, 3);
      expect(_Run.engine.heartbeatStatus(run.state), HeartbeatStatus.paused);
    });
  });
}

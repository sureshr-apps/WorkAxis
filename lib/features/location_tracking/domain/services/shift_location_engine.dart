import 'package:workaxis/features/location_tracking/domain/models/location_observation.dart';
import 'package:workaxis/features/location_tracking/domain/models/outside_reason.dart';
import 'package:workaxis/features/location_tracking/domain/models/pending_report.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_heartbeat.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_state.dart';

/// Something the caller must do as a result of a step.
sealed class EngineEffect {
  const EngineEffect();
}

/// Show the employee the local warning.
class ShowWarning extends EngineEffect {
  const ShowWarning({required this.minutesUntilAlert});

  /// How long until the manager is alerted.
  final int minutesUntilAlert;
}

/// Send [report] to the server (via the retry queue).
class QueueReport extends EngineEffect {
  const QueueReport(this.report);

  final PendingReport report;
}

/// Tracking was down from [from] to [to] (app killed, phone off or restarted).
/// The caller tells the employee when it lasted long enough to matter.
class TrackingInterrupted extends EngineEffect {
  const TrackingInterrupted({required this.from, required this.to});

  final DateTime from;
  final DateTime to;
}

/// The next state and the effects of one engine step.
class EngineResult {
  const EngineResult(this.state, [this.effects = const []]);

  final TrackingState state;
  final List<EngineEffect> effects;
}

/// The shift location rules as a pure state machine: observations and the
/// clock go in, a new [TrackingState] and [EngineEffect]s come out. It does no
/// I/O, so every rule is testable without a device.
///
/// Rules:
/// - An outside period starts only after 2 outside observations in a row and
///   is dated from the first of them; it ends only after 2 inside
///   observations in a row (so drift at the fence edge cannot reset it).
/// - Unavailable location counts as outside; an unreliable fix is ignored.
/// - The warning fires once at the warning time, the alert report once at
///   the alert time. A period that ends sooner sends nothing.
/// - After an alert, the end of the period is reported as a return.
/// - While paused (break, off-site) nothing is counted and no period is open.
/// - A mocked (fake) fix is outside, never inside, with its own reason.
/// - Every step records when tracking was last running. If that is further
///   than [interruptionTolerance] in the past, tracking was down: an outside
///   period is never carried across the unobserved time ([recover]).
class ShiftLocationEngine {
  const ShiftLocationEngine();

  /// Consecutive observations needed to start or end an outside period.
  static const int confirmations = 2;

  /// Longest silence that still counts as "running" (a normal app resume).
  /// Beyond it tracking was interrupted.
  static const Duration interruptionTolerance = Duration(minutes: 3);

  EngineResult observe(TrackingState state, LocationObservation observation) {
    final recovered = recover(state, observation.at);
    final stepped = _observe(recovered.state, observation);
    return _after(recovered, stepped, observation.at);
  }

  EngineResult _observe(TrackingState state, LocationObservation observation) {
    if (state.isPaused) return EngineResult(state);
    switch (observation.kind) {
      case ObservationKind.unreliable:
        return _advance(state, observation.at);
      case ObservationKind.inside:
        return _observeInside(state, observation);
      case ObservationKind.outside:
      case ObservationKind.unavailable:
      case ObservationKind.mocked:
        return _observeOutside(state, observation);
    }
  }

  /// Re-checks the timers at [now] without a new observation, so the warning
  /// and the alert still fire when the position stream is quiet. When the
  /// tracker itself was suspended for longer than the tolerance, the stale
  /// period is settled first so no timer fires from it.
  EngineResult tick(TrackingState state, DateTime now) {
    final recovered = recover(state, now);
    final current = recovered.state;
    final stepped = current.isPaused
        ? EngineResult(current)
        : _advance(current, now);
    return _after(recovered, stepped, now);
  }

  /// Settles the state when tracking (re)starts or wakes at [now].
  ///
  /// - No saved activity (state from an older version): a new run begins now.
  /// - Silent for no more than the tolerance (a normal app resume): unchanged.
  /// - Silent for longer: tracking was interrupted. A reported outside period
  ///   is closed as an estimated return at the last active time (the server
  ///   covers the unobserved time with a gap alert, so it must not also count
  ///   as outside); an unreported one is discarded. A new run begins now, and
  ///   its end is passed on to the server unless counting was paused.
  EngineResult recover(TrackingState state, DateTime now) {
    final last = state.lastActiveAt;
    if (last == null) {
      return EngineResult(state.withRunStarted(now));
    }
    if (now.difference(last) <= interruptionTolerance) {
      return EngineResult(state);
    }
    final effects = <EngineEffect>[];
    final since = state.outsideSince;
    if (since != null && state.alertReported) {
      effects.add(
        QueueReport(
          ReturnReport(outsideSince: since, returnedAt: last, estimated: true),
        ),
      );
    }
    final restarted = state.clearedOutside().withRunStarted(
      now,
      previousEndedAt: state.isPaused ? null : last,
    );
    if (!state.isPaused) {
      effects.add(TrackingInterrupted(from: last, to: now));
    }
    return EngineResult(restarted, effects);
  }

  /// What a heartbeat reports about [state].
  HeartbeatStatus heartbeatStatus(TrackingState state) {
    if (state.isPaused) return HeartbeatStatus.paused;
    if (state.outsideSince == null) return HeartbeatStatus.inside;
    return state.lastReason == OutsideReason.locationOff
        ? HeartbeatStatus.unavailable
        : HeartbeatStatus.outside;
  }

  /// The effects of [first] then [second], on [second]'s state stamped as
  /// active at [at].
  EngineResult _after(EngineResult first, EngineResult second, DateTime at) =>
      EngineResult(second.state.withActivity(at), [
        ...first.effects,
        ...second.effects,
      ]);

  /// Stops counting. An open period ends here; when its alert was already
  /// reported the end is reported as a return at [now].
  EngineResult pause(TrackingState state, PauseReason reason, DateTime now) {
    if (state.pauses.contains(reason)) return EngineResult(state);
    final pauses = {...state.pauses, reason};
    if (state.isPaused) {
      return EngineResult(state.withPauses(pauses));
    }
    final advanced = _advance(state, now);
    final effects = [...advanced.effects];
    final current = advanced.state;
    if (current.outsideSince != null && current.alertReported) {
      effects.add(
        QueueReport(
          ReturnReport(outsideSince: current.outsideSince!, returnedAt: now),
        ),
      );
    }
    return EngineResult(
      current.clearedOutside().withPauses(pauses).withActivity(now),
      effects,
    );
  }

  /// Removes [reason]; observations count again once no pause remains.
  EngineResult resume(TrackingState state, PauseReason reason) {
    if (!state.pauses.contains(reason)) return EngineResult(state);
    return EngineResult(
      state.withPauses({...state.pauses}..remove(reason)).clearedOutside(),
    );
  }

  EngineResult _observeInside(
    TrackingState state,
    LocationObservation observation,
  ) {
    var next = state.withObservedFix(observation.fix, null);
    if (next.outsideSince == null) {
      return EngineResult(next.withOutsideStreak(0, null));
    }
    final streak = next.insideStreak + 1;
    next = next.withInsideStreak(
      streak,
      next.insideStreakStartedAt ?? observation.at,
    );
    if (streak < confirmations) return EngineResult(next);

    // Back inside for good: the period ended when the streak began.
    final ended = _advance(next, observation.at);
    final effects = [...ended.effects];
    final period = ended.state;
    if (period.alertReported) {
      effects.add(
        QueueReport(
          ReturnReport(
            outsideSince: period.outsideSince!,
            returnedAt: period.insideStreakStartedAt!,
          ),
        ),
      );
    }
    return EngineResult(period.clearedOutside(), effects);
  }

  EngineResult _observeOutside(
    TrackingState state,
    LocationObservation observation,
  ) {
    var next = state
        .withObservedFix(observation.fix, observation.reason)
        .withInsideStreak(0, null);
    if (next.outsideSince == null) {
      final streak = next.outsideStreak + 1;
      final startedAt = next.outsideStreakStartedAt ?? observation.at;
      next = streak >= confirmations
          ? next.withOutsideSince(startedAt)
          : next.withOutsideStreak(streak, startedAt);
    }
    return _advance(next, observation.at);
  }

  /// Fires whichever of the warning and the alert is due. While a return is
  /// being confirmed the clock stands still at the first inside observation.
  EngineResult _advance(TrackingState state, DateTime now) {
    final since = state.outsideSince;
    if (since == null) return EngineResult(state);
    final measuredAt = state.insideStreakStartedAt ?? now;
    final elapsed = measuredAt.difference(since);
    final alertDue = elapsed >= Duration(minutes: state.alertMinutes);
    final warningDue = elapsed >= Duration(minutes: state.warningMinutes);
    var next = state;
    final effects = <EngineEffect>[];
    if (!next.warned && warningDue) {
      next = next.withWarned();
      // Late discovery (e.g. after a restart): the alert supersedes it.
      if (!alertDue) {
        effects.add(
          ShowWarning(
            minutesUntilAlert: state.alertMinutes - state.warningMinutes,
          ),
        );
      }
    }
    if (!next.alertReported && alertDue) {
      next = next.withAlertReported();
      effects.add(
        QueueReport(
          AlertReport(
            outsideSince: since,
            reason: next.lastReason,
            fix: next.lastFix,
          ),
        ),
      );
    }
    return EngineResult(next, effects);
  }
}

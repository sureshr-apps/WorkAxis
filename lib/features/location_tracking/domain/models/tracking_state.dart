import 'package:workaxis/features/location_tracking/domain/models/geofence.dart';
import 'package:workaxis/features/location_tracking/domain/models/location_observation.dart';
import 'package:workaxis/features/location_tracking/domain/models/outside_reason.dart';

/// Why observations are not being counted right now.
enum PauseReason {
  /// The employee is on a break.
  breakTime,

  /// The employee is on an off-site assignment.
  offSite,
}

/// Everything the engine knows about the open session. Persisted after every
/// change so a restart mid-shift continues the same outside period.
class TrackingState {
  const TrackingState({
    required this.userId,
    required this.entryId,
    required this.geofence,
    required this.warningMinutes,
    required this.alertMinutes,
    this.pauses = const {},
    this.outsideSince,
    this.outsideStreak = 0,
    this.outsideStreakStartedAt,
    this.insideStreak = 0,
    this.insideStreakStartedAt,
    this.warned = false,
    this.alertReported = false,
    this.lastReason = OutsideReason.outside,
    this.lastFix,
    this.runStartedAt,
    this.lastActiveAt,
    this.previousRunEndedAt,
  });

  factory TrackingState.fromJson(Map<String, dynamic> json) {
    DateTime? time(String key) =>
        json[key] == null ? null : DateTime.parse(json[key] as String).toUtc();
    final fix = json['lastFix'];
    return TrackingState(
      userId: json['userId'] as String,
      entryId: json['entryId'] as String,
      geofence: Geofence.fromJson(
        Map<String, dynamic>.from(json['geofence'] as Map),
      ),
      warningMinutes: json['warningMinutes'] as int,
      alertMinutes: json['alertMinutes'] as int,
      pauses: {
        for (final name in (json['pauses'] as List? ?? const []))
          ...PauseReason.values.where((reason) => reason.name == name),
      },
      outsideSince: time('outsideSince'),
      outsideStreak: json['outsideStreak'] as int? ?? 0,
      outsideStreakStartedAt: time('outsideStreakStartedAt'),
      insideStreak: json['insideStreak'] as int? ?? 0,
      insideStreakStartedAt: time('insideStreakStartedAt'),
      warned: json['warned'] as bool? ?? false,
      alertReported: json['alertReported'] as bool? ?? false,
      lastReason: OutsideReason.fromWire(json['lastReason'] as String?),
      lastFix: fix is Map
          ? KnownFix.fromJson(Map<String, dynamic>.from(fix))
          : null,
      runStartedAt: time('runStartedAt'),
      lastActiveAt: time('lastActiveAt'),
      previousRunEndedAt: time('previousRunEndedAt'),
    );
  }

  /// The shift just started (or was found open): nothing observed yet.
  const TrackingState.fresh({
    required String userId,
    required String entryId,
    required Geofence geofence,
    required int warningMinutes,
    required int alertMinutes,
    Set<PauseReason> pauses = const {},
    DateTime? startedAt,
  }) : this(
         userId: userId,
         entryId: entryId,
         geofence: geofence,
         warningMinutes: warningMinutes,
         alertMinutes: alertMinutes,
         pauses: pauses,
         runStartedAt: startedAt,
         lastActiveAt: startedAt,
       );

  final String userId;

  /// The attendance entry (session) being tracked.
  final String entryId;
  final Geofence geofence;
  final int warningMinutes;
  final int alertMinutes;
  final Set<PauseReason> pauses;

  /// Start of the current outside period (its first outside observation);
  /// null while inside or not yet confirmed.
  final DateTime? outsideSince;

  /// Consecutive outside observations before a period is confirmed.
  final int outsideStreak;
  final DateTime? outsideStreakStartedAt;

  /// Consecutive inside observations while a period is open.
  final int insideStreak;
  final DateTime? insideStreakStartedAt;

  /// The employee warning was already shown for this period.
  final bool warned;

  /// The alert was already reported (queued) for this period.
  final bool alertReported;

  /// Reason of the latest outside observation.
  final OutsideReason lastReason;

  /// Last reliable position seen.
  final KnownFix? lastFix;

  /// When the current continuous run of tracking began. It restarts after the
  /// phone or the app was down. Null only in state saved by an older version.
  final DateTime? runStartedAt;

  /// The last moment the tracker was known to be running (any observation or
  /// timer tick). A long distance from "now" at restart means it was down.
  final DateTime? lastActiveAt;

  /// When the previous run ended, kept until a heartbeat that carries it
  /// reaches the server.
  final DateTime? previousRunEndedAt;

  bool get isPaused => pauses.isNotEmpty;

  /// Same session with the organization settings of a newer load.
  TrackingState withSettings({
    required Geofence geofence,
    required int warningMinutes,
    required int alertMinutes,
  }) => _copy(
    geofence: geofence,
    warningMinutes: warningMinutes,
    alertMinutes: alertMinutes,
  );

  TrackingState withPauses(Set<PauseReason> value) => _copy(pauses: value);

  /// Forgets the outside period and both streaks (inside, paused, or ended).
  TrackingState clearedOutside() => TrackingState(
    userId: userId,
    entryId: entryId,
    geofence: geofence,
    warningMinutes: warningMinutes,
    alertMinutes: alertMinutes,
    pauses: pauses,
    lastReason: lastReason,
    lastFix: lastFix,
    runStartedAt: runStartedAt,
    lastActiveAt: lastActiveAt,
    previousRunEndedAt: previousRunEndedAt,
  );

  TrackingState withObservedFix(KnownFix? fix, OutsideReason? reason) =>
      _copy(lastFix: fix ?? lastFix, lastReason: reason ?? lastReason);

  TrackingState withOutsideStreak(int count, DateTime? startedAt) =>
      TrackingState(
        userId: userId,
        entryId: entryId,
        geofence: geofence,
        warningMinutes: warningMinutes,
        alertMinutes: alertMinutes,
        pauses: pauses,
        outsideSince: outsideSince,
        outsideStreak: count,
        outsideStreakStartedAt: startedAt,
        insideStreak: insideStreak,
        insideStreakStartedAt: insideStreakStartedAt,
        warned: warned,
        alertReported: alertReported,
        lastReason: lastReason,
        lastFix: lastFix,
        runStartedAt: runStartedAt,
        lastActiveAt: lastActiveAt,
        previousRunEndedAt: previousRunEndedAt,
      );

  TrackingState withInsideStreak(int count, DateTime? startedAt) =>
      TrackingState(
        userId: userId,
        entryId: entryId,
        geofence: geofence,
        warningMinutes: warningMinutes,
        alertMinutes: alertMinutes,
        pauses: pauses,
        outsideSince: outsideSince,
        outsideStreak: outsideStreak,
        outsideStreakStartedAt: outsideStreakStartedAt,
        insideStreak: count,
        insideStreakStartedAt: startedAt,
        warned: warned,
        alertReported: alertReported,
        lastReason: lastReason,
        lastFix: lastFix,
        runStartedAt: runStartedAt,
        lastActiveAt: lastActiveAt,
        previousRunEndedAt: previousRunEndedAt,
      );

  /// A confirmed outside period beginning at [since].
  TrackingState withOutsideSince(DateTime since) => TrackingState(
    userId: userId,
    entryId: entryId,
    geofence: geofence,
    warningMinutes: warningMinutes,
    alertMinutes: alertMinutes,
    pauses: pauses,
    outsideSince: since,
    lastReason: lastReason,
    lastFix: lastFix,
    runStartedAt: runStartedAt,
    lastActiveAt: lastActiveAt,
    previousRunEndedAt: previousRunEndedAt,
  );

  TrackingState withWarned() => _copy(warned: true);

  TrackingState withAlertReported() => _copy(alertReported: true);

  /// The tracker was running at [at].
  TrackingState withActivity(DateTime at) => _copy(lastActiveAt: at);

  /// A new continuous run begins at [at]; [previousEndedAt] is when the one
  /// before it ended (null when that is not to be reported).
  TrackingState withRunStarted(DateTime at, {DateTime? previousEndedAt}) =>
      _copy(
        runStartedAt: at,
        lastActiveAt: at,
        previousRunEndedAt: previousEndedAt,
        clearPreviousRunEndedAt: previousEndedAt == null,
      );

  /// The server received the previous run's end; it is not sent again.
  TrackingState withPreviousRunReported() =>
      _copy(clearPreviousRunEndedAt: true);

  TrackingState _copy({
    Geofence? geofence,
    int? warningMinutes,
    int? alertMinutes,
    Set<PauseReason>? pauses,
    bool? warned,
    bool? alertReported,
    OutsideReason? lastReason,
    KnownFix? lastFix,
    DateTime? runStartedAt,
    DateTime? lastActiveAt,
    DateTime? previousRunEndedAt,
    bool clearPreviousRunEndedAt = false,
  }) => TrackingState(
    userId: userId,
    entryId: entryId,
    geofence: geofence ?? this.geofence,
    warningMinutes: warningMinutes ?? this.warningMinutes,
    alertMinutes: alertMinutes ?? this.alertMinutes,
    pauses: pauses ?? this.pauses,
    outsideSince: outsideSince,
    outsideStreak: outsideStreak,
    outsideStreakStartedAt: outsideStreakStartedAt,
    insideStreak: insideStreak,
    insideStreakStartedAt: insideStreakStartedAt,
    warned: warned ?? this.warned,
    alertReported: alertReported ?? this.alertReported,
    lastReason: lastReason ?? this.lastReason,
    lastFix: lastFix ?? this.lastFix,
    runStartedAt: runStartedAt ?? this.runStartedAt,
    lastActiveAt: lastActiveAt ?? this.lastActiveAt,
    previousRunEndedAt: clearPreviousRunEndedAt
        ? null
        : previousRunEndedAt ?? this.previousRunEndedAt,
  );

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'entryId': entryId,
    'geofence': geofence.toJson(),
    'warningMinutes': warningMinutes,
    'alertMinutes': alertMinutes,
    'pauses': [for (final reason in pauses) reason.name],
    if (outsideSince != null)
      'outsideSince': outsideSince!.toUtc().toIso8601String(),
    'outsideStreak': outsideStreak,
    if (outsideStreakStartedAt != null)
      'outsideStreakStartedAt': outsideStreakStartedAt!
          .toUtc()
          .toIso8601String(),
    'insideStreak': insideStreak,
    if (insideStreakStartedAt != null)
      'insideStreakStartedAt': insideStreakStartedAt!.toUtc().toIso8601String(),
    'warned': warned,
    'alertReported': alertReported,
    'lastReason': lastReason.wireValue,
    if (lastFix != null) 'lastFix': lastFix!.toJson(),
    if (runStartedAt != null)
      'runStartedAt': runStartedAt!.toUtc().toIso8601String(),
    if (lastActiveAt != null)
      'lastActiveAt': lastActiveAt!.toUtc().toIso8601String(),
    if (previousRunEndedAt != null)
      'previousRunEndedAt': previousRunEndedAt!.toUtc().toIso8601String(),
  };
}

import 'package:workaxis/features/location_tracking/domain/models/pending_report.dart';

/// Reports not yet accepted by the server, in the order they must be sent,
/// plus the alert ids the server returned (a return report needs its alert's
/// id). Persisted so nothing is lost while offline or across restarts.
class ReportQueue {
  const ReportQueue({
    this.items = const [],
    this.alertIds = const {},
    this.failures = 0,
    this.nextAttemptAt,
  });

  factory ReportQueue.fromJson(Map<String, dynamic> json) => ReportQueue(
    items: [
      for (final item in (json['items'] as List? ?? const []))
        PendingReport.fromJson(Map<String, dynamic>.from(item as Map)),
    ],
    alertIds: Map<String, String>.from(json['alertIds'] as Map? ?? const {}),
    failures: json['failures'] as int? ?? 0,
    nextAttemptAt: json['nextAttemptAt'] == null
        ? null
        : DateTime.parse(json['nextAttemptAt'] as String).toUtc(),
  );

  final List<PendingReport> items;

  /// Server alert id by the period's `outsideSince` (ISO UTC).
  final Map<String, String> alertIds;

  /// Consecutive failed delivery attempts; drives the retry backoff.
  final int failures;

  /// No delivery is attempted before this instant (unless forced).
  final DateTime? nextAttemptAt;

  bool get isEmpty => items.isEmpty;

  static String keyOf(DateTime outsideSince) =>
      outsideSince.toUtc().toIso8601String();

  static bool _same(PendingReport a, PendingReport b) =>
      a.runtimeType == b.runtimeType && a.outsideSince == b.outsideSince;

  /// Appends [report] unless the same report is already waiting.
  ReportQueue add(PendingReport report) {
    if (items.any((item) => _same(item, report))) return this;
    return copyWith(items: [...items, report]);
  }

  /// Without [report] (matched by kind and period, not identity).
  ReportQueue remove(PendingReport report) =>
      copyWith(items: items.where((item) => !_same(item, report)).toList());

  ReportQueue copyWith({
    List<PendingReport>? items,
    Map<String, String>? alertIds,
    int? failures,
    DateTime? nextAttemptAt,
    bool clearNextAttempt = false,
  }) => ReportQueue(
    items: items ?? this.items,
    alertIds: alertIds ?? this.alertIds,
    failures: failures ?? this.failures,
    nextAttemptAt: clearNextAttempt
        ? null
        : nextAttemptAt ?? this.nextAttemptAt,
  );

  Map<String, dynamic> toJson() => {
    'items': [for (final item in items) item.toJson()],
    'alertIds': alertIds,
    'failures': failures,
    if (nextAttemptAt != null)
      'nextAttemptAt': nextAttemptAt!.toUtc().toIso8601String(),
  };
}

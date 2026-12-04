import 'package:workaxis/features/location_tracking/domain/models/location_observation.dart';
import 'package:workaxis/features/location_tracking/domain/models/outside_reason.dart';

/// A report for the server, waiting to be sent. The only two things the phone
/// ever tells the server.
sealed class PendingReport {
  const PendingReport({required this.outsideSince});

  factory PendingReport.fromJson(Map<String, dynamic> json) {
    final outsideSince = DateTime.parse(json['outsideSince'] as String).toUtc();
    if (json['type'] == 'return') {
      return ReturnReport(
        outsideSince: outsideSince,
        returnedAt: DateTime.parse(json['returnedAt'] as String).toUtc(),
        estimated: json['estimated'] as bool? ?? false,
      );
    }
    final fixJson = json['fix'];
    return AlertReport(
      outsideSince: outsideSince,
      reason: OutsideReason.fromWire(json['reason'] as String?),
      fix: fixJson is Map
          ? KnownFix.fromJson(Map<String, dynamic>.from(fixJson))
          : null,
    );
  }

  /// Start of the outside period; identifies it on the server.
  final DateTime outsideSince;

  Map<String, dynamic> toJson();
}

/// The employee has been outside for the organization's alert time.
class AlertReport extends PendingReport {
  const AlertReport({
    required super.outsideSince,
    required this.reason,
    this.fix,
  });

  final OutsideReason reason;
  final KnownFix? fix;

  @override
  Map<String, dynamic> toJson() => {
    'type': 'alert',
    'outsideSince': outsideSince.toUtc().toIso8601String(),
    'reason': reason.wireValue,
    if (fix != null) 'fix': fix!.toJson(),
  };
}

/// The employee is back inside after an alert was reported.
class ReturnReport extends PendingReport {
  const ReturnReport({
    required super.outsideSince,
    required this.returnedAt,
    this.estimated = false,
  });

  final DateTime returnedAt;

  /// The phone could not see the real end (it was off or the app was closed),
  /// so [returnedAt] is the last time it was known to be outside.
  final bool estimated;

  @override
  Map<String, dynamic> toJson() => {
    'type': 'return',
    'outsideSince': outsideSince.toUtc().toIso8601String(),
    'returnedAt': returnedAt.toUtc().toIso8601String(),
    if (estimated) 'estimated': true,
  };
}

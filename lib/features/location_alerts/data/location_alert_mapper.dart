import 'package:workaxis/core/time/business_time.dart';
import 'package:workaxis/features/attendance/data/attendance_entry_mapper.dart';
import 'package:workaxis/features/location_alerts/domain/models/location_alert.dart';

/// Maps `location_alerts` documents to [LocationAlert].
abstract final class LocationAlertMapper {
  static LocationAlert fromData(String docId, Map<String, dynamic> data) {
    final outsideSince =
        AttendanceEntryMapper.instant(data['outsideSince']) ??
        AttendanceEntryMapper.instant(data['alertedAt']) ??
        DateTime.fromMillisecondsSinceEpoch(0);
    return LocationAlert(
      id: docId,
      organizationId: data['organizationId'] as String? ?? '',
      branchId: data['branchId'] as String? ?? '',
      employeeId: data['employeeId'] as String? ?? '',
      employeeName: data['employeeName'] as String? ?? 'Unknown employee',
      isBranchManager: data['employeeRole'] == 'branchManager',
      entryId: data['entryId'] as String? ?? '',
      workDate: _workDate(data['workDateString'], outsideSince),
      reason: _reason(data['reason']),
      kind: data['kind'] == 'gap'
          ? LocationAlertKind.gap
          : LocationAlertKind.outside,
      counted: data['counted'] as bool?,
      outsideSince: outsideSince,
      alertedAt:
          AttendanceEntryMapper.instant(data['alertedAt']) ?? outsideSince,
      status: _status(data['status']),
      authorization: _authorization(data['authorization']),
      lastLatitude: _number(data['lastLatitude']),
      lastLongitude: _number(data['lastLongitude']),
      lastAccuracyMeters: _number(data['lastAccuracyMeters']),
      endedAt: AttendanceEntryMapper.instant(data['endedAt']),
      endEstimated: data['endEstimated'] as bool? ?? false,
      durationSeconds: (data['durationSeconds'] as num?)?.toInt(),
      reviewedById: data['reviewedById'] as String?,
      reviewedBy: data['reviewedBy'] as String?,
      reviewedAt: AttendanceEntryMapper.instant(data['reviewedAt']),
      reviewNote: data['reviewNote'] as String?,
    );
  }

  /// The server's review answer; missing fields read as the safe default.
  static LocationAlertReviewResult resultFromData(Map<String, dynamic> data) {
    final alert = data['alert'];
    final map = alert is Map ? alert : const {};
    return LocationAlertReviewResult(
      id: map['id'] as String? ?? '',
      authorization: _authorization(map['authorization']),
      unauthorizedOutsideSeconds:
          (map['unauthorizedOutsideSeconds'] as num?)?.toInt() ?? 0,
      outsideAlertCount: (map['outsideAlertCount'] as num?)?.toInt() ?? 0,
    );
  }

  /// Unknown values stay pending so an alert is never silently treated as
  /// reviewed.
  static LocationAlertAuthorization _authorization(Object? raw) {
    for (final value in LocationAlertAuthorization.values) {
      if (value.name == raw) return value;
    }
    return LocationAlertAuthorization.pending;
  }

  static LocationAlertReason _reason(Object? raw) => switch (raw) {
    'locationOff' => LocationAlertReason.locationOff,
    'mockedLocation' => LocationAlertReason.mockedLocation,
    'trackingInterrupted' => LocationAlertReason.trackingInterrupted,
    _ => LocationAlertReason.outside,
  };

  static LocationAlertStatus _status(Object? raw) => switch (raw) {
    'closed' => LocationAlertStatus.closed,
    'voided' => LocationAlertStatus.voided,
    _ => LocationAlertStatus.open,
  };

  static double? _number(Object? value) =>
      value is num ? value.toDouble() : null;

  static DateTime _workDate(Object? key, DateTime fallbackInstant) {
    if (key is String) {
      final parsed = DateTime.tryParse(key);
      if (parsed != null) {
        return DateTime(parsed.year, parsed.month, parsed.day);
      }
    }
    return BusinessTime.dateOf(fallbackInstant);
  }
}

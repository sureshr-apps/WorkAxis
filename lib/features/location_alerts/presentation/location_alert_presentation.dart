import 'package:workaxis/core/widgets/status_chip.dart';
import 'package:workaxis/features/attendance/presentation/attendance_time_format.dart';
import 'package:workaxis/features/attendance/presentation/outside_time_label.dart';
import 'package:workaxis/features/location_alerts/domain/models/location_alert.dart';

/// Wording and chip styling for a [LocationAlert]. Every state carries a text
/// label, so colour is never the only signal.
extension LocationAlertPresentation on LocationAlert {
  String get reasonLabel => switch (reason) {
    LocationAlertReason.outside => 'Outside the branch',
    LocationAlertReason.locationOff => 'Location switched off',
    LocationAlertReason.mockedLocation => 'Fake location detected',
    LocationAlertReason.trackingInterrupted => 'Tracking interrupted',
  };

  /// What the alert is about, for the tile's heading line.
  String get headline => isGap ? 'Tracking interrupted' : reasonLabel;

  /// Label of the line giving the start of the period.
  String get sinceLabel => isGap ? 'Tracking' : 'Outside since';

  /// When the period began and, for a gap, what is known about it:
  /// No signal from the phone since 10:05 (it may be offline),
  /// Tracking was off from 10:05 to 11:00 (phone off, app closed or killed);
  /// for an outside period, the start date and time.
  String get sinceDetail {
    if (!isGap) return AttendanceTimeFormat.dateTime(outsideSince);
    final from = AttendanceTimeFormat.time(outsideSince);
    final end = endedAt;
    if (isOpen || end == null) {
      return 'No signal from the phone since $from (it may be offline)';
    }
    return 'Tracking was off from $from to ${AttendanceTimeFormat.time(end)} '
        '(phone off, app closed or killed)';
  }

  /// Whether a closed period is left out of the unauthorized total because the
  /// organization does not count interruptions; null when nothing to say.
  String? get countedNote {
    if (isOpen || counted != false) return null;
    if (authorization == LocationAlertAuthorization.authorized) return null;
    return 'Not counted (organization does not count interruptions)';
  }

  /// Status chip: still outside first, then the manager's verdict.
  String get stateLabel {
    if (isOpen) return isGap ? 'No signal' : 'Still outside';
    return switch (authorization) {
      LocationAlertAuthorization.pending => 'Needs review',
      LocationAlertAuthorization.authorized => 'Authorized',
      LocationAlertAuthorization.unauthorized => 'Confirmed unauthorized',
    };
  }

  StatusType get stateChipType {
    if (isOpen) return StatusType.urgent;
    return switch (authorization) {
      LocationAlertAuthorization.pending => StatusType.pending,
      LocationAlertAuthorization.authorized => StatusType.active,
      LocationAlertAuthorization.unauthorized => StatusType.urgent,
    };
  }

  /// `40 min`, `40 min (estimated end)` or, while open,
  /// `Outside for 1 h 5 min so far`.
  String durationLabel(DateTime now) {
    final length = OutsideTimeLabel.duration(duration(now).inSeconds);
    if (isOpen) {
      return isGap ? 'Silent for $length so far' : 'Outside for $length so far';
    }
    return endEstimated ? '$length (estimated end)' : length;
  }
}

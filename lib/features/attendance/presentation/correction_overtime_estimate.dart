import 'package:workaxis/features/attendance/domain/models/checkout_correction.dart';

/// A rough overtime figure shown before a correction is approved. The server
/// recomputes the real potential on approval (breaks and other sessions that
/// day are taken into account), so this is only ever labelled an estimate.
extension CorrectionOvertimeEstimate on CheckoutCorrection {
  /// (requested check-out − check-in) − scheduled hours, rounded to two
  /// decimals; null when an input is missing or the result is not positive.
  double? get estimatedOvertimeHours {
    final checkIn = checkInAt;
    final scheduled = scheduledHours;
    if (checkIn == null || scheduled == null) return null;
    if (!requestedCheckOutAt.isAfter(checkIn)) return null;
    final workedHours = requestedCheckOutAt.difference(checkIn).inMinutes / 60;
    final estimate = ((workedHours - scheduled) * 100).round() / 100;
    return estimate > 0 ? estimate : null;
  }
}

import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/attendance/domain/models/attendance_entry.dart';
import 'package:workaxis/features/attendance/domain/models/checkout_correction.dart';

/// Attendance exceptions that need a person to act: check-out corrections
/// (the employee requests, a manager decides). Overtime is not decided here;
/// it comes from accepted overtime requests (see the overtime feature).
abstract interface class AttendanceExceptionsRepository {
  /// The caller's own sessions whose check-out is missing or late and that
  /// have no correction waiting for review, newest first.
  Future<List<AttendanceEntry>> getCorrectableEntries({
    required UserAccessContext access,
  });

  /// Asks a manager to set the check-out of [entryId] to [checkOutAt].
  Future<void> requestCheckoutCorrection({
    required UserAccessContext access,
    required String entryId,
    required DateTime checkOutAt,
    required String reason,
  });

  /// Closes the caller's open session after it passed the maximum length:
  /// no check-out is recorded; [checkOutAt] (when they left) is sent as a
  /// correction for a manager, and the caller can check in again.
  Future<void> closeSessionWithCorrection({
    required UserAccessContext access,
    required DateTime checkOutAt,
    required String reason,
  });

  /// Correction requests waiting for review: the organization for Org
  /// Admins, the active branch for Branch Managers. Oldest first.
  Future<List<CheckoutCorrection>> getPendingCorrections({
    required UserAccessContext access,
    String? activeBranchId,
  });

  /// Approves or rejects a correction. The server recomputes the session's
  /// overtime from the corrected times and the accepted overtime requests.
  Future<void> reviewCorrection({
    required UserAccessContext access,
    required String correctionId,
    required CorrectionDecision decision,
    String? note,
    String? activeBranchId,
  });
}

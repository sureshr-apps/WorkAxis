import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';

/// What the signed-in person may do with a request. The server enforces the
/// same rules; this only decides which buttons to offer.
abstract final class OvertimeActions {
  static bool _isManager(UserRole role) =>
      role == UserRole.orgAdmin || role == UserRole.branchManager;

  static bool _beforeStart(OvertimeRequest request, DateTime now) =>
      now.isBefore(request.startAt);

  /// The other side of a pending request, before its window starts: the
  /// employee answers a manager's request, a manager answers an employee's.
  static bool canRespond({
    required OvertimeRequest request,
    required UserRole role,
    required String uid,
    required DateTime now,
  }) {
    if (request.status != OvertimeRequestStatus.pending ||
        !_beforeStart(request, now)) {
      return false;
    }
    return switch (request.initiatedBy) {
      OvertimeInitiator.manager =>
        role == UserRole.employee && request.employeeUid == uid,
      OvertimeInitiator.employee =>
        _isManager(role) && request.requestedByUid != uid,
    };
  }

  /// Either side may withdraw a pending or accepted request until it starts.
  static bool canCancel({
    required OvertimeRequest request,
    required UserRole role,
    required String uid,
    required DateTime now,
  }) {
    final open =
        request.status == OvertimeRequestStatus.pending ||
        request.status == OvertimeRequestStatus.accepted;
    if (!open || !_beforeStart(request, now)) return false;
    return role == UserRole.employee
        ? request.employeeUid == uid
        : _isManager(role);
  }

  /// A short line telling the person what is expected of them, or null.
  static String? waitingOn({
    required OvertimeRequest request,
    required UserRole role,
    required String uid,
    required DateTime now,
  }) {
    if (request.status != OvertimeRequestStatus.pending ||
        !_beforeStart(request, now)) {
      return null;
    }
    if (canRespond(request: request, role: role, uid: uid, now: now)) {
      return 'Waiting for your answer';
    }
    return request.initiatedBy == OvertimeInitiator.manager
        ? 'Waiting for ${request.employeeName}'
        : 'Waiting for a manager';
  }
}

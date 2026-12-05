import 'package:workaxis/features/authentication/domain/models/user_role.dart';

/// Where an overtime request stands. [expired] is derived by the server: a
/// request nobody answered before its window started.
enum OvertimeRequestStatus {
  pending('Pending'),
  accepted('Accepted'),
  declined('Declined'),
  cancelled('Cancelled'),
  expired('Expired');

  const OvertimeRequestStatus(this.label);

  final String label;

  static OvertimeRequestStatus? tryParse(String? value) {
    for (final status in values) {
      if (status.name == value) return status;
    }
    return null;
  }
}

/// Who started a request: it is answered by the other side.
enum OvertimeInitiator {
  /// An employee asked for overtime; a manager of the branch (or an
  /// Organization Admin) answers.
  employee,

  /// A manager or admin asked an employee to work overtime; the employee
  /// answers.
  manager;

  static OvertimeInitiator? tryParse(String? value) {
    for (final initiator in values) {
      if (initiator.name == value) return initiator;
    }
    return null;
  }
}

/// A window of overtime agreed in advance. Only worked time inside an
/// accepted window counts as paid overtime.
class OvertimeRequest {
  const OvertimeRequest({
    required this.id,
    required this.organizationId,
    required this.branchId,
    required this.branchName,
    required this.employeeMemberId,
    required this.employeeUid,
    required this.employeeName,
    required this.startAt,
    required this.endAt,
    required this.reason,
    required this.status,
    required this.initiatedBy,
    required this.requestedByUid,
    required this.requestedByName,
    required this.requestedByRole,
    this.respondedByUid,
    this.respondedByName,
    this.respondedAt,
    this.responseNote,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String organizationId;
  final String branchId;
  final String branchName;
  final String employeeMemberId;
  final String employeeUid;
  final String employeeName;

  /// The instants the agreed overtime starts and ends.
  final DateTime startAt;
  final DateTime endAt;
  final String reason;
  final OvertimeRequestStatus status;
  final OvertimeInitiator initiatedBy;
  final String requestedByUid;
  final String requestedByName;
  final UserRole requestedByRole;
  final String? respondedByUid;
  final String? respondedByName;
  final DateTime? respondedAt;
  final String? responseNote;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  Duration get length => endAt.difference(startAt);

  OvertimeRequest copyWith({OvertimeRequestStatus? status}) => OvertimeRequest(
    id: id,
    organizationId: organizationId,
    branchId: branchId,
    branchName: branchName,
    employeeMemberId: employeeMemberId,
    employeeUid: employeeUid,
    employeeName: employeeName,
    startAt: startAt,
    endAt: endAt,
    reason: reason,
    status: status ?? this.status,
    initiatedBy: initiatedBy,
    requestedByUid: requestedByUid,
    requestedByName: requestedByName,
    requestedByRole: requestedByRole,
    respondedByUid: respondedByUid,
    respondedByName: respondedByName,
    respondedAt: respondedAt,
    responseNote: responseNote,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}

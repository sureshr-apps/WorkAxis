import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';

import '../../helpers/fixed_clock.dart';

/// A window starting tomorrow at 18:00 IST (12:30Z), two hours long, relative
/// to the frozen [testNow].
DateTime get windowStart => DateTime.utc(2026, 11, 8, 12, 30);
DateTime get windowEnd => windowStart.add(const Duration(hours: 2));

OvertimeRequest overtimeRequest({
  String id = 'ot-1',
  OvertimeRequestStatus status = OvertimeRequestStatus.pending,
  OvertimeInitiator initiatedBy = OvertimeInitiator.manager,
  String employeeUid = 'user-emp-01',
  String requestedByUid = 'user-bm-01',
  UserRole requestedByRole = UserRole.branchManager,
  String branchId = 'br-01',
  DateTime? startAt,
  DateTime? endAt,
}) {
  final start = startAt ?? windowStart;
  return OvertimeRequest(
    id: id,
    organizationId: 'org-acme',
    branchId: branchId,
    branchName: 'Downtown Flagship',
    employeeMemberId: employeeUid,
    employeeUid: employeeUid,
    employeeName: 'Sarah Connor',
    startAt: start,
    endAt: endAt ?? start.add(const Duration(hours: 2)),
    reason: 'Stock count',
    status: status,
    initiatedBy: initiatedBy,
    requestedByUid: requestedByUid,
    requestedByName: 'Requester',
    requestedByRole: requestedByRole,
    createdAt: testNow,
  );
}

/// Server-shaped JSON row for [request].
Map<String, dynamic> overtimeRow(OvertimeRequest request) => {
  'id': request.id,
  'organizationId': request.organizationId,
  'branchId': request.branchId,
  'branchName': request.branchName,
  'employeeMemberId': request.employeeMemberId,
  'employeeUid': request.employeeUid,
  'employeeName': request.employeeName,
  'startAt': request.startAt.toUtc().toIso8601String(),
  'endAt': request.endAt.toUtc().toIso8601String(),
  'reason': request.reason,
  'status': request.status.name,
  'initiatedBy': request.initiatedBy.name,
  'requestedByUid': request.requestedByUid,
  'requestedByName': request.requestedByName,
  'requestedByRole': request.requestedByRole.name,
  'respondedByUid': request.respondedByUid,
  'respondedByName': request.respondedByName,
  'respondedAt': request.respondedAt?.toUtc().toIso8601String(),
  'responseNote': request.responseNote,
  'createdAt': request.createdAt?.toUtc().toIso8601String(),
  'updatedAt': request.updatedAt?.toUtc().toIso8601String(),
};

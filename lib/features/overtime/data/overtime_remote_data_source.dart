import 'package:workaxis/core/backend/data_gateway.dart';
import 'package:workaxis/core/backend/idempotent_creates.dart';
import 'package:workaxis/core/backend/json_reader.dart';
import 'package:workaxis/core/errors/app_exceptions.dart';
import 'package:workaxis/core/pagination/page_result.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request_draft.dart';

/// The `dataOp` operations behind overtime requests.
class OvertimeRemoteDataSource {
  OvertimeRemoteDataSource(this._gateway, {IdempotentCreates? creates})
    : _creates = creates ?? IdempotentCreates();

  final DataGateway _gateway;
  final IdempotentCreates _creates;

  Future<PageResult<OvertimeRequest>> list({
    String? activeBranchId,
    OvertimeRequestStatus? status,
    required int limit,
    required int offset,
  }) async {
    final data = await _gateway.call('ListOvertimeRequests', {
      'limit': limit,
      'offset': offset,
      // Unset optional variables are omitted, never sent as null.
      'activeBranchId': ?activeBranchId,
      'status': ?status?.name,
    });
    return PageResult(
      items: [for (final row in data.objects('overtimeRequests')) map(row)],
      total: data.countOf('total'),
      offset: offset,
    );
  }

  Future<OvertimeRequest> create({
    required OvertimeRequestDraft draft,
    String? activeBranchId,
  }) async {
    // A retried request reuses its requestId, so it is never saved twice.
    final data = await _creates.run('CreateOvertimeRequest', {
      'branchId': draft.branchId,
      'employeeMemberId': ?draft.employeeMemberId,
      'startAt': draft.startAt.toUtc().toIso8601String(),
      'endAt': draft.endAt.toUtc().toIso8601String(),
      'reason': draft.reason.trim(),
      'activeBranchId': ?activeBranchId,
    }, (vars) => _gateway.call('CreateOvertimeRequest', vars));
    return map(data.object('overtimeRequest'));
  }

  Future<OvertimeRequest> respond({
    required String requestId,
    required OvertimeResponse response,
    String? note,
    String? activeBranchId,
  }) async {
    final trimmed = note?.trim();
    final data = await _gateway.call('RespondToOvertimeRequest', {
      'id': requestId,
      'decision': response.wireValue,
      if (trimmed != null && trimmed.isNotEmpty) 'note': trimmed,
      'activeBranchId': ?activeBranchId,
    });
    return map(data.object('overtimeRequest'));
  }

  Future<OvertimeRequest> cancel({
    required String requestId,
    String? activeBranchId,
  }) async {
    final data = await _gateway.call('CancelOvertimeRequest', {
      'id': requestId,
      'activeBranchId': ?activeBranchId,
    });
    return map(data.object('overtimeRequest'));
  }

  /// Maps one server row; an unknown enum value is a malformed response.
  static OvertimeRequest map(Map<String, dynamic> row) {
    final status = OvertimeRequestStatus.tryParse(row.string('status'));
    final initiator = OvertimeInitiator.tryParse(row.string('initiatedBy'));
    final requesterRole = _role(row.string('requestedByRole'));
    if (status == null || initiator == null || requesterRole == null) {
      throw const DatabaseException(
        'Invalid overtime request enum returned by the server.',
      );
    }
    return OvertimeRequest(
      id: row.string('id'),
      organizationId: row.string('organizationId'),
      branchId: row.string('branchId'),
      branchName: row.string('branchName'),
      employeeMemberId: row.string('employeeMemberId'),
      employeeUid: row.string('employeeUid'),
      employeeName: row.string('employeeName'),
      startAt: row.dateTime('startAt'),
      endAt: row.dateTime('endAt'),
      reason: row.string('reason'),
      status: status,
      initiatedBy: initiator,
      requestedByUid: row.string('requestedByUid'),
      requestedByName: row.string('requestedByName'),
      requestedByRole: requesterRole,
      respondedByUid: row.optString('respondedByUid'),
      respondedByName: row.optString('respondedByName'),
      respondedAt: row.optDateTime('respondedAt'),
      responseNote: row.optString('responseNote'),
      createdAt: row.optDateTime('createdAt'),
      updatedAt: row.optDateTime('updatedAt'),
    );
  }

  static UserRole? _role(String value) {
    for (final role in UserRole.values) {
      if (role.name == value) return role;
    }
    return null;
  }
}

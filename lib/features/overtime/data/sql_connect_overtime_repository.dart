import 'package:workaxis/core/backend/data_gateway.dart';
import 'package:workaxis/core/errors/backend_error_mapper.dart';
import 'package:workaxis/core/errors/validation_exception.dart';
import 'package:workaxis/core/pagination/page_result.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/overtime/data/overtime_remote_data_source.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request_draft.dart';
import 'package:workaxis/features/overtime/domain/repositories/overtime_repository.dart';

/// [OvertimeRepository] backed by the `dataOp` overtime operations. The
/// server enforces scope, timing and overlap rules; this only supplies the
/// Branch Manager's active branch and checks the caller's role.
class SqlConnectOvertimeRepository implements OvertimeRepository {
  SqlConnectOvertimeRepository({required DataGateway gateway})
    : _remote = OvertimeRemoteDataSource(gateway);

  final OvertimeRemoteDataSource _remote;

  @override
  Future<PageResult<OvertimeRequest>> getRequestsPage({
    required UserAccessContext access,
    String? activeBranchId,
    OvertimeRequestStatus? status,
    int offset = 0,
    int limit = defaultPageSize,
  }) async {
    try {
      return await _remote.list(
        activeBranchId: _branchFor(access, activeBranchId),
        status: status,
        limit: limit,
        offset: offset,
      );
    } catch (e, st) {
      throw mapBackendError(e, st);
    }
  }

  @override
  Future<OvertimeRequest> createRequest({
    required UserAccessContext access,
    String? activeBranchId,
    required OvertimeRequestDraft draft,
  }) async {
    try {
      final role = access.user.role;
      if (role == UserRole.employee) {
        if (draft.employeeMemberId != null) {
          throw ValidationException(
            'Employees can only ask for their own overtime.',
          );
        }
      } else if (draft.employeeMemberId == null) {
        throw ValidationException('Choose the employee for this overtime.');
      }
      return await _remote.create(
        draft: draft,
        activeBranchId: _branchFor(access, activeBranchId),
      );
    } catch (e, st) {
      throw mapBackendError(e, st);
    }
  }

  @override
  Future<OvertimeRequest> respond({
    required UserAccessContext access,
    String? activeBranchId,
    required String requestId,
    required OvertimeResponse response,
    String? note,
  }) async {
    try {
      return await _remote.respond(
        requestId: requestId,
        response: response,
        note: note,
        activeBranchId: _branchFor(access, activeBranchId),
      );
    } catch (e, st) {
      throw mapBackendError(e, st);
    }
  }

  @override
  Future<OvertimeRequest> cancel({
    required UserAccessContext access,
    String? activeBranchId,
    required String requestId,
  }) async {
    try {
      return await _remote.cancel(
        requestId: requestId,
        activeBranchId: _branchFor(access, activeBranchId),
      );
    } catch (e, st) {
      throw mapBackendError(e, st);
    }
  }

  /// Only a Branch Manager sends the active branch, and must have one.
  static String? _branchFor(UserAccessContext access, String? activeBranchId) {
    if (access.user.role != UserRole.branchManager) return null;
    final branchId = activeBranchId ?? access.activeBranch?.branchId;
    if (branchId == null || branchId.isEmpty) {
      throw ValidationException('Choose an active branch first.');
    }
    return branchId;
  }
}

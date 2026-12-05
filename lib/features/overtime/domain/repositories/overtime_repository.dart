import 'package:workaxis/core/pagination/page_result.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request_draft.dart';

/// Overtime agreed in advance: a manager asks an employee, or an employee
/// asks their managers, and the other side answers before the window starts.
abstract interface class OvertimeRepository {
  /// One page of requests in server order: an employee's own, a Branch
  /// Manager's active branch ([activeBranchId] is required), or an
  /// Organization Admin's whole organization.
  Future<PageResult<OvertimeRequest>> getRequestsPage({
    required UserAccessContext access,
    String? activeBranchId,
    OvertimeRequestStatus? status,
    int offset = 0,
    int limit = defaultPageSize,
  });

  /// Creates a request. Managers and admins name the employee; an employee
  /// asks for their own overtime.
  Future<OvertimeRequest> createRequest({
    required UserAccessContext access,
    String? activeBranchId,
    required OvertimeRequestDraft draft,
  });

  /// Accepts or declines a pending request before its window starts.
  Future<OvertimeRequest> respond({
    required UserAccessContext access,
    String? activeBranchId,
    required String requestId,
    required OvertimeResponse response,
    String? note,
  });

  /// Withdraws a pending or accepted request before its window starts.
  Future<OvertimeRequest> cancel({
    required UserAccessContext access,
    String? activeBranchId,
    required String requestId,
  });
}

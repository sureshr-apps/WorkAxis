import 'package:workaxis/core/pagination/page_result.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/shift_swaps/domain/models/shift_swap_request.dart';

/// Paged list of shift swaps together with the organization's swap policy.
class ShiftSwapListResult {
  const ShiftSwapListResult({
    required this.page,
    required this.allowShiftSwaps,
    required this.requireManagerApproval,
  });

  final PageResult<ShiftSwapRequest> page;
  final bool allowShiftSwaps;
  final bool requireManagerApproval;
}

/// Contract for shift swap requests and peer discovery.
abstract class ShiftSwapRepository {
  Future<ShiftSwapListResult> list({
    required UserAccessContext access,
    ShiftSwapStatus? status,
    String? workDate,
    int limit = 25,
    int offset = 0,
  });

  Future<List<ShiftSwapPeer>> listPeers({
    required UserAccessContext access,
    required String workDate,
  });

  Future<ShiftSwapRequest> create({
    required UserAccessContext access,
    required String workDate,
    required String peerMemberId,
    required String reason,
  });

  Future<ShiftSwapRequest> respondByPeer({
    required UserAccessContext access,
    required String requestId,
    required bool accept,
    String? note,
  });

  Future<ShiftSwapRequest> reviewByManager({
    required UserAccessContext access,
    required String requestId,
    required bool approve,
    String? note,
  });

  Future<ShiftSwapRequest> cancel({
    required UserAccessContext access,
    required String requestId,
  });
}

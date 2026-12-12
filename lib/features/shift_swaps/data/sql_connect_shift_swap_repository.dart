import 'package:workaxis/core/errors/backend_error_mapper.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/shift_swaps/data/shift_swap_remote_data_source.dart';
import 'package:workaxis/features/shift_swaps/domain/models/shift_swap_request.dart';
import 'package:workaxis/features/shift_swaps/domain/repositories/shift_swap_repository.dart';

class SqlConnectShiftSwapRepository implements ShiftSwapRepository {
  SqlConnectShiftSwapRepository(this._remote);

  final ShiftSwapRemoteDataSource _remote;

  String? _activeBranch(UserAccessContext access) =>
      access.user.role == UserRole.branchManager
      ? access.activeBranch?.branchId
      : null;

  @override
  Future<ShiftSwapListResult> list({
    required UserAccessContext access,
    ShiftSwapStatus? status,
    String? workDate,
    int limit = 25,
    int offset = 0,
  }) async {
    try {
      return await _remote.list(
        activeBranchId: _activeBranch(access),
        status: status,
        workDate: workDate,
        limit: limit,
        offset: offset,
      );
    } catch (e, st) {
      throw mapBackendError(e, st);
    }
  }

  @override
  Future<List<ShiftSwapPeer>> listPeers({
    required UserAccessContext access,
    required String workDate,
  }) async {
    try {
      return await _remote.listPeers(workDate: workDate);
    } catch (e, st) {
      throw mapBackendError(e, st);
    }
  }

  @override
  Future<ShiftSwapRequest> create({
    required UserAccessContext access,
    required String workDate,
    required String peerMemberId,
    required String reason,
  }) async {
    try {
      return await _remote.create(
        workDate: workDate,
        peerMemberId: peerMemberId,
        reason: reason,
      );
    } catch (e, st) {
      throw mapBackendError(e, st);
    }
  }

  @override
  Future<ShiftSwapRequest> respondByPeer({
    required UserAccessContext access,
    required String requestId,
    required bool accept,
    String? note,
  }) async {
    try {
      return await _remote.respondByPeer(
        requestId: requestId,
        accept: accept,
        note: note,
      );
    } catch (e, st) {
      throw mapBackendError(e, st);
    }
  }

  @override
  Future<ShiftSwapRequest> reviewByManager({
    required UserAccessContext access,
    required String requestId,
    required bool approve,
    String? note,
  }) async {
    try {
      return await _remote.reviewByManager(
        requestId: requestId,
        approve: approve,
        note: note,
        activeBranchId: _activeBranch(access),
      );
    } catch (e, st) {
      throw mapBackendError(e, st);
    }
  }

  @override
  Future<ShiftSwapRequest> cancel({
    required UserAccessContext access,
    required String requestId,
  }) async {
    try {
      return await _remote.cancel(requestId: requestId);
    } catch (e, st) {
      throw mapBackendError(e, st);
    }
  }
}

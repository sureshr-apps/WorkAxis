import 'package:workaxis/core/pagination/page_result.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/shift_swaps/domain/models/shift_swap_request.dart';
import 'package:workaxis/features/shift_swaps/domain/repositories/shift_swap_repository.dart';

class MockShiftSwapRepository implements ShiftSwapRepository {
  MockShiftSwapRepository({
    this.allowShiftSwaps = true,
    this.requireManagerApproval = true,
  });

  final List<ShiftSwapRequest> _items = [];
  int _nextId = 1;

  List<ShiftSwapPeer> mockPeers = const [
    ShiftSwapPeer(
      memberId: 'mem-peer-1',
      uid: 'uid-peer-1',
      fullName: 'Asha Rao',
      role: 'employee',
      branchId: 'br-2',
      branchName: 'North Branch',
      shiftHours: '02:00 PM - 10:00 PM',
      dailyHours: 8,
    ),
  ];

  bool allowShiftSwaps;
  bool requireManagerApproval;

  @override
  Future<ShiftSwapListResult> list({
    required UserAccessContext access,
    ShiftSwapStatus? status,
    String? workDate,
    int limit = 25,
    int offset = 0,
  }) async {
    final filtered = _items.where((item) {
      if (status != null && item.status != status) return false;
      if (workDate != null && item.workDate != workDate) return false;
      return true;
    }).toList();
    final slice = filtered.skip(offset).take(limit).toList();
    return ShiftSwapListResult(
      page: PageResult(items: slice, total: filtered.length, offset: offset),
      allowShiftSwaps: allowShiftSwaps,
      requireManagerApproval: requireManagerApproval,
    );
  }

  @override
  Future<List<ShiftSwapPeer>> listPeers({
    required UserAccessContext access,
    required String workDate,
  }) async => mockPeers;

  @override
  Future<ShiftSwapRequest> create({
    required UserAccessContext access,
    required String workDate,
    required String peerMemberId,
    required String reason,
  }) async {
    final peer = mockPeers.firstWhere((p) => p.memberId == peerMemberId);
    final created = ShiftSwapRequest(
      id: 'swap-${_nextId++}',
      organizationId: access.organization?.id ?? 'org-1',
      workDate: workDate,
      requesterMemberId: 'mem-me',
      requesterUid: access.user.id,
      requesterName: access.user.name,
      requesterRole: access.user.role.name,
      requesterBranchId: access.activeBranch?.branchId ?? 'br-1',
      requesterBranchName: 'Main Branch',
      requesterShiftHours: '06:00 AM - 02:00 PM',
      requesterDailyHours: 8,
      peerMemberId: peer.memberId,
      peerUid: peer.uid,
      peerName: peer.fullName,
      peerRole: peer.role,
      peerBranchId: peer.branchId,
      peerBranchName: peer.branchName,
      peerShiftHours: peer.shiftHours,
      peerDailyHours: peer.dailyHours,
      reason: reason,
      status: ShiftSwapStatus.pendingPeer,
      createdAt: DateTime.now(),
    );
    _items.insert(0, created);
    return created;
  }

  @override
  Future<ShiftSwapRequest> respondByPeer({
    required UserAccessContext access,
    required String requestId,
    required bool accept,
    String? note,
  }) async {
    final index = _items.indexWhere((e) => e.id == requestId);
    final old = _items[index];
    final nextStatus = !accept
        ? ShiftSwapStatus.declinedPeer
        : (requireManagerApproval
              ? ShiftSwapStatus.pendingManager
              : ShiftSwapStatus.approved);
    final updated = ShiftSwapRequest(
      id: old.id,
      organizationId: old.organizationId,
      workDate: old.workDate,
      requesterMemberId: old.requesterMemberId,
      requesterUid: old.requesterUid,
      requesterName: old.requesterName,
      requesterRole: old.requesterRole,
      requesterBranchId: old.requesterBranchId,
      requesterBranchName: old.requesterBranchName,
      requesterShiftHours: old.requesterShiftHours,
      requesterDailyHours: old.requesterDailyHours,
      peerMemberId: old.peerMemberId,
      peerUid: old.peerUid,
      peerName: old.peerName,
      peerRole: old.peerRole,
      peerBranchId: old.peerBranchId,
      peerBranchName: old.peerBranchName,
      peerShiftHours: old.peerShiftHours,
      peerDailyHours: old.peerDailyHours,
      reason: old.reason,
      status: nextStatus,
      peerRespondedAt: DateTime.now(),
      peerResponseNote: note,
    );
    _items[index] = updated;
    return updated;
  }

  @override
  Future<ShiftSwapRequest> reviewByManager({
    required UserAccessContext access,
    required String requestId,
    required bool approve,
    String? note,
  }) async {
    final index = _items.indexWhere((e) => e.id == requestId);
    final old = _items[index];
    final updated = ShiftSwapRequest(
      id: old.id,
      organizationId: old.organizationId,
      workDate: old.workDate,
      requesterMemberId: old.requesterMemberId,
      requesterUid: old.requesterUid,
      requesterName: old.requesterName,
      requesterRole: old.requesterRole,
      requesterBranchId: old.requesterBranchId,
      requesterBranchName: old.requesterBranchName,
      requesterShiftHours: old.requesterShiftHours,
      requesterDailyHours: old.requesterDailyHours,
      peerMemberId: old.peerMemberId,
      peerUid: old.peerUid,
      peerName: old.peerName,
      peerRole: old.peerRole,
      peerBranchId: old.peerBranchId,
      peerBranchName: old.peerBranchName,
      peerShiftHours: old.peerShiftHours,
      peerDailyHours: old.peerDailyHours,
      reason: old.reason,
      status: approve
          ? ShiftSwapStatus.approved
          : ShiftSwapStatus.rejectedManager,
      managerUid: access.user.id,
      managerName: access.user.name,
      managerRespondedAt: DateTime.now(),
      managerResponseNote: note,
    );
    _items[index] = updated;
    return updated;
  }

  @override
  Future<ShiftSwapRequest> cancel({
    required UserAccessContext access,
    required String requestId,
  }) async {
    final index = _items.indexWhere((e) => e.id == requestId);
    final old = _items[index];
    final updated = ShiftSwapRequest(
      id: old.id,
      organizationId: old.organizationId,
      workDate: old.workDate,
      requesterMemberId: old.requesterMemberId,
      requesterUid: old.requesterUid,
      requesterName: old.requesterName,
      requesterRole: old.requesterRole,
      requesterBranchId: old.requesterBranchId,
      requesterBranchName: old.requesterBranchName,
      requesterShiftHours: old.requesterShiftHours,
      requesterDailyHours: old.requesterDailyHours,
      peerMemberId: old.peerMemberId,
      peerUid: old.peerUid,
      peerName: old.peerName,
      peerRole: old.peerRole,
      peerBranchId: old.peerBranchId,
      peerBranchName: old.peerBranchName,
      peerShiftHours: old.peerShiftHours,
      peerDailyHours: old.peerDailyHours,
      reason: old.reason,
      status: ShiftSwapStatus.cancelled,
      cancelledByUid: access.user.id,
      cancelledAt: DateTime.now(),
    );
    _items[index] = updated;
    return updated;
  }
}

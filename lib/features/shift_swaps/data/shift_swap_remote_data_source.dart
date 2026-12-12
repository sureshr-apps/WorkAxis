import 'package:workaxis/core/backend/data_gateway.dart';
import 'package:workaxis/core/backend/idempotent_creates.dart';
import 'package:workaxis/core/backend/json_reader.dart';
import 'package:workaxis/core/errors/app_exceptions.dart';
import 'package:workaxis/core/pagination/page_result.dart';
import 'package:workaxis/features/shift_swaps/domain/models/shift_swap_request.dart';
import 'package:workaxis/features/shift_swaps/domain/repositories/shift_swap_repository.dart';

/// The `dataOp` operations behind shift swap requests.
class ShiftSwapRemoteDataSource {
  ShiftSwapRemoteDataSource(this._gateway, {IdempotentCreates? creates})
    : _creates = creates ?? IdempotentCreates();

  final DataGateway _gateway;
  final IdempotentCreates _creates;

  Future<ShiftSwapListResult> list({
    String? activeBranchId,
    ShiftSwapStatus? status,
    String? workDate,
    required int limit,
    required int offset,
  }) async {
    final data = await _gateway.call('ListShiftSwapRequests', {
      'limit': limit,
      'offset': offset,
      'activeBranchId': ?activeBranchId,
      'status': ?status?.wireValue,
      'workDate': ?workDate,
    });
    return ShiftSwapListResult(
      page: PageResult(
        items: [
          for (final row in data.objects('shiftSwapRequests')) mapSwap(row),
        ],
        total: data.countOf('total'),
        offset: offset,
      ),
      allowShiftSwaps: data['allowShiftSwaps'] == true,
      requireManagerApproval: data['requireManagerApproval'] != false,
    );
  }

  Future<List<ShiftSwapPeer>> listPeers({required String workDate}) async {
    final data = await _gateway.call('ListShiftSwapPeers', {
      'workDate': workDate,
    });
    return [for (final row in data.objects('peers')) mapPeer(row)];
  }

  Future<ShiftSwapRequest> create({
    required String workDate,
    required String peerMemberId,
    required String reason,
  }) async {
    final data = await _creates.run('CreateShiftSwapRequest', {
      'workDate': workDate,
      'peerMemberId': peerMemberId,
      'reason': reason.trim(),
    }, (vars) => _gateway.call('CreateShiftSwapRequest', vars));
    return mapSwap(data.object('shiftSwap'));
  }

  Future<ShiftSwapRequest> respondByPeer({
    required String requestId,
    required bool accept,
    String? note,
  }) async {
    final trimmed = note?.trim();
    final data = await _gateway.call('RespondShiftSwapByPeer', {
      'id': requestId,
      'decision': accept ? 'accept' : 'decline',
      if (trimmed != null && trimmed.isNotEmpty) 'note': trimmed,
    });
    return mapSwap(data.object('shiftSwap'));
  }

  Future<ShiftSwapRequest> reviewByManager({
    required String requestId,
    required bool approve,
    String? note,
    String? activeBranchId,
  }) async {
    final trimmed = note?.trim();
    final data = await _gateway.call('ReviewShiftSwapByManager', {
      'id': requestId,
      'decision': approve ? 'approve' : 'reject',
      if (trimmed != null && trimmed.isNotEmpty) 'note': trimmed,
      'activeBranchId': ?activeBranchId,
    });
    return mapSwap(data.object('shiftSwap'));
  }

  Future<ShiftSwapRequest> cancel({required String requestId}) async {
    final data = await _gateway.call('CancelShiftSwapRequest', {
      'id': requestId,
    });
    return mapSwap(data.object('shiftSwap'));
  }

  static ShiftSwapPeer mapPeer(Map<String, dynamic> row) => ShiftSwapPeer(
    memberId: row.string('memberId'),
    uid: row.string('uid'),
    fullName: row.string('fullName'),
    role: row.string('role'),
    branchId: row.string('branchId'),
    branchName: row.string('branchName'),
    shiftHours: row.string('shiftHours'),
    dailyHours: _num(row['dailyHours']),
  );

  static ShiftSwapRequest mapSwap(Map<String, dynamic> row) {
    final status = ShiftSwapStatus.tryParse(row.string('status'));
    if (status == null) {
      throw const DatabaseException(
        'Invalid shift swap status returned by the server.',
      );
    }
    return ShiftSwapRequest(
      id: row.string('id'),
      organizationId: row.string('organizationId'),
      workDate: row.string('workDate'),
      requesterMemberId: row.string('requesterMemberId'),
      requesterUid: row.string('requesterUid'),
      requesterName: row.string('requesterName'),
      requesterRole: row.string('requesterRole'),
      requesterBranchId: row.string('requesterBranchId'),
      requesterBranchName: row.string('requesterBranchName'),
      requesterShiftHours: row.string('requesterShiftHours'),
      requesterDailyHours: _num(row['requesterDailyHours']),
      peerMemberId: row.string('peerMemberId'),
      peerUid: row.string('peerUid'),
      peerName: row.string('peerName'),
      peerRole: row.string('peerRole'),
      peerBranchId: row.string('peerBranchId'),
      peerBranchName: row.string('peerBranchName'),
      peerShiftHours: row.string('peerShiftHours'),
      peerDailyHours: _num(row['peerDailyHours']),
      reason: row.string('reason'),
      status: status,
      peerRespondedAt: row.optDateTime('peerRespondedAt'),
      peerResponseNote: row.optString('peerResponseNote'),
      managerUid: row.optString('managerUid'),
      managerName: row.optString('managerName'),
      managerRespondedAt: row.optDateTime('managerRespondedAt'),
      managerResponseNote: row.optString('managerResponseNote'),
      cancelledByUid: row.optString('cancelledByUid'),
      cancelledAt: row.optDateTime('cancelledAt'),
      createdAt: row.optDateTime('createdAt'),
      updatedAt: row.optDateTime('updatedAt'),
    );
  }

  static double _num(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? 0;
    return 0;
  }
}

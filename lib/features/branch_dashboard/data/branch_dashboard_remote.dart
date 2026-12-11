import 'package:workaxis/core/backend/data_gateway.dart';
import 'package:workaxis/core/backend/json_reader.dart';

/// Aggregate counts for one branch (from `GetBranchStats`).
class BranchCounts {
  const BranchCounts({
    required this.memberCount,
    required this.scheduledMemberCount,
    required this.returnsByStatus,
    this.scheduledEmployeeUids,
  });

  /// Members assigned to the branch.
  final int memberCount;

  /// Active employees assigned here whose weekly schedule includes today.
  final int scheduledMemberCount;
  final Set<String>? scheduledEmployeeUids;

  /// Return count per lower-cased status.
  final Map<String, int> returnsByStatus;

  int returns(String status) => returnsByStatus[status] ?? 0;
}

/// Thin seam over the data gateway so the repository can be tested with a fake.
abstract interface class BranchDashboardRemote {
  Future<BranchCounts> loadCounts(String branchId);
}

/// [BranchDashboardRemote] backed by the data gateway (`GetBranchStats`).
class DataConnectBranchDashboardRemote implements BranchDashboardRemote {
  DataConnectBranchDashboardRemote({required this._gateway});

  final DataGateway _gateway;

  @override
  Future<BranchCounts> loadCounts(String branchId) async {
    final data = await _gateway.call('GetBranchStats', {
      'branchId': branchId,
      'view': 'dashboard',
    });
    final scheduled = data.objects('scheduledMemberCount');
    final uids = scheduled.firstOrNull?['employeeUids'];
    return BranchCounts(
      memberCount: sumCounts(data.objects('memberCount')),
      scheduledMemberCount: sumCounts(scheduled),
      scheduledEmployeeUids: uids is List
          ? uids.whereType<String>().toSet()
          : null,
      returnsByStatus: groupedCounts(
        data.objects('returnsByStatus'),
        'status',
        lowerCaseKeys: true,
      ),
    );
  }
}

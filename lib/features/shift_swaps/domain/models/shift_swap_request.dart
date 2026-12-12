/// Workflow state of a shift swap request.
enum ShiftSwapStatus {
  pendingPeer('pending_peer', 'Awaiting Colleague'),
  pendingManager('pending_manager', 'Awaiting Manager'),
  approved('approved', 'Approved'),
  declinedPeer('declined_peer', 'Declined'),
  rejectedManager('rejected_manager', 'Rejected'),
  cancelled('cancelled', 'Cancelled'),
  expired('expired', 'Expired');

  const ShiftSwapStatus(this.wireValue, this.label);

  final String wireValue;
  final String label;

  bool get isPending => this == pendingPeer || this == pendingManager;

  static ShiftSwapStatus? tryParse(String? value) {
    for (final status in values) {
      if (status.wireValue == value) return status;
    }
    return null;
  }
}

/// An eligible colleague with the same role scheduled on a different shift.
class ShiftSwapPeer {
  const ShiftSwapPeer({
    required this.memberId,
    required this.uid,
    required this.fullName,
    required this.role,
    required this.branchId,
    required this.branchName,
    required this.shiftHours,
    required this.dailyHours,
  });

  final String memberId;
  final String uid;
  final String fullName;
  final String role;
  final String branchId;
  final String branchName;
  final String shiftHours;
  final double dailyHours;
}

/// A request for two same-role staff members to exchange shifts on [workDate].
class ShiftSwapRequest {
  const ShiftSwapRequest({
    required this.id,
    required this.organizationId,
    required this.workDate,
    required this.requesterMemberId,
    required this.requesterUid,
    required this.requesterName,
    required this.requesterRole,
    required this.requesterBranchId,
    required this.requesterBranchName,
    required this.requesterShiftHours,
    required this.requesterDailyHours,
    required this.peerMemberId,
    required this.peerUid,
    required this.peerName,
    required this.peerRole,
    required this.peerBranchId,
    required this.peerBranchName,
    required this.peerShiftHours,
    required this.peerDailyHours,
    required this.reason,
    required this.status,
    this.peerRespondedAt,
    this.peerResponseNote,
    this.managerUid,
    this.managerName,
    this.managerRespondedAt,
    this.managerResponseNote,
    this.cancelledByUid,
    this.cancelledAt,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String organizationId;
  final String workDate;

  final String requesterMemberId;
  final String requesterUid;
  final String requesterName;
  final String requesterRole;
  final String requesterBranchId;
  final String requesterBranchName;
  final String requesterShiftHours;
  final double requesterDailyHours;

  final String peerMemberId;
  final String peerUid;
  final String peerName;
  final String peerRole;
  final String peerBranchId;
  final String peerBranchName;
  final String peerShiftHours;
  final double peerDailyHours;

  final String reason;
  final ShiftSwapStatus status;

  final DateTime? peerRespondedAt;
  final String? peerResponseNote;
  final String? managerUid;
  final String? managerName;
  final DateTime? managerRespondedAt;
  final String? managerResponseNote;
  final String? cancelledByUid;
  final DateTime? cancelledAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;
}

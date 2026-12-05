/// What a person fills in to ask for (or assign) overtime.
class OvertimeRequestDraft {
  const OvertimeRequestDraft({
    required this.branchId,
    required this.startAt,
    required this.endAt,
    required this.reason,
    this.employeeMemberId,
  });

  final String branchId;

  /// The employee the overtime is for. Null when an employee asks for their
  /// own overtime.
  final String? employeeMemberId;
  final DateTime startAt;
  final DateTime endAt;
  final String reason;
}

/// An employee's (or a manager's) answer to a pending request.
enum OvertimeResponse {
  accept,
  decline;

  /// The `decision` value the server expects.
  String get wireValue => name;
}

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:workaxis/core/time/business_time.dart';
import 'package:workaxis/core/time/clock.dart';

/// Number of check-ins recorded for one business day.
class DailyCheckInCounts {
  const DailyCheckInCounts({required this.checkedIn, required this.late})
    : _checkedInEmployees = null,
      _lateEmployees = null;

  DailyCheckInCounts._(Set<String> checkedIn, Set<String> late)
    : checkedIn = checkedIn.length,
      late = late.length,
      _checkedInEmployees = checkedIn,
      _lateEmployees = late;

  /// Every entry for the day (entries are created at check-in).
  final int checkedIn;

  /// Entries whose status is `late` (a subset of [checkedIn]).
  final int late;
  final Set<String>? _checkedInEmployees;
  final Set<String>? _lateEmployees;

  DailyCheckInCounts forScheduledEmployees(Set<String>? employeeUids) {
    final checkedIn = _checkedInEmployees;
    final late = _lateEmployees;
    if (employeeUids == null || checkedIn == null || late == null) return this;
    return DailyCheckInCounts(
      checkedIn: checkedIn.intersection(employeeUids).length,
      late: late.intersection(employeeUids).length,
    );
  }
}

/// Aggregates today's session documents into unique employee counts.
///
/// Queries are always constrained by organization (and branch when given) to
/// satisfy `firestore.rules`.
class AttendanceDayCounter {
  AttendanceDayCounter({FirebaseFirestore? firestore, Now? now})
    : _customFirestore = firestore,
      _now = now ?? systemNow;

  final FirebaseFirestore? _customFirestore;
  final Now _now;

  FirebaseFirestore get _firestore =>
      _customFirestore ?? FirebaseFirestore.instance;

  /// Counts for the whole organization (Org Admin scope).
  Future<DailyCheckInCounts> forOrganization(String organizationId) =>
      _count(organizationId: organizationId);

  /// Counts for a single branch of the organization.
  Future<DailyCheckInCounts> forBranch({
    required String organizationId,
    required String branchId,
  }) => _count(organizationId: organizationId, branchId: branchId);

  Future<DailyCheckInCounts> _count({
    required String organizationId,
    String? branchId,
  }) async {
    final dayKey = BusinessTime.keyOfInstant(_now());
    Query<Map<String, dynamic>> base = _firestore
        .collection('attendance_entries')
        .where('organizationId', isEqualTo: organizationId)
        .where('workDateString', isEqualTo: dayKey);
    if (branchId != null) {
      base = base.where('branchId', isEqualTo: branchId);
    }
    final snapshot = await base.get();
    final checkedInEmployees = <String>{};
    final lateEmployees = <String>{};
    for (final document in snapshot.docs) {
      final data = document.data();
      final employeeId = data['employeeId'];
      if (employeeId is! String || employeeId.isEmpty) continue;
      checkedInEmployees.add(employeeId);
      if (data['status'] == 'late') lateEmployees.add(employeeId);
    }
    return DailyCheckInCounts._(checkedInEmployees, lateEmployees);
  }
}

import 'package:workaxis/features/employee_home/domain/models/employee_home_summary.dart';

/// Told whenever the employee's own attendance summary changes (load, check-in,
/// break, check-out, sign-out), so side features such as shift location
/// tracking follow the open session without the controller knowing them.
abstract interface class AttendanceSessionObserver {
  /// [summary] is the latest loaded summary, or null after sign-out.
  void onSummaryChanged(EmployeeHomeSummary? summary);
}

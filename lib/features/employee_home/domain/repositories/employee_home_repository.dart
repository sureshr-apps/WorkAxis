import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_attendance_state.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_attendance_policy.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_home_summary.dart';

/// Stable repository contract for Employee Home operations. Everything is
/// scoped to the signed-in self-service user in [UserAccessContext].
abstract interface class EmployeeHomeRepository {
  /// Today's summary for the employee or enabled Branch Manager in [access].
  ///
  /// Loading never shows the OS location-permission prompt. Pass
  /// [requestLocationPermission] only from an explicit user action (such as
  /// tapping the location refresh button) to allow the prompt.
  Future<EmployeeHomeSummary> getEmployeeHomeSummary({
    required UserAccessContext access,
    bool requestLocationPermission = false,
  });

  /// Attendance policy retrieved through a trusted callable rather than
  /// reading the full organization settings document.
  Future<EmployeeAttendancePolicy> getAttendancePolicy({
    required UserAccessContext access,
  });

  /// Records an attendance action and returns the refreshed summary. The
  /// server stamps the time and validates the geofence.
  Future<EmployeeHomeSummary> recordAttendanceAction({
    required UserAccessContext access,
    required AttendanceAction action,
    EmployeeAttendancePolicy? policy,
    String? selfieLocalPath,
  });
}

/// Publishes punch controls before optional dashboard widgets finish loading.
abstract interface class ProgressiveEmployeeHomeRepository {
  Stream<EmployeeHomeSummary> loadHomeSummaries({
    required UserAccessContext access,
    required bool requestLocationPermission,
  });
}

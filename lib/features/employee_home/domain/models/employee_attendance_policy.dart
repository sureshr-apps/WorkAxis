/// Self-service attendance controls returned by a trusted callable.
class EmployeeAttendancePolicy {
  const EmployeeAttendancePolicy({
    required this.requireAttendanceSelfie,
    required this.requireGeolocation,
    required this.allowBreaks,
    required this.defaultGeofenceRadiusMeters,
    this.requireBranchManagerAttendance = false,
    this.trackLocationDuringShift = false,
    this.locationWarningMinutes = defaultLocationWarningMinutes,
    this.locationAlertMinutes = defaultLocationAlertMinutes,
    this.trackingHeartbeatMinutes = defaultTrackingHeartbeatMinutes,
  });

  /// Minutes between "tracking is still running" heartbeats.
  static const int defaultTrackingHeartbeatMinutes = 10;

  /// Minutes outside the branch before the employee is warned.
  static const int defaultLocationWarningMinutes = 10;

  /// Minutes outside the branch before the manager is alerted.
  static const int defaultLocationAlertMinutes = 15;

  static const defaults = EmployeeAttendancePolicy(
    requireAttendanceSelfie: true,
    requireGeolocation: true,
    allowBreaks: true,
    defaultGeofenceRadiusMeters: 150,
    requireBranchManagerAttendance: false,
  );

  final bool requireAttendanceSelfie;
  final bool requireGeolocation;
  final bool allowBreaks;
  final int defaultGeofenceRadiusMeters;
  final bool requireBranchManagerAttendance;

  /// The organization checks the employee's location during a shift. The
  /// server sends false whenever geolocation is not required.
  final bool trackLocationDuringShift;
  final int locationWarningMinutes;
  final int locationAlertMinutes;
  final int trackingHeartbeatMinutes;
}

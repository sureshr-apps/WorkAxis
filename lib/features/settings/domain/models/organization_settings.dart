/// Operational policy for one customer organization.
///
/// Stored in Firestore `organization_settings/{organizationId}`.
enum PayCalculationBasis {
  hours('hours'),
  workdays('workdays');

  const PayCalculationBasis(this.wireValue);
  final String wireValue;

  static PayCalculationBasis fromWire(Object? value) => values.firstWhere(
    (basis) => basis.wireValue == value,
    orElse: () => hours,
  );
}

enum LateCheckInPolicy {
  ignore('ignore'),
  markLate('markLate'),
  block('block');

  const LateCheckInPolicy(this.wireValue);
  final String wireValue;

  static LateCheckInPolicy fromWire(Object? value) => values.firstWhere(
    (policy) => policy.wireValue == value,
    orElse: () => ignore,
  );
}

class OrganizationSettings {
  const OrganizationSettings({
    required this.geofenceRadiusMeters,
    required this.gracePeriodMinutes,
    required this.allowBreaks,
    required this.requireGeolocation,
    required this.dailyDigest,
    required this.returnAlerts,
    this.requireEmployeeAssetAcknowledgement = true,
    this.requireAttendanceSelfie = true,
    this.requireBranchManagerAttendance = false,
    this.payCalculationBasis = PayCalculationBasis.hours,
    this.overtimeEnabled = false,
    this.allowShiftSwaps = false,
    this.requireManagerApprovalForShiftSwaps = true,
    this.lateCheckInPolicy = LateCheckInPolicy.ignore,
    this.earlyCheckInMinutes = 120,
    this.checkoutReminderMinutes = 30,
    this.overtimeReviewMinutes = 240,
    this.maxSessionHours = 16,
    this.trackLocationDuringShift = false,
    this.locationWarningMinutes = 10,
    this.locationAlertMinutes = 15,
    this.countTrackingGapsAsUnauthorized = true,
    this.operationsEmail,
    this.emergencyPhone,
  });

  /// Policy applied until an administrator saves the organization's own.
  static const OrganizationSettings defaults = OrganizationSettings(
    geofenceRadiusMeters: 150,
    gracePeriodMinutes: 15,
    allowBreaks: true,
    requireGeolocation: true,
    dailyDigest: true,
    returnAlerts: true,
    requireEmployeeAssetAcknowledgement: true,
    requireAttendanceSelfie: true,
    requireBranchManagerAttendance: false,
    payCalculationBasis: PayCalculationBasis.hours,
    overtimeEnabled: false,
    allowShiftSwaps: false,
    requireManagerApprovalForShiftSwaps: true,
    lateCheckInPolicy: LateCheckInPolicy.ignore,
    trackLocationDuringShift: false,
    locationWarningMinutes: 10,
    locationAlertMinutes: 15,
    countTrackingGapsAsUnauthorized: true,
  );

  /// Geofence radius used when a branch has no positive radius configured.
  final int geofenceRadiusMeters;

  /// Minutes after shift start before a check-in counts as late.
  final int gracePeriodMinutes;
  final bool allowBreaks;
  final bool requireGeolocation;
  final bool dailyDigest;
  final bool returnAlerts;
  final bool requireEmployeeAssetAcknowledgement;
  final bool requireAttendanceSelfie;
  final bool requireBranchManagerAttendance;
  final PayCalculationBasis payCalculationBasis;
  final bool overtimeEnabled;
  final bool allowShiftSwaps;
  final bool requireManagerApprovalForShiftSwaps;
  final LateCheckInPolicy lateCheckInPolicy;

  /// How long before a shift starts a check-in still counts toward it.
  final int earlyCheckInMinutes;

  /// How long after the shift ends the employee is reminded to check out.
  final int checkoutReminderMinutes;

  /// Overtime allowed after the shift ends before an open session is
  /// flagged for the manager (a later check-out is still recorded).
  final int overtimeReviewMinutes;

  /// After this long an open session is closed as a missing check-out.
  final int maxSessionHours;

  /// Whether phones watch the employee's position from check-in to check-out.
  /// Only effective while [requireGeolocation] is on.
  final bool trackLocationDuringShift;

  /// Minutes outside the branch before the employee is warned.
  final int locationWarningMinutes;

  /// Minutes outside the branch before the manager is alerted; always greater
  /// than [locationWarningMinutes].
  final int locationAlertMinutes;

  /// Whether a period when tracking was interrupted (phone off, app closed)
  /// adds to the unauthorized total unless a manager authorizes it. When off,
  /// managers still see it but it adds nothing.
  final bool countTrackingGapsAsUnauthorized;
  final String? operationsEmail;
  final String? emergencyPhone;

  OrganizationSettings copyWith({
    int? geofenceRadiusMeters,
    int? gracePeriodMinutes,
    bool? allowBreaks,
    bool? requireGeolocation,
    bool? dailyDigest,
    bool? returnAlerts,
    bool? requireEmployeeAssetAcknowledgement,
    bool? requireAttendanceSelfie,
    bool? requireBranchManagerAttendance,
    PayCalculationBasis? payCalculationBasis,
    bool? overtimeEnabled,
    bool? allowShiftSwaps,
    bool? requireManagerApprovalForShiftSwaps,
    LateCheckInPolicy? lateCheckInPolicy,
    int? earlyCheckInMinutes,
    int? checkoutReminderMinutes,
    int? overtimeReviewMinutes,
    int? maxSessionHours,
    bool? trackLocationDuringShift,
    int? locationWarningMinutes,
    int? locationAlertMinutes,
    bool? countTrackingGapsAsUnauthorized,
    String? operationsEmail,
    String? emergencyPhone,
  }) => OrganizationSettings(
    geofenceRadiusMeters: geofenceRadiusMeters ?? this.geofenceRadiusMeters,
    gracePeriodMinutes: gracePeriodMinutes ?? this.gracePeriodMinutes,
    allowBreaks: allowBreaks ?? this.allowBreaks,
    requireGeolocation: requireGeolocation ?? this.requireGeolocation,
    dailyDigest: dailyDigest ?? this.dailyDigest,
    returnAlerts: returnAlerts ?? this.returnAlerts,
    requireEmployeeAssetAcknowledgement:
        requireEmployeeAssetAcknowledgement ??
        this.requireEmployeeAssetAcknowledgement,
    requireAttendanceSelfie:
        requireAttendanceSelfie ?? this.requireAttendanceSelfie,
    requireBranchManagerAttendance:
        requireBranchManagerAttendance ?? this.requireBranchManagerAttendance,
    payCalculationBasis: payCalculationBasis ?? this.payCalculationBasis,
    overtimeEnabled: overtimeEnabled ?? this.overtimeEnabled,
    allowShiftSwaps: allowShiftSwaps ?? this.allowShiftSwaps,
    requireManagerApprovalForShiftSwaps:
        requireManagerApprovalForShiftSwaps ??
        this.requireManagerApprovalForShiftSwaps,
    lateCheckInPolicy: lateCheckInPolicy ?? this.lateCheckInPolicy,
    earlyCheckInMinutes: earlyCheckInMinutes ?? this.earlyCheckInMinutes,
    checkoutReminderMinutes:
        checkoutReminderMinutes ?? this.checkoutReminderMinutes,
    overtimeReviewMinutes: overtimeReviewMinutes ?? this.overtimeReviewMinutes,
    maxSessionHours: maxSessionHours ?? this.maxSessionHours,
    trackLocationDuringShift:
        trackLocationDuringShift ?? this.trackLocationDuringShift,
    locationWarningMinutes:
        locationWarningMinutes ?? this.locationWarningMinutes,
    locationAlertMinutes: locationAlertMinutes ?? this.locationAlertMinutes,
    countTrackingGapsAsUnauthorized:
        countTrackingGapsAsUnauthorized ?? this.countTrackingGapsAsUnauthorized,
    operationsEmail: operationsEmail ?? this.operationsEmail,
    emergencyPhone: emergencyPhone ?? this.emergencyPhone,
  );

  @override
  bool operator ==(Object other) =>
      other is OrganizationSettings &&
      other.geofenceRadiusMeters == geofenceRadiusMeters &&
      other.gracePeriodMinutes == gracePeriodMinutes &&
      other.allowBreaks == allowBreaks &&
      other.requireGeolocation == requireGeolocation &&
      other.dailyDigest == dailyDigest &&
      other.returnAlerts == returnAlerts &&
      other.requireEmployeeAssetAcknowledgement ==
          requireEmployeeAssetAcknowledgement &&
      other.requireAttendanceSelfie == requireAttendanceSelfie &&
      other.requireBranchManagerAttendance == requireBranchManagerAttendance &&
      other.payCalculationBasis == payCalculationBasis &&
      other.overtimeEnabled == overtimeEnabled &&
      other.allowShiftSwaps == allowShiftSwaps &&
      other.requireManagerApprovalForShiftSwaps ==
          requireManagerApprovalForShiftSwaps &&
      other.lateCheckInPolicy == lateCheckInPolicy &&
      other.earlyCheckInMinutes == earlyCheckInMinutes &&
      other.checkoutReminderMinutes == checkoutReminderMinutes &&
      other.overtimeReviewMinutes == overtimeReviewMinutes &&
      other.maxSessionHours == maxSessionHours &&
      other.trackLocationDuringShift == trackLocationDuringShift &&
      other.locationWarningMinutes == locationWarningMinutes &&
      other.locationAlertMinutes == locationAlertMinutes &&
      other.countTrackingGapsAsUnauthorized ==
          countTrackingGapsAsUnauthorized &&
      other.operationsEmail == operationsEmail &&
      other.emergencyPhone == emergencyPhone;

  @override
  int get hashCode => Object.hashAll([
    geofenceRadiusMeters,
    gracePeriodMinutes,
    allowBreaks,
    requireGeolocation,
    dailyDigest,
    returnAlerts,
    requireEmployeeAssetAcknowledgement,
    requireAttendanceSelfie,
    requireBranchManagerAttendance,
    payCalculationBasis,
    overtimeEnabled,
    allowShiftSwaps,
    requireManagerApprovalForShiftSwaps,
    lateCheckInPolicy,
    earlyCheckInMinutes,
    checkoutReminderMinutes,
    overtimeReviewMinutes,
    maxSessionHours,
    trackLocationDuringShift,
    locationWarningMinutes,
    locationAlertMinutes,
    countTrackingGapsAsUnauthorized,
    operationsEmail,
    emergencyPhone,
  ]);
}

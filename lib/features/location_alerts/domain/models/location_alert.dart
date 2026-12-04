/// What kind of period the alert covers.
enum LocationAlertKind {
  /// The employee was away from the branch (or their location was off).
  outside,

  /// Tracking was interrupted (phone off, app closed or killed); where the
  /// employee was is unknown.
  gap,
}

/// Why the employee was reported away from the branch.
enum LocationAlertReason {
  /// The phone reported a position outside the branch geofence.
  outside,

  /// The phone's location was switched off or unavailable.
  locationOff,

  /// A fake-location app was detected on the phone.
  mockedLocation,

  /// The phone stopped reporting (gap alerts only).
  trackingInterrupted,
}

/// Whether the employee is still outside (or silent) as far as the server
/// knows. A voided alert was only a phone that was offline; it is never shown.
enum LocationAlertStatus { open, closed, voided }

/// A manager's verdict on an outside period.
enum LocationAlertAuthorization { pending, authorized, unauthorized }

/// What a manager decides about an outside period.
enum LocationAlertDecision {
  /// Excuses the period (needs a note); it leaves the unauthorized total.
  authorize,

  /// Confirms the period as unauthorized (or puts it back as unauthorized).
  unauthorize,
}

/// One period an employee (or Branch Manager) stayed outside the branch for
/// at least the organization's alert time. Stored in Firestore
/// `location_alerts/{id}`; written only by the server.
class LocationAlert {
  const LocationAlert({
    required this.id,
    required this.organizationId,
    required this.branchId,
    required this.employeeId,
    required this.employeeName,
    required this.isBranchManager,
    required this.entryId,
    required this.workDate,
    required this.reason,
    required this.outsideSince,
    required this.alertedAt,
    required this.status,
    required this.authorization,
    this.kind = LocationAlertKind.outside,
    this.counted,
    this.lastLatitude,
    this.lastLongitude,
    this.lastAccuracyMeters,
    this.endedAt,
    this.endEstimated = false,
    this.durationSeconds,
    this.reviewedById,
    this.reviewedBy,
    this.reviewedAt,
    this.reviewNote,
  });

  final String id;
  final String organizationId;
  final String branchId;
  final String employeeId;
  final String employeeName;

  /// The alert is about a Branch Manager's own attendance (Org Admins only).
  final bool isBranchManager;
  final String entryId;

  /// The shift's business calendar date.
  final DateTime workDate;
  final LocationAlertReason reason;
  final DateTime outsideSince;
  final DateTime alertedAt;
  final LocationAlertStatus status;
  final LocationAlertAuthorization authorization;
  final LocationAlertKind kind;

  /// Whether the closed period adds to the unauthorized total; null on older
  /// documents and open alerts.
  final bool? counted;
  final double? lastLatitude;
  final double? lastLongitude;
  final double? lastAccuracyMeters;
  final DateTime? endedAt;

  /// The phone never reported the return; the server closed the period at
  /// check-out, so [durationSeconds] is an upper estimate.
  final bool endEstimated;
  final int? durationSeconds;
  final String? reviewedById;
  final String? reviewedBy;
  final DateTime? reviewedAt;
  final String? reviewNote;

  bool get isOpen => status == LocationAlertStatus.open;
  bool get isGap => kind == LocationAlertKind.gap;
  bool get isVoided => status == LocationAlertStatus.voided;
  bool get isPending => authorization == LocationAlertAuthorization.pending;

  /// How long the period lasted: the recorded duration when closed, else the
  /// time since [outsideSince] as of [now].
  Duration duration(DateTime now) {
    final recorded = durationSeconds;
    if (!isOpen && recorded != null) return Duration(seconds: recorded);
    final elapsed = now.difference(outsideSince);
    return elapsed.isNegative ? Duration.zero : elapsed;
  }

  LocationAlert copyWithReview({
    required LocationAlertAuthorization authorization,
    String? reviewedById,
    String? reviewedBy,
    DateTime? reviewedAt,
    String? reviewNote,
  }) => LocationAlert(
    id: id,
    organizationId: organizationId,
    branchId: branchId,
    employeeId: employeeId,
    employeeName: employeeName,
    isBranchManager: isBranchManager,
    entryId: entryId,
    workDate: workDate,
    reason: reason,
    outsideSince: outsideSince,
    alertedAt: alertedAt,
    status: status,
    authorization: authorization,
    kind: kind,
    counted: counted,
    lastLatitude: lastLatitude,
    lastLongitude: lastLongitude,
    lastAccuracyMeters: lastAccuracyMeters,
    endedAt: endedAt,
    endEstimated: endEstimated,
    durationSeconds: durationSeconds,
    reviewedById: reviewedById,
    reviewedBy: reviewedBy,
    reviewedAt: reviewedAt,
    reviewNote: reviewNote,
  );
}

/// The server's answer to a review: the alert's new verdict and the
/// attendance entry's new unauthorized total.
class LocationAlertReviewResult {
  const LocationAlertReviewResult({
    required this.id,
    required this.authorization,
    required this.unauthorizedOutsideSeconds,
    required this.outsideAlertCount,
  });

  final String id;
  final LocationAlertAuthorization authorization;
  final int unauthorizedOutsideSeconds;
  final int outsideAlertCount;
}

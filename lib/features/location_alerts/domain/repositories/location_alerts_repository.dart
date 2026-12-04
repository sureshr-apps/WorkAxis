import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/location_alerts/domain/models/location_alert.dart';

/// Outside-the-branch alerts for managers: organization-wide for Org Admins
/// (including Branch Managers' own alerts), the active branch's employees for
/// Branch Managers (never their own or other managers' alerts).
abstract interface class LocationAlertsRepository {
  /// All alerts in the caller's scope, open and closed, pending and reviewed.
  Future<List<LocationAlert>> getAlerts({
    required UserAccessContext access,
    String? activeBranchId,
  });

  /// Authorizes (a note is required) or confirms as unauthorized one alert.
  Future<LocationAlertReviewResult> reviewAlert({
    required UserAccessContext access,
    required String alertId,
    required LocationAlertDecision decision,
    String? note,
    String? activeBranchId,
  });
}

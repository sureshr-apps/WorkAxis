import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:workaxis/core/backend/data_gateway.dart';
import 'package:workaxis/core/errors/backend_error_mapper.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/attendance/domain/services/attendance_exceptions_scope.dart';
import 'package:workaxis/features/location_alerts/data/location_alert_mapper.dart';
import 'package:workaxis/features/location_alerts/domain/models/location_alert.dart';
import 'package:workaxis/features/location_alerts/domain/repositories/location_alerts_repository.dart';

/// Reads `location_alerts` from Firestore with the filters the security rules
/// require (`organizationId`; for Branch Managers also `branchId` and
/// `employeeRole == 'employee'`) and sends decisions through the
/// `ReviewLocationAlert` `dataOp`, which also updates the attendance entry's
/// unauthorized total. Sorting and further filtering happen client-side so no
/// composite index is needed.
class FirestoreLocationAlertsRepository implements LocationAlertsRepository {
  FirestoreLocationAlertsRepository({
    required this.gateway,
    FirebaseFirestore? firestore,
  }) : _customFirestore = firestore;

  /// Upper bound on documents returned by one query.
  static const int maxPerQuery = 500;

  static const String collectionName = 'location_alerts';
  static const String employeeRole = 'employee';

  final DataGateway gateway;
  final FirebaseFirestore? _customFirestore;

  FirebaseFirestore get _firestore =>
      _customFirestore ?? FirebaseFirestore.instance;

  @override
  Future<List<LocationAlert>> getAlerts({
    required UserAccessContext access,
    String? activeBranchId,
  }) async {
    final scope = AttendanceExceptionsScope.reviewer(access, activeBranchId);
    try {
      var query = _firestore
          .collection(collectionName)
          .where('organizationId', isEqualTo: scope.organizationId);
      final branchId = scope.branchId;
      if (branchId != null) {
        query = query
            .where('branchId', isEqualTo: branchId)
            .where('employeeRole', isEqualTo: employeeRole);
      }
      final snapshot = await query
          .orderBy('outsideSince', descending: true)
          .limit(maxPerQuery)
          .get();
      final alerts =
          snapshot.docs
              .map((d) => LocationAlertMapper.fromData(d.id, d.data()))
              // A quiet phone that was only offline: never shown.
              .where((a) => !a.isVoided)
              // A manager never reviews their own or another manager's alert.
              .where(
                (a) =>
                    branchId == null ||
                    (!a.isBranchManager && a.employeeId != access.user.id),
              )
              .toList()
            ..sort((a, b) => b.outsideSince.compareTo(a.outsideSince));
      return List.unmodifiable(alerts);
    } catch (e, st) {
      throw mapBackendError(e, st);
    }
  }

  @override
  Future<LocationAlertReviewResult> reviewAlert({
    required UserAccessContext access,
    required String alertId,
    required LocationAlertDecision decision,
    String? note,
    String? activeBranchId,
  }) async {
    final scope = AttendanceExceptionsScope.reviewer(access, activeBranchId);
    final trimmed = note?.trim();
    final data = await gateway.call('ReviewLocationAlert', {
      'id': alertId,
      'decision': decision.name,
      if (trimmed != null && trimmed.isNotEmpty) 'note': trimmed,
      'activeBranchId': ?scope.branchId,
    });
    return LocationAlertMapper.resultFromData(data);
  }
}

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:workaxis/core/backend/data_gateway.dart';
import 'package:workaxis/core/backend/firestore_pages.dart';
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
/// unauthorized total. Indexed queries page through pending alerts separately
/// from the newest reviewed alerts.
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
      final visible = query.where('status', whereIn: ['open', 'closed']);
      final pending = visible
          .where('authorization', isEqualTo: 'pending')
          .orderBy('outsideSince', descending: true);
      final reviewed = visible
          .where('authorization', whereIn: ['authorized', 'unauthorized'])
          .orderBy('outsideSince', descending: true);
      final (pendingAlerts, reviewedPage) = await (
        _loadPending(pending),
        reviewed.limit(maxPerQuery).get(),
      ).wait;
      final alerts =
          [
                ...pendingAlerts,
                for (final doc in reviewedPage.docs)
                  LocationAlertMapper.fromData(doc.id, doc.data()),
              ]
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

  Future<List<LocationAlert>> _loadPending(
    Query<Map<String, dynamic>> query,
  ) async {
    final alerts = <LocationAlert>[];
    await for (final page in firestorePages(query, pageSize: maxPerQuery)) {
      alerts.addAll(
        page.map((doc) => LocationAlertMapper.fromData(doc.id, doc.data())),
      );
    }
    return alerts;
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

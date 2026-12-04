import 'package:workaxis/core/errors/app_exceptions.dart';
import 'package:workaxis/core/errors/validation_exception.dart';
import 'package:workaxis/core/time/business_time.dart';
import 'package:workaxis/core/time/clock.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/attendance/domain/services/attendance_exceptions_scope.dart';
import 'package:workaxis/features/location_alerts/domain/models/location_alert.dart';
import 'package:workaxis/features/location_alerts/domain/repositories/location_alerts_repository.dart';

/// In-memory [LocationAlertsRepository] for demo mode and tests with the same
/// scoping and review rules as the server: an employee still outside because
/// their location is off, a closed 40-minute outside period waiting for a
/// decision, an authorized one, tracking-interrupted (gap) alerts (open, counted
/// and not counted), a fake-location alert and a Branch Manager's own alert
/// that only an Org Admin sees.
class MockLocationAlertsRepository implements LocationAlertsRepository {
  MockLocationAlertsRepository({
    Now? now,
    List<LocationAlert>? alerts,
    this.delay = Duration.zero,
  }) : _now = now ?? systemNow {
    _alerts = alerts ?? _demoAlerts(_now());
  }

  /// Maximum note length the server accepts.
  static const int maxNoteLength = 500;

  final Now _now;
  final Duration delay;
  late List<LocationAlert> _alerts;

  @override
  Future<List<LocationAlert>> getAlerts({
    required UserAccessContext access,
    String? activeBranchId,
  }) async {
    final scope = AttendanceExceptionsScope.reviewer(access, activeBranchId);
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    return List.unmodifiable(
      _alerts.where((a) => _visible(a, access, scope)).toList()
        ..sort((a, b) => b.outsideSince.compareTo(a.outsideSince)),
    );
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
    final trimmed = note?.trim() ?? '';
    if (decision == LocationAlertDecision.authorize) {
      if (trimmed.isEmpty) {
        throw ValidationException('Add a note to authorize this period.');
      }
      if (trimmed.length > maxNoteLength) {
        throw ValidationException(
          'The note can be at most $maxNoteLength characters.',
        );
      }
    }
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    final index = _alerts.indexWhere((a) => a.id == alertId);
    if (index < 0 || !_visible(_alerts[index], access, scope)) {
      throw const NotFoundException('Location alert not found.');
    }
    final authorize = decision == LocationAlertDecision.authorize;
    final reviewed = _alerts[index].copyWithReview(
      authorization: authorize
          ? LocationAlertAuthorization.authorized
          : LocationAlertAuthorization.unauthorized,
      reviewedById: access.user.id,
      reviewedBy: access.user.name,
      reviewedAt: _now(),
      reviewNote: trimmed.isEmpty ? null : trimmed,
    );
    _alerts = [
      for (var i = 0; i < _alerts.length; i++)
        i == index ? reviewed : _alerts[i],
    ];
    final unauthorized = _alerts.where(
      (a) =>
          a.entryId == reviewed.entryId &&
          !a.isOpen &&
          a.authorization != LocationAlertAuthorization.authorized,
    );
    return LocationAlertReviewResult(
      id: reviewed.id,
      authorization: reviewed.authorization,
      unauthorizedOutsideSeconds: unauthorized.fold(
        0,
        (total, a) => total + (a.durationSeconds ?? 0),
      ),
      outsideAlertCount: unauthorized.length,
    );
  }

  bool _visible(
    LocationAlert alert,
    UserAccessContext access,
    ({String organizationId, String? branchId}) scope,
  ) {
    if (alert.isVoided) return false;
    if (alert.organizationId != scope.organizationId) return false;
    final branchId = scope.branchId;
    if (branchId == null) return true;
    return alert.branchId == branchId &&
        !alert.isBranchManager &&
        alert.employeeId != access.user.id;
  }

  static List<LocationAlert> _demoAlerts(DateTime now) {
    final today = BusinessTime.dateOf(now);
    LocationAlert alert({
      required String id,
      required String employeeId,
      required String employeeName,
      required LocationAlertReason reason,
      required Duration outsideFor,
      bool open = false,
      bool isBranchManager = false,
      LocationAlertKind kind = LocationAlertKind.outside,
      bool? counted,
      LocationAlertAuthorization authorization =
          LocationAlertAuthorization.pending,
      Duration? duration,
      String? reviewNote,
    }) {
      final since = now.subtract(outsideFor);
      return LocationAlert(
        id: id,
        organizationId: 'org-acme',
        branchId: 'br-01',
        employeeId: employeeId,
        employeeName: employeeName,
        isBranchManager: isBranchManager,
        entryId: 'att-$id',
        workDate: today,
        reason: reason,
        outsideSince: since,
        alertedAt: since.add(const Duration(minutes: 15)),
        status: open ? LocationAlertStatus.open : LocationAlertStatus.closed,
        authorization: authorization,
        kind: kind,
        counted: open ? null : counted,
        endedAt: open ? null : since.add(duration ?? Duration.zero),
        durationSeconds: open ? null : duration?.inSeconds,
        reviewedById: reviewNote == null ? null : 'user-bm-multi-01',
        reviewedBy: reviewNote == null ? null : 'Branch Manager',
        reviewedAt: reviewNote == null
            ? null
            : since.add(
                (duration ?? Duration.zero) + const Duration(minutes: 5),
              ),
        reviewNote: reviewNote,
      );
    }

    return [
      alert(
        id: 'loc-demo-off',
        employeeId: 'user-emp-01',
        employeeName: 'Sarah Connor',
        reason: LocationAlertReason.locationOff,
        outsideFor: const Duration(minutes: 35),
        open: true,
      ),
      alert(
        id: 'loc-demo-outside',
        employeeId: 'user-emp-02',
        employeeName: 'Alex Chen',
        reason: LocationAlertReason.outside,
        outsideFor: const Duration(hours: 3),
        duration: const Duration(minutes: 40),
      ),
      alert(
        id: 'loc-demo-authorized',
        employeeId: 'user-emp-05',
        employeeName: 'Mina Patel',
        reason: LocationAlertReason.outside,
        outsideFor: const Duration(hours: 5),
        duration: const Duration(minutes: 25),
        authorization: LocationAlertAuthorization.authorized,
        reviewNote: 'Bank errand approved by the shift lead',
      ),
      alert(
        id: 'loc-demo-manager',
        employeeId: 'user-bm-multi-01',
        employeeName: 'Branch Manager',
        reason: LocationAlertReason.outside,
        outsideFor: const Duration(hours: 4),
        duration: const Duration(minutes: 30),
        isBranchManager: true,
      ),
      alert(
        id: 'loc-demo-gap-open',
        employeeId: 'user-emp-03',
        employeeName: 'Diego Ramos',
        reason: LocationAlertReason.trackingInterrupted,
        kind: LocationAlertKind.gap,
        outsideFor: const Duration(minutes: 25),
        open: true,
      ),
      alert(
        id: 'loc-demo-gap-counted',
        employeeId: 'user-emp-04',
        employeeName: 'Priya Nair',
        reason: LocationAlertReason.trackingInterrupted,
        kind: LocationAlertKind.gap,
        outsideFor: const Duration(hours: 2),
        duration: const Duration(minutes: 55),
        counted: true,
      ),
      alert(
        id: 'loc-demo-gap-uncounted',
        employeeId: 'user-emp-06',
        employeeName: 'Omar Haddad',
        reason: LocationAlertReason.trackingInterrupted,
        kind: LocationAlertKind.gap,
        outsideFor: const Duration(hours: 6),
        duration: const Duration(minutes: 45),
        counted: false,
      ),
      alert(
        id: 'loc-demo-mocked',
        employeeId: 'user-emp-07',
        employeeName: 'Lena Fischer',
        reason: LocationAlertReason.mockedLocation,
        outsideFor: const Duration(hours: 7),
        duration: const Duration(minutes: 20),
      ),
    ];
  }
}

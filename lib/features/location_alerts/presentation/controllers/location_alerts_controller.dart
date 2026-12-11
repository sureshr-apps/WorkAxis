import 'package:flutter/foundation.dart';
import 'package:workaxis/core/errors/user_message.dart';
import 'package:workaxis/core/session/session_scoped.dart';
import 'package:workaxis/core/state/request_generation.dart';
import 'package:workaxis/core/state/safe_notifier.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/location_alerts/domain/models/location_alert.dart';
import 'package:workaxis/features/location_alerts/domain/repositories/location_alerts_repository.dart';

/// Outside-the-branch alerts for a manager to decide: organization-wide for
/// Org Admins, the active branch's employees for Branch Managers. Created per
/// screen; [reset] clears it when the active branch changes.
class LocationAlertsController extends ChangeNotifier
    with SafeNotifier
    implements SessionScoped {
  LocationAlertsController({required this.repository});

  final LocationAlertsRepository repository;
  final RequestGeneration _requests = RequestGeneration();

  /// Bumped by [reset]; decisions started before it must not touch state.
  int _epoch = 0;
  List<LocationAlert> _alerts = const [];
  bool _isLoading = false;
  bool _hasLoaded = false;
  bool _isSaving = false;
  bool _showReviewed = false;
  String? _errorMessage;
  String? _actionErrorMessage;

  bool get isLoading => _isLoading;
  bool get hasLoaded => _hasLoaded;
  bool get isSaving => _isSaving;
  bool get showReviewed => _showReviewed;
  String? get errorMessage => _errorMessage;
  String? get actionErrorMessage => _actionErrorMessage;

  List<LocationAlert>? _cachedNeedingAttention;
  List<LocationAlert>? _cachedReviewed;
  List<LocationAlert>? _cachedSource;

  void _ensurePartitioned() {
    if (identical(_cachedSource, _alerts)) return;
    _cachedSource = _alerts;
    final pending = _alerts.where((a) => a.isPending).toList()
      ..sort((a, b) {
        if (a.isOpen != b.isOpen) return a.isOpen ? -1 : 1;
        return b.outsideSince.compareTo(a.outsideSince);
      });
    final done = _alerts.where((a) => !a.isPending).toList()
      ..sort(
        (a, b) => (b.reviewedAt ?? b.outsideSince).compareTo(
          a.reviewedAt ?? a.outsideSince,
        ),
      );
    _cachedNeedingAttention = List.unmodifiable(pending);
    _cachedReviewed = List.unmodifiable(done);
  }

  /// Alerts still waiting for a decision: periods the employee is still
  /// outside first, then the most recent.
  List<LocationAlert> get needingAttention {
    _ensurePartitioned();
    return _cachedNeedingAttention!;
  }

  /// Alerts a manager already authorized or confirmed, newest review first.
  List<LocationAlert> get reviewed {
    _ensurePartitioned();
    return _cachedReviewed!;
  }

  int get pendingCount => needingAttention.length;

  void setShowReviewed(bool value) {
    if (_showReviewed == value) return;
    _showReviewed = value;
    notifyListeners();
  }

  Future<void> load({
    required UserAccessContext access,
    String? activeBranchId,
  }) async {
    final token = _requests.next();
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final result = await repository.getAlerts(
        access: access,
        activeBranchId: activeBranchId,
      );
      if (!_requests.isCurrent(token)) return;
      _alerts = List.unmodifiable(result);
      _hasLoaded = true;
    } catch (e, st) {
      if (!_requests.isCurrent(token)) return;
      _errorMessage = userMessageFor(
        e,
        st,
        fallback: 'Could not load location alerts. Try again.',
      );
    }
    _isLoading = false;
    notifyListeners();
  }

  /// Excuses an outside period; the note is required.
  Future<bool> authorize({
    required UserAccessContext access,
    required String alertId,
    required String note,
    String? activeBranchId,
  }) => _decide(
    access: access,
    activeBranchId: activeBranchId,
    request: () => repository.reviewAlert(
      access: access,
      alertId: alertId,
      decision: LocationAlertDecision.authorize,
      note: note,
      activeBranchId: activeBranchId,
    ),
  );

  /// Confirms an outside period as unauthorized (or puts it back as such).
  Future<bool> confirmUnauthorized({
    required UserAccessContext access,
    required String alertId,
    String? activeBranchId,
  }) => _decide(
    access: access,
    activeBranchId: activeBranchId,
    request: () => repository.reviewAlert(
      access: access,
      alertId: alertId,
      decision: LocationAlertDecision.unauthorize,
      activeBranchId: activeBranchId,
    ),
  );

  /// Runs a decision and, on success, reloads the list so the decided alert
  /// moves and anything decided elsewhere is reflected.
  Future<bool> _decide({
    required UserAccessContext access,
    required String? activeBranchId,
    required Future<LocationAlertReviewResult> Function() request,
  }) async {
    final epoch = _epoch;
    _isSaving = true;
    _actionErrorMessage = null;
    notifyListeners();
    try {
      await request();
      if (epoch != _epoch || isDisposed) return false;
      _isSaving = false;
      await load(access: access, activeBranchId: activeBranchId);
      return true;
    } catch (e, st) {
      if (epoch != _epoch || isDisposed) return false;
      _actionErrorMessage = userMessageFor(
        e,
        st,
        fallback: 'This alert could not be reviewed. Try again.',
      );
      _isSaving = false;
      notifyListeners();
      return false;
    }
  }

  void clearActionError() {
    if (_actionErrorMessage == null) return;
    _actionErrorMessage = null;
    notifyListeners();
  }

  @override
  void reset() {
    _epoch++;
    _requests.invalidate();
    _alerts = const [];
    _isLoading = false;
    _hasLoaded = false;
    _isSaving = false;
    _showReviewed = false;
    _errorMessage = null;
    _actionErrorMessage = null;
    notifyListeners();
  }
}

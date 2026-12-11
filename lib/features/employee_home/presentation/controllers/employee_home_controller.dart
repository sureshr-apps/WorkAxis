import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:workaxis/core/errors/app_exceptions.dart';
import 'package:workaxis/core/errors/user_message.dart';
import 'package:workaxis/core/session/session_scoped.dart';
import 'package:workaxis/core/state/request_generation.dart';
import 'package:workaxis/core/state/safe_notifier.dart';
import 'package:workaxis/core/time/clock.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/attendance/domain/models/attendance_entry.dart'
    show AttendanceEntry;
import 'package:workaxis/features/attendance/domain/services/checkout_stage.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_attendance_state.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_attendance_policy.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_home_summary.dart';
import 'package:workaxis/features/employee_home/domain/repositories/employee_home_repository.dart';
import 'package:workaxis/features/employee_home/domain/repositories/employee_home_simulator.dart';
import 'package:workaxis/features/employee_home/domain/services/attendance_session_observer.dart';
import 'package:workaxis/features/employee_home/presentation/models/checkout_notice.dart';

enum EmployeeHomeStatus { initial, loading, loaded, error }

/// Controller managing Employee Home presentation state.
class EmployeeHomeController extends ChangeNotifier
    with SafeNotifier
    implements SessionScoped {
  final EmployeeHomeRepository repository;

  final RequestGeneration _requests = RequestGeneration();
  final RequestGeneration _actionRequests = RequestGeneration();
  final RequestGeneration _policyRequests = RequestGeneration();
  final ValueNotifier<int> _clockTick = ValueNotifier<int>(0);
  EmployeeHomeStatus _status = EmployeeHomeStatus.initial;

  /// Fires once per second while a shift is running so only the elapsed clock
  /// widget needs to rebuild.
  ValueListenable<int> get clockTick => _clockTick;
  EmployeeHomeSummary? _summary;
  String? _errorMessage;
  String? _actionErrorMessage;
  bool _isActionProcessing = false;
  bool _actionHitSessionLimit = false;
  AttendanceAction? _processingAction;
  UserAccessContext? _access;
  String? _loadedFor;
  DateTime? _loadedAt;

  /// How long a loaded summary is reused as is when Home is opened again.
  static const Duration freshFor = Duration(seconds: 30);

  String _loadKey(UserAccessContext access) =>
      '${access.user.id}|${access.activeBranch?.branchId ?? ''}';

  EmployeeHomeController({
    required this.repository,
    Now? now,
    this.sessionObserver,
  }) : _now = now ?? systemNow;

  /// Follows the open session (e.g. shift location tracking); optional.
  final AttendanceSessionObserver? sessionObserver;

  final Now _now;
  Timer? _ticker;

  /// The debug-only simulator, or null in production builds and for any
  /// repository that is not a mock. Screens render demo controls only when
  /// this is non-null.
  EmployeeHomeSimulator? get simulator {
    if (!kDebugMode) return null;
    final repo = repository;
    if (repo is EmployeeHomeSimulator) return repo as EmployeeHomeSimulator;
    return null;
  }

  EmployeeHomeStatus get status => _status;
  bool get isLoading => _status == EmployeeHomeStatus.loading;
  bool get hasError => _status == EmployeeHomeStatus.error;
  bool get isActionProcessing => _isActionProcessing;

  /// The attendance action currently being recorded, or null. Only the
  /// button for this action shows progress.
  AttendanceAction? get processingAction => _processingAction;

  /// The summary with elapsed time measured now, so a running shift keeps
  /// moving between loads.
  EmployeeHomeSummary? get summary => _summary?.atTime(_now());

  /// In-app reminder for an open session whose shift has ended, measured now.
  /// The running-session ticker keeps it current.
  CheckoutNotice? get checkoutNotice =>
      CheckoutNotice.of(_summary?.attendanceEntry, _now());

  /// The open session when it has passed its maximum length (flagged by the
  /// server or past its stored expiry), measured now; otherwise null. Check
  /// Out and breaks are refused for it, so the employee is asked when they
  /// left instead.
  AttendanceEntry? get sessionLimitExceededEntry {
    final entry = _summary?.attendanceEntry;
    if (entry == null || !entry.isOpen) return null;
    return entry.checkoutStageAt(_now()) == CheckoutStage.limitExceeded
        ? entry
        : null;
  }

  /// Whether the last attendance action was refused because the open session
  /// passed its maximum length (the server's clock decides).
  bool get actionHitSessionLimit => _actionHitSessionLimit;

  /// Failure from the last load attempt.
  String? get errorMessage => _errorMessage;

  /// Failure from the last attendance action; kept separate from load errors so
  /// a failed punch never replaces the loaded summary with an error state.
  String? get actionErrorMessage => _actionErrorMessage;

  /// Loads today's summary. The OS location prompt is shown only when
  /// [requestLocationPermission] is true, which callers set solely from an
  /// explicit user action.
  Future<void> loadHomeSummary({
    required UserAccessContext access,
    bool requestLocationPermission = false,
  }) => _loadSummary(
    access: access,
    requestLocationPermission: requestLocationPermission,
    silent: false,
  );

  /// Opens Home without flashing a spinner on a return visit. What is already
  /// loaded for this user and branch stays on screen: a recent load is reused
  /// as is, an older one is refreshed in the background. Anything else (first
  /// visit, another user or branch) loads normally.
  Future<void> openHome({required UserAccessContext access}) {
    final loadedAt = _loadedAt;
    final reusable =
        _summary != null &&
        loadedAt != null &&
        _loadedFor == _loadKey(access) &&
        _status == EmployeeHomeStatus.loaded;
    if (!reusable) return loadHomeSummary(access: access);
    _access = access;
    if (_now().difference(loadedAt) < freshFor) return Future.value();
    return _loadSummary(access: access, silent: true);
  }

  Future<void> _loadSummary({
    required UserAccessContext access,
    bool requestLocationPermission = false,
    required bool silent,
  }) async {
    _access = access;
    final token = _requests.next();
    if (!silent) {
      _status = EmployeeHomeStatus.loading;
      _errorMessage = null;
      notifyListeners();
    }

    var published = false;
    try {
      final source = repository;
      final summaries = source is ProgressiveEmployeeHomeRepository
          ? (source as ProgressiveEmployeeHomeRepository).loadHomeSummaries(
              access: access,
              requestLocationPermission: requestLocationPermission,
            )
          : Stream.fromFuture(
              source.getEmployeeHomeSummary(
                access: access,
                requestLocationPermission: requestLocationPermission,
              ),
            );
      await for (final result in summaries) {
        if (!_requests.isCurrent(token) || isDisposed) return;
        _summary = result;
        _syncTicker();
        if (!published) sessionObserver?.onSummaryChanged(result);
        published = true;
        _status = EmployeeHomeStatus.loaded;
        notifyListeners();
      }
      _loadedFor = _loadKey(access);
      _loadedAt = _now();
      return;
    } catch (e, st) {
      if (!_requests.isCurrent(token) || silent) return;
      if (published) {
        developer.log(
          'Optional home summary details failed.',
          name: 'workaxis.employee_home',
          error: e,
          stackTrace: st,
        );
        return;
      }
      _errorMessage = userMessageFor(
        e,
        st,
        fallback: 'Could not load your home summary. Please try again.',
      );
      _status = EmployeeHomeStatus.error;
    }
    notifyListeners();
  }

  /// Dispatches an attendance action to the repository and updates summary.
  /// Returns whether it was recorded; on failure [actionErrorMessage] is set.
  Future<bool> recordAttendanceAction(
    AttendanceAction action, {
    EmployeeAttendancePolicy? policy,
    String? selfieLocalPath,
  }) async {
    final access = _access;
    if (_summary == null || access == null || _isActionProcessing) {
      return false;
    }
    return _runAction(
      () => repository.recordAttendanceAction(
        access: access,
        action: action,
        policy: policy,
        selfieLocalPath: selfieLocalPath,
      ),
      fallback: 'The attendance action could not be recorded. Try again.',
      action: action,
    );
  }

  /// Reads the current organization policy immediately before a punch. A null
  /// result means the policy could not be verified.
  Future<EmployeeAttendancePolicy?> checkAttendancePolicy({
    UserAccessContext? userAccess,
  }) async {
    if (userAccess != null) _access = userAccess;
    final access = _access;
    if (access == null) {
      _actionErrorMessage = 'Sign in again before recording attendance.';
      notifyListeners();
      return null;
    }

    final token = _policyRequests.next();
    _actionErrorMessage = null;
    try {
      final policy = await repository.getAttendancePolicy(access: access);
      if (!_policyRequests.isCurrent(token) || isDisposed) return null;
      return policy;
    } catch (e, st) {
      if (!_policyRequests.isCurrent(token) || isDisposed) return null;
      _actionErrorMessage = userMessageFor(
        e,
        st,
        fallback: 'Attendance settings could not be checked. Try again.',
      );
      return null;
    } finally {
      if (_policyRequests.isCurrent(token) && !isDisposed) notifyListeners();
    }
  }

  /// Triggers the next suggested attendance action based on current state.
  Future<bool> performNextAttendanceAction() async {
    final next = _summary?.currentStatus.nextAction;
    if (next == null) return false;
    return recordAttendanceAction(next);
  }

  /// Explicit check out action dispatch.
  Future<bool> performCheckOut() =>
      recordAttendanceAction(AttendanceAction.checkOut);

  /// Applies a simulated status. Only available when [simulator] is non-null
  /// (mock backend in debug builds); otherwise a no-op returning false.
  Future<bool> setSimulatedStatus(AttendanceStatus status) async {
    final sim = simulator;
    if (sim == null || _isActionProcessing) return false;
    return _runAction(
      () => sim.setSimulatedStatus(status),
      fallback: 'The simulated status could not be applied.',
    );
  }

  void clearActionError() {
    if (_actionErrorMessage != null) {
      _actionErrorMessage = null;
      notifyListeners();
    }
  }

  Future<bool> _runAction(
    Future<EmployeeHomeSummary> Function() perform, {
    required String fallback,
    AttendanceAction? action,
  }) async {
    final token = _actionRequests.next();
    _isActionProcessing = true;
    _processingAction = action;
    _actionErrorMessage = null;
    _actionHitSessionLimit = false;
    notifyListeners();

    try {
      final updated = await perform();
      if (!_actionRequests.isCurrent(token) || isDisposed) return false;
      _requests.invalidate();
      _summary = updated;
      _status = EmployeeHomeStatus.loaded;
      _errorMessage = null;
      _syncTicker();
      sessionObserver?.onSummaryChanged(updated);
      _isActionProcessing = false;
      _processingAction = null;
      notifyListeners();
      // If an early punch committed before optional details arrived, refresh
      // them in the background without blocking the punch confirmation.
      if (updated.monthlyDaysPresent == null &&
          _access != null &&
          repository is ProgressiveEmployeeHomeRepository) {
        unawaited(_loadSummary(access: _access!, silent: true));
      }
      return true;
    } catch (e, st) {
      if (!_actionRequests.isCurrent(token)) return false;
      _actionHitSessionLimit = e is SessionLimitExceededException;
      _actionErrorMessage = userMessageFor(e, st, fallback: fallback);
      _isActionProcessing = false;
      _processingAction = null;
      notifyListeners();
      return false;
    }
  }

  /// Re-renders once a second while a session is running, and stops as soon
  /// as the employee checks out.
  void _syncTicker() {
    final running = _summary?.session?.isRunning ?? false;
    if (running) {
      _ticker ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => _clockTick.value++,
      );
    } else {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  @override
  void dispose() {
    _requests.invalidate();
    _actionRequests.invalidate();
    _policyRequests.invalidate();
    _ticker?.cancel();
    _ticker = null;
    _clockTick.dispose();
    super.dispose();
  }

  @override
  void reset() {
    _requests.invalidate();
    _actionRequests.invalidate();
    _policyRequests.invalidate();
    _status = EmployeeHomeStatus.initial;
    _summary = null;
    _loadedFor = null;
    _loadedAt = null;
    _syncTicker();
    sessionObserver?.onSummaryChanged(null);
    _errorMessage = null;
    _actionErrorMessage = null;
    _isActionProcessing = false;
    _actionHitSessionLimit = false;
    _processingAction = null;
    _access = null;
    notifyListeners();
  }
}

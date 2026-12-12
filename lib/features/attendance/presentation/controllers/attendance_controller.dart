import 'package:flutter/material.dart';
import 'package:workaxis/core/errors/user_message.dart';
import 'package:workaxis/core/session/session_scoped.dart';
import 'package:workaxis/core/state/request_generation.dart';
import 'package:workaxis/core/state/safe_notifier.dart';
import 'package:workaxis/core/time/business_time.dart';
import 'package:workaxis/core/time/clock.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/attendance/domain/models/attendance_day_summary.dart';
import 'package:workaxis/features/attendance/domain/models/attendance_entry.dart';
import 'package:workaxis/features/attendance/domain/models/group_attendance_request.dart';
import 'package:workaxis/features/attendance/domain/repositories/attendance_repository.dart';

class AttendanceController extends ChangeNotifier
    with SafeNotifier
    implements SessionScoped {
  AttendanceController({required this.repository, Now now = systemNow})
    : _now = now,
      _selectedRange = _singleDayRange(BusinessTime.today(now));

  final AttendanceRepository repository;
  final Now _now;
  final RequestGeneration _requests = RequestGeneration();

  /// Bumped by [reset]; in-flight actions started before it must not touch
  /// the (now cleared) state.
  int _epoch = 0;
  String? _loadedScopeKey;
  List<AttendanceEntry> _entries = const [];
  DateTimeRange _selectedRange;
  bool _isLoading = false;
  bool _isLoadingRemaining = false;
  bool _isSaving = false;
  String? _errorMessage;
  String? _actionErrorMessage;

  List<AttendanceEntry> get entries => _entries;
  DateTimeRange get selectedRange => _selectedRange;
  DateTime get selectedDate => _selectedRange.start;

  static DateTimeRange _singleDayRange(DateTime day) {
    final normalized = DateTime(day.year, day.month, day.day);
    return DateTimeRange(start: normalized, end: normalized);
  }

  bool get isLoading => _isLoading;
  bool get isLoadingRemaining => _isLoadingRemaining;
  bool get isSaving => _isSaving;
  String? get errorMessage => _errorMessage;
  String? get actionErrorMessage => _actionErrorMessage;
  List<AttendanceEntry>? _cachedEntries;
  List<AttendanceDaySummary> _daySummaries = const [];
  int _needsReviewCount = 0;
  int _onTimeCount = 0;
  int _lateCount = 0;

  void _ensureCounts() {
    if (identical(_cachedEntries, _entries)) return;
    _cachedEntries = _entries;
    _daySummaries = List.unmodifiable(
      AttendanceDaySummary.fromEntries(_entries),
    );
    var review = 0;
    var onTime = 0;
    var late = 0;
    for (final s in _daySummaries) {
      if (s.needsReviewCount > 0) review++;
      if (s.status == AttendanceStatus.present) onTime++;
      if (s.status == AttendanceStatus.late) late++;
    }
    _needsReviewCount = review;
    _onTimeCount = onTime;
    _lateCount = late;
  }

  List<AttendanceDaySummary> get daySummaries {
    _ensureCounts();
    return _daySummaries;
  }

  int get needsReviewCount {
    _ensureCounts();
    return _needsReviewCount;
  }

  int get onTimeCount {
    _ensureCounts();
    return _onTimeCount;
  }

  int get lateCount {
    _ensureCounts();
    return _lateCount;
  }

  /// Today's business date according to the injected clock.
  DateTime get today => BusinessTime.today(_now);

  /// Yesterday's business date according to the injected clock.
  DateTime get yesterday => today.subtract(const Duration(days: 1));

  bool get isTodaySelected =>
      _sameDate(_selectedRange.start, today) &&
      _sameDate(_selectedRange.end, today);
  bool get isYesterdaySelected =>
      _sameDate(_selectedRange.start, yesterday) &&
      _sameDate(_selectedRange.end, yesterday);

  Future<void> loadAttendance({
    required UserAccessContext access,
    String? activeBranchId,
    DateTime? date,
    DateTimeRange? dateRange,
  }) async {
    final token = _requests.next();
    final scopeKey =
        '${access.user.id}|${access.organization?.id ?? ''}|${activeBranchId ?? ''}';
    final nextRange = dateRange != null
        ? DateTimeRange(
            start: DateTime(
              dateRange.start.year,
              dateRange.start.month,
              dateRange.start.day,
            ),
            end: DateTime(
              dateRange.end.year,
              dateRange.end.month,
              dateRange.end.day,
            ),
          )
        : (date != null ? _singleDayRange(date) : null);
    final dateChanged =
        nextRange != null &&
        (!_sameDate(_selectedRange.start, nextRange.start) ||
            !_sameDate(_selectedRange.end, nextRange.end));
    final scopeChanged = _loadedScopeKey != scopeKey;
    if (dateChanged || scopeChanged) {
      _entries = const [];
    }
    _loadedScopeKey = scopeKey;
    if (nextRange != null) _selectedRange = nextRange;
    _isLoading = true;
    _isLoadingRemaining = false;
    _errorMessage = null;
    notifyListeners();
    try {
      final source = repository;
      if (source is ProgressiveAttendanceRepository) {
        final all = <AttendanceEntry>[];
        await for (final page
            in (source as ProgressiveAttendanceRepository).loadAttendancePages(
              access: access,
              date: _selectedRange.start,
              endDate: _selectedRange.end,
              activeBranchId: activeBranchId,
            )) {
          if (!_requests.isCurrent(token)) return;
          all.addAll(page);
          if (_isLoading && page.isNotEmpty) {
            _entries = page;
            _isLoading = false;
            _isLoadingRemaining = true;
            notifyListeners();
          }
        }
        if (!_requests.isCurrent(token)) return;
        _entries = all
          ..sort(
            (a, b) => (a.checkInAt ?? a.workDate).compareTo(
              b.checkInAt ?? b.workDate,
            ),
          );
      } else {
        final result = await source.getAttendance(
          access: access,
          date: _selectedRange.start,
          endDate: _selectedRange.end,
          activeBranchId: activeBranchId,
        );
        if (!_requests.isCurrent(token)) return;
        _entries = result;
      }
    } catch (e, st) {
      if (!_requests.isCurrent(token)) return;
      _entries = const [];
      _errorMessage = userMessageFor(
        e,
        st,
        fallback: 'Could not load attendance. Try again.',
      );
    }
    _isLoading = false;
    _isLoadingRemaining = false;
    notifyListeners();
  }

  Future<bool> reviewException({
    required UserAccessContext access,
    required String entryId,
    required String activeBranchId,
    required AttendanceReviewDecision decision,
  }) async {
    final epoch = _epoch;
    _isSaving = true;
    _actionErrorMessage = null;
    notifyListeners();
    try {
      final updated = await repository.reviewException(
        access: access,
        entryId: entryId,
        activeBranchId: activeBranchId,
        decision: decision,
      );
      if (epoch != _epoch || isDisposed) return false;
      _entries = _entries
          .map((entry) => entry.id == updated.id ? updated : entry)
          .toList(growable: false);
      return true;
    } catch (e, st) {
      if (epoch != _epoch || isDisposed) return false;
      _actionErrorMessage = userMessageFor(
        e,
        st,
        fallback: 'This attendance item could not be reviewed.',
      );
      return false;
    } finally {
      if (epoch == _epoch && !isDisposed) {
        _isSaving = false;
        notifyListeners();
      }
    }
  }

  Future<bool> markGroupAttendance({
    required UserAccessContext access,
    required GroupAttendanceRequest request,
  }) async {
    final epoch = _epoch;
    _isSaving = true;
    _actionErrorMessage = null;
    notifyListeners();
    try {
      final updatedEntries = await repository.markGroupAttendance(
        access: access,
        request: request,
      );
      if (epoch != _epoch || isDisposed) return false;
      final workDay = DateTime(
        request.workDate.year,
        request.workDate.month,
        request.workDate.day,
      );
      if (!workDay.isBefore(_selectedRange.start) &&
          !workDay.isAfter(_selectedRange.end)) {
        final map = {for (final e in _entries) e.id: e};
        for (final e in updatedEntries) {
          map[e.id] = e;
        }
        _entries = map.values.toList()
          ..sort(
            (a, b) => (a.checkInAt ?? a.workDate).compareTo(
              b.checkInAt ?? b.workDate,
            ),
          );
      }
      return true;
    } catch (e, st) {
      if (epoch != _epoch || isDisposed) return false;
      _actionErrorMessage = userMessageFor(
        e,
        st,
        fallback: 'Could not record group attendance. Try again.',
      );
      return false;
    } finally {
      if (epoch == _epoch && !isDisposed) {
        _isSaving = false;
        notifyListeners();
      }
    }
  }

  void clearActionError() {
    if (_actionErrorMessage != null) {
      _actionErrorMessage = null;
      notifyListeners();
    }
  }

  @override
  void reset() {
    _epoch++;
    _loadedScopeKey = null;
    _requests.invalidate();
    _entries = const [];
    _selectedRange = _singleDayRange(BusinessTime.today(_now));
    _isLoading = false;
    _isLoadingRemaining = false;
    _isSaving = false;
    _errorMessage = null;
    _actionErrorMessage = null;
    notifyListeners();
  }

  bool _sameDate(DateTime left, DateTime right) =>
      left.year == right.year &&
      left.month == right.month &&
      left.day == right.day;
}

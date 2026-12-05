import 'package:flutter/foundation.dart';
import 'package:workaxis/core/errors/user_message.dart';
import 'package:workaxis/core/pagination/page_result.dart';
import 'package:workaxis/core/session/session_scoped.dart';
import 'package:workaxis/core/state/request_generation.dart';
import 'package:workaxis/core/state/safe_notifier.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request_draft.dart';
import 'package:workaxis/features/overtime/domain/repositories/overtime_repository.dart';

/// Server-paged overtime requests for the signed-in person: an employee's own,
/// a Branch Manager's active branch, or an Organization Admin's organization.
/// Reset on sign-out and when the active branch changes.
class OvertimeController extends ChangeNotifier
    with SafeNotifier
    implements SessionScoped {
  OvertimeController({
    required this.repository,
    this.pageSize = defaultPageSize,
  });

  final OvertimeRepository repository;
  final int pageSize;

  final RequestGeneration _requests = RequestGeneration();

  /// Bumped by [reset]; saves started before it must not touch state.
  int _epoch = 0;
  bool _isLoading = false;
  bool _isLoadingMore = false;
  bool _isSaving = false;
  String? _errorMessage;
  String? _actionErrorMessage;
  List<OvertimeRequest> _items = const [];
  int _total = 0;
  OvertimeRequestStatus? _statusFilter;

  bool get isLoading => _isLoading;
  bool get isLoadingMore => _isLoadingMore;
  bool get isSaving => _isSaving;
  String? get errorMessage => _errorMessage;
  String? get actionErrorMessage => _actionErrorMessage;
  List<OvertimeRequest> get items => _items;
  int get totalCount => _total;
  bool get hasMore => _items.length < _total;
  OvertimeRequestStatus? get statusFilter => _statusFilter;

  /// Loads the first page.
  Future<void> load({
    required UserAccessContext access,
    String? activeBranchId,
  }) async {
    final token = _requests.next();
    _isLoading = true;
    _isLoadingMore = false;
    _errorMessage = null;
    notifyListeners();
    try {
      final page = await _fetch(access, activeBranchId, offset: 0);
      if (!_requests.isCurrent(token)) return;
      _items = List.unmodifiable(page.items);
      _total = page.total;
    } catch (error, stackTrace) {
      if (!_requests.isCurrent(token)) return;
      _errorMessage = userMessageFor(
        error,
        stackTrace,
        fallback: 'Overtime requests could not be loaded. Please try again.',
      );
    }
    _isLoading = false;
    notifyListeners();
  }

  /// Shows only requests in [status] (all when null) and reloads.
  Future<void> setStatusFilter({
    required UserAccessContext access,
    String? activeBranchId,
    OvertimeRequestStatus? status,
  }) {
    _statusFilter = status;
    return load(access: access, activeBranchId: activeBranchId);
  }

  /// Appends the next page when more requests exist.
  Future<void> loadMore({
    required UserAccessContext access,
    String? activeBranchId,
  }) async {
    if (_isLoading || _isLoadingMore || !hasMore) return;
    final token = _requests.next();
    _isLoadingMore = true;
    _actionErrorMessage = null;
    notifyListeners();
    try {
      final page = await _fetch(access, activeBranchId, offset: _items.length);
      if (!_requests.isCurrent(token)) return;
      final loaded = {for (final item in _items) item.id};
      _items = List.unmodifiable([
        ..._items,
        ...page.items.where((item) => !loaded.contains(item.id)),
      ]);
      _total = page.total;
    } catch (error, stackTrace) {
      if (!_requests.isCurrent(token)) return;
      _actionErrorMessage = userMessageFor(
        error,
        stackTrace,
        fallback: 'More requests could not be loaded. Please try again.',
      );
    }
    _isLoadingMore = false;
    notifyListeners();
  }

  /// Creates a request; true when the server saved it.
  Future<bool> createRequest({
    required UserAccessContext access,
    String? activeBranchId,
    required OvertimeRequestDraft draft,
  }) => _save(
    () => repository.createRequest(
      access: access,
      activeBranchId: activeBranchId,
      draft: draft,
    ),
    onSaved: _applyCreated,
    fallback: 'The overtime request could not be sent.',
  );

  Future<bool> respond({
    required UserAccessContext access,
    String? activeBranchId,
    required OvertimeRequest request,
    required OvertimeResponse response,
    String? note,
  }) => _save(
    () => repository.respond(
      access: access,
      activeBranchId: activeBranchId,
      requestId: request.id,
      response: response,
      note: note,
    ),
    onSaved: _applyChanged,
    fallback: 'Your answer could not be saved. Please try again.',
  );

  Future<bool> cancel({
    required UserAccessContext access,
    String? activeBranchId,
    required OvertimeRequest request,
  }) => _save(
    () => repository.cancel(
      access: access,
      activeBranchId: activeBranchId,
      requestId: request.id,
    ),
    onSaved: _applyChanged,
    fallback: 'The request could not be cancelled. Please try again.',
  );

  void clearActionError() {
    if (_actionErrorMessage == null) return;
    _actionErrorMessage = null;
    notifyListeners();
  }

  @override
  void reset() {
    _epoch++;
    _requests.invalidate();
    _isLoading = false;
    _isLoadingMore = false;
    _isSaving = false;
    _errorMessage = null;
    _actionErrorMessage = null;
    _items = const [];
    _total = 0;
    _statusFilter = null;
    notifyListeners();
  }

  Future<PageResult<OvertimeRequest>> _fetch(
    UserAccessContext access,
    String? activeBranchId, {
    required int offset,
  }) => repository.getRequestsPage(
    access: access,
    activeBranchId: activeBranchId,
    status: _statusFilter,
    offset: offset,
    limit: pageSize,
  );

  Future<bool> _save(
    Future<OvertimeRequest> Function() action, {
    required ValueChanged<OvertimeRequest> onSaved,
    required String fallback,
  }) async {
    final epoch = _epoch;
    _isSaving = true;
    _actionErrorMessage = null;
    notifyListeners();
    try {
      final result = await action();
      if (epoch != _epoch || isDisposed) return false;
      onSaved(result);
      return true;
    } catch (error, stackTrace) {
      if (epoch != _epoch || isDisposed) return false;
      _actionErrorMessage = userMessageFor(
        error,
        stackTrace,
        fallback: fallback,
      );
      return false;
    } finally {
      if (epoch == _epoch && !isDisposed) {
        _isSaving = false;
        notifyListeners();
      }
    }
  }

  bool _matchesFilter(OvertimeRequest request) =>
      _statusFilter == null || request.status == _statusFilter;

  /// A new request is pending, so it joins the list at the top when the
  /// filter shows pending (or everything).
  void _applyCreated(OvertimeRequest request) {
    if (!_matchesFilter(request)) return;
    _items = List.unmodifiable([request, ..._items]);
    _total += 1;
  }

  /// Updates [saved] in place, or drops it when it no longer matches the
  /// status filter.
  void _applyChanged(OvertimeRequest saved) {
    if (!_items.any((item) => item.id == saved.id)) return;
    if (_matchesFilter(saved)) {
      _items = List.unmodifiable([
        for (final item in _items) item.id == saved.id ? saved : item,
      ]);
      return;
    }
    _items = List.unmodifiable([
      for (final item in _items)
        if (item.id != saved.id) item,
    ]);
    if (_total > 0) _total -= 1;
  }
}

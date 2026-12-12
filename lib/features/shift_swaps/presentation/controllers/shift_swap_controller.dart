import 'package:flutter/foundation.dart';
import 'package:workaxis/core/errors/user_message.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/shift_swaps/domain/models/shift_swap_request.dart';
import 'package:workaxis/features/shift_swaps/domain/repositories/shift_swap_repository.dart';

class ShiftSwapController extends ChangeNotifier {
  ShiftSwapController({required this.repository});

  final ShiftSwapRepository repository;

  static const int _pageSize = 25;

  final List<ShiftSwapRequest> _requests = [];
  bool _isLoading = false;
  bool _isLoadingMore = false;
  bool _isSubmitting = false;
  bool _hasMore = false;
  int _total = 0;
  bool _allowShiftSwaps = false;
  bool _requireManagerApproval = true;
  ShiftSwapStatus? _statusFilter;
  String? _errorMessage;

  List<ShiftSwapRequest> get requests => List.unmodifiable(_requests);
  bool get isLoading => _isLoading;
  bool get isLoadingMore => _isLoadingMore;
  bool get isSubmitting => _isSubmitting;
  bool get hasMore => _hasMore;
  int get total => _total;
  bool get allowShiftSwaps => _allowShiftSwaps;
  bool get requireManagerApproval => _requireManagerApproval;
  ShiftSwapStatus? get statusFilter => _statusFilter;
  String? get errorMessage => _errorMessage;

  Future<void> load({
    required UserAccessContext access,
    ShiftSwapStatus? statusFilter,
  }) async {
    _statusFilter = statusFilter;
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final result = await repository.list(
        access: access,
        status: _statusFilter,
        limit: _pageSize,
        offset: 0,
      );
      _requests
        ..clear()
        ..addAll(result.page.items);
      _total = result.page.total;
      _hasMore = result.page.hasMore;
      _allowShiftSwaps = result.allowShiftSwaps;
      _requireManagerApproval = result.requireManagerApproval;
    } catch (e, st) {
      _errorMessage = userMessageFor(
        e,
        st,
        fallback: 'Could not load shift swap requests.',
      );
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> loadMore({required UserAccessContext access}) async {
    if (_isLoading || _isLoadingMore || !_hasMore) return;
    _isLoadingMore = true;
    notifyListeners();
    try {
      final result = await repository.list(
        access: access,
        status: _statusFilter,
        limit: _pageSize,
        offset: _requests.length,
      );
      _requests.addAll(result.page.items);
      _total = result.page.total;
      _hasMore = result.page.hasMore;
      _allowShiftSwaps = result.allowShiftSwaps;
      _requireManagerApproval = result.requireManagerApproval;
    } catch (e, st) {
      _errorMessage = userMessageFor(
        e,
        st,
        fallback: 'Could not load more shift swap requests.',
      );
    } finally {
      _isLoadingMore = false;
      notifyListeners();
    }
  }

  Future<List<ShiftSwapPeer>> loadPeers({
    required UserAccessContext access,
    required String workDate,
  }) => repository.listPeers(access: access, workDate: workDate);

  Future<ShiftSwapRequest?> create({
    required UserAccessContext access,
    required String workDate,
    required String peerMemberId,
    required String reason,
  }) => _mutate(() async {
    final created = await repository.create(
      access: access,
      workDate: workDate,
      peerMemberId: peerMemberId,
      reason: reason,
    );
    _requests.insert(0, created);
    _total += 1;
    return created;
  });

  Future<ShiftSwapRequest?> respondByPeer({
    required UserAccessContext access,
    required String requestId,
    required bool accept,
    String? note,
  }) => _mutate(() async {
    final updated = await repository.respondByPeer(
      access: access,
      requestId: requestId,
      accept: accept,
      note: note,
    );
    _replace(updated);
    return updated;
  });

  Future<ShiftSwapRequest?> reviewByManager({
    required UserAccessContext access,
    required String requestId,
    required bool approve,
    String? note,
  }) => _mutate(() async {
    final updated = await repository.reviewByManager(
      access: access,
      requestId: requestId,
      approve: approve,
      note: note,
    );
    _replace(updated);
    return updated;
  });

  Future<ShiftSwapRequest?> cancel({
    required UserAccessContext access,
    required String requestId,
  }) => _mutate(() async {
    final updated = await repository.cancel(
      access: access,
      requestId: requestId,
    );
    _replace(updated);
    return updated;
  });

  Future<ShiftSwapRequest?> _mutate(
    Future<ShiftSwapRequest> Function() action,
  ) async {
    _isSubmitting = true;
    _errorMessage = null;
    notifyListeners();
    try {
      return await action();
    } catch (e, st) {
      _errorMessage = userMessageFor(
        e,
        st,
        fallback: 'Could not update the shift swap request.',
      );
      return null;
    } finally {
      _isSubmitting = false;
      notifyListeners();
    }
  }

  void _replace(ShiftSwapRequest updated) {
    final index = _requests.indexWhere((e) => e.id == updated.id);
    if (index >= 0) {
      _requests[index] = updated;
    } else {
      _requests.insert(0, updated);
    }
  }

  void clear() {
    _requests.clear();
    _isLoading = false;
    _isLoadingMore = false;
    _isSubmitting = false;
    _hasMore = false;
    _total = 0;
    _statusFilter = null;
    _errorMessage = null;
    notifyListeners();
  }
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:workaxis/core/session/session_scoped.dart';
import 'package:workaxis/core/state/safe_notifier.dart';
import 'package:workaxis/features/access/data/active_branch_storage.dart';
import 'package:workaxis/features/access/domain/models/active_branch_context.dart';
import 'package:workaxis/features/access/domain/models/branch_summary.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';

/// Application-level controller managing the currently selected active branch context.
///
/// Prevents downstream features from inventing their own branch-selection state.
class BranchContextController extends ChangeNotifier
    with SafeNotifier
    implements SessionScoped {
  BranchContextController({ActiveBranchStorage? storage})
    : _storage = storage ?? const SharedPreferencesActiveBranchStorage();

  final ActiveBranchStorage _storage;
  String? _userId;
  ActiveBranchContext? _activeBranch;
  List<BranchSummary> _assignedBranches = const [];

  ActiveBranchContext? get activeBranch => _activeBranch;
  bool get hasActiveBranch => _activeBranch != null;
  List<BranchSummary> get assignedBranches => _assignedBranches;

  /// Initializes branch context from the resolved access context.
  void initFromAccessContext(UserAccessContext context) {
    _userId = context.user.id;
    _assignedBranches = context.assignedBranches;
    if (_activeBranch != null) {
      final matching = _assignedBranches.where(
        (b) => b.id == _activeBranch!.branchId && b.isActive,
      );
      if (matching.isNotEmpty) {
        _activeBranch = ActiveBranchContext.fromBranch(matching.first);
      } else {
        _activeBranch = context.activeBranch;
      }
    } else {
      _activeBranch = context.activeBranch;
    }
    notifyListeners();
  }

  /// Initializes branch context and restores a previously selected branch from
  /// persistent storage when the user has multiple assigned branches.
  Future<void> restoreForAccessContext(UserAccessContext context) async {
    initFromAccessContext(context);
    if (_activeBranch != null || context.activeAssignedBranches.isEmpty) {
      return;
    }
    final savedBranchId = await _storage.read(context.user.id);
    if (savedBranchId == null || _activeBranch != null) return;
    final match = context.activeAssignedBranches
        .where((b) => b.id == savedBranchId)
        .firstOrNull;
    if (match == null) return;
    _activeBranch = ActiveBranchContext.fromBranch(match);
    notifyListeners();
  }

  /// Sets the active branch for branch-scoped operations.
  ///
  /// Returns `false` if the branch is not active or not in the user's assigned set.
  bool selectBranch(BranchSummary branch) {
    if (!branch.isActive) {
      return false;
    }
    final isAssigned = _assignedBranches.any((b) => b.id == branch.id);
    if (!isAssigned) {
      return false;
    }

    _activeBranch = ActiveBranchContext.fromBranch(branch);
    final userId = _userId;
    if (userId != null) {
      unawaited(_storage.write(userId, branch.id));
    }
    notifyListeners();
    return true;
  }

  /// Clears active branch context (upon branch switch or sign out).
  void clear() {
    final userId = _userId;
    _userId = null;
    _activeBranch = null;
    _assignedBranches = const [];
    if (userId != null) {
      unawaited(_storage.clear(userId));
    }
    notifyListeners();
  }

  @override
  void reset() => clear();
}

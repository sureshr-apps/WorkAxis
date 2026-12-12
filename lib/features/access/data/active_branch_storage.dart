import 'package:shared_preferences/shared_preferences.dart';

/// Persists the user's last selected branch ID across app restarts.
abstract interface class ActiveBranchStorage {
  Future<String?> read(String userId);

  Future<void> write(String userId, String branchId);

  Future<void> clear(String userId);
}

class SharedPreferencesActiveBranchStorage implements ActiveBranchStorage {
  const SharedPreferencesActiveBranchStorage();

  static String _key(String userId) => 'active_branch_$userId';

  @override
  Future<String?> read(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getString(_key(userId));
      return value == null || value.isEmpty ? null : value;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String userId, String branchId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key(userId), branchId);
    } catch (_) {
      // No-op when platform/binding preferences storage is unavailable.
    }
  }

  @override
  Future<void> clear(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key(userId));
    } catch (_) {
      // No-op when platform/binding preferences storage is unavailable.
    }
  }
}

class MemoryActiveBranchStorage implements ActiveBranchStorage {
  final Map<String, String> _values = {};

  @override
  Future<String?> read(String userId) async => _values[userId];

  @override
  Future<void> write(String userId, String branchId) async {
    _values[userId] = branchId;
  }

  @override
  Future<void> clear(String userId) async {
    _values.remove(userId);
  }
}

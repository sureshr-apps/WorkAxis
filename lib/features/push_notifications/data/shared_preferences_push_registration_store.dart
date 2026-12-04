import 'package:shared_preferences/shared_preferences.dart';
import 'package:workaxis/features/push_notifications/domain/models/push_registration.dart';
import 'package:workaxis/features/push_notifications/domain/ports/push_registration_store.dart';

/// [PushRegistrationStore] on `shared_preferences`. The push token identifies
/// a device and cannot be used to sign in.
class SharedPreferencesPushRegistrationStore implements PushRegistrationStore {
  const SharedPreferencesPushRegistrationStore();

  static const String _tokenKey = 'push.registration.token';
  static const String _userKey = 'push.registration.user';
  static const String _atKey = 'push.registration.at';

  @override
  Future<PushRegistration?> read() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_tokenKey);
    final userId = prefs.getString(_userKey);
    final at = DateTime.tryParse(prefs.getString(_atKey) ?? '');
    if (token == null || userId == null || at == null) return null;
    return PushRegistration(token: token, userId: userId, registeredAt: at);
  }

  @override
  Future<void> write(PushRegistration registration) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, registration.token);
    await prefs.setString(_userKey, registration.userId);
    await prefs.setString(
      _atKey,
      registration.registeredAt.toUtc().toIso8601String(),
    );
  }

  @override
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
    await prefs.remove(_userKey);
    await prefs.remove(_atKey);
  }
}

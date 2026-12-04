import 'package:workaxis/app/routing/role_destinations.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';

/// Decides where a tapped notification may take the signed-in user.
///
/// The route comes from a push payload, so it is untrusted: only a plain
/// in-app path inside the user's own role area is followed; anything else
/// opens the user's workspace home.
abstract final class PushRouteValidator {
  static String resolve(String? route, UserRole role) {
    final home = defaultRouteForRole(role);
    final area = _areaFor(role);
    if (route == null || area == null) return home;
    final path = route.trim();
    if (!_isPlainPath(path)) return home;
    final segments = path.substring(1).split('/');
    if (segments.first != area) return home;
    if (segments.any((s) => s == '..' || s == '.')) return home;
    return path;
  }

  /// `/x/y` with no scheme, host, query, fragment, backslash or control
  /// characters.
  static bool _isPlainPath(String path) {
    if (!path.startsWith('/') || path.startsWith('//')) return false;
    if (path.contains('..') || path.contains(r'\')) return false;
    if (path.contains('?') ||
        path.contains('#') ||
        path.contains(':') ||
        path.contains('%')) {
      return false;
    }
    return !path.codeUnits.any((c) => c < 0x20 || c == 0x7f);
  }

  static String? _areaFor(UserRole role) => switch (role) {
    UserRole.employee => 'employee',
    UserRole.branchManager => 'branch-manager',
    UserRole.orgAdmin => 'organization',
    UserRole.platformOwner || UserRole.platformAdmin => null,
  };
}

import 'dart:async';
import 'dart:developer' as developer;

import 'package:workaxis/core/time/clock.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/push_notifications/data/push_notification_services.dart';
import 'package:workaxis/features/push_notifications/domain/models/push_message.dart';
import 'package:workaxis/features/push_notifications/domain/models/push_registration.dart';
import 'package:workaxis/features/push_notifications/domain/services/push_route_validator.dart';

/// Opens [route], an app path already checked by [PushRouteValidator].
typedef PushNavigator = void Function(String route);

/// Connects the signed-in customer's phone to push notifications: keeps the
/// device token registered with the server, shows messages that arrive while
/// the app is open and opens the right screen when a notification is tapped.
///
/// Push only prompts the user; the in-app lists remain the record, so every
/// failure here is logged and otherwise ignored. Does nothing where the
/// services are not [PushNotificationServices.isSupported].
class PushNotificationsController {
  PushNotificationsController({
    required this._services,
    required this._navigate,
    Now? now,
    this.reregisterAfter = const Duration(hours: 24),
  }) : _now = now ?? systemNow;

  /// An unchanged registration is sent again after this long, so the server
  /// keeps a recent "last seen" for the device.
  final Duration reregisterAfter;

  final PushNotificationServices _services;
  final PushNavigator _navigate;
  final Now _now;

  final List<StreamSubscription<Object?>> _subscriptions = [];
  Future<void> _work = Future.value();
  bool _started = false;
  bool _disposed = false;

  String? _userId;
  UserRole? _role;

  /// A route tapped before a customer was signed in and resolved.
  String? _pendingRoute;
  bool _hasPendingTap = false;

  /// Sets up the channel, the listeners and the cold-start notification.
  /// Safe to call more than once.
  Future<void> start() async {
    if (!_services.isSupported || _started) return;
    _started = true;
    final messaging = _services.messaging;
    final display = _services.display;
    _subscriptions
      ..add(messaging.onTokenRefresh.listen(_onTokenRefresh))
      ..add(messaging.onForegroundMessage.listen(_onForegroundMessage))
      ..add(
        messaging.onOpenedFromBackground.listen(
          (message) => _onTap(message.route),
        ),
      )
      ..add(display.taps.listen(_onTap));
    await _guarded('Could not prepare push notifications.', () async {
      await Future.wait([display.prepare(), messaging.prepare()]);
      final initial = await messaging.getInitialMessage();
      if (initial != null) _onTap(initial.route);
    });
  }

  /// Follows the resolved access context (null once access is cleared).
  void onAccessChanged(UserAccessContext? context) {
    if (!_services.isSupported || _disposed) return;
    final user = context?.user;
    if (user == null || !user.role.isCustomerLevel) {
      _userId = null;
      _role = null;
      return;
    }
    if (_userId == user.id && _role == user.role) return;
    _userId = user.id;
    _role = user.role;
    _openPendingRoute();
    final userId = user.id;
    _chain(() => _registerThisDevice(userId));
  }

  /// Unregisters this phone for the departing user. Call before the session
  /// is torn down (the server call needs the user still signed in); a failure
  /// is logged and never stops the sign-out.
  Future<void> beforeSignOut() async {
    final hadUser = _userId != null;
    _userId = null;
    _role = null;
    _pendingRoute = null;
    _hasPendingTap = false;
    if (!_services.isSupported || !hadUser) return;
    // Wait for any in-flight registration work before unregistering/clearing.
    await _work.catchError((_) {});
    await _guarded('Could not unregister this device for push.', () async {
      final stored = await _services.store.read();
      final token = stored?.token ?? await _services.messaging.getToken();
      try {
        if (token != null) await _services.registry.unregister(token);
      } finally {
        await _services.store.clear();
      }
    });
  }

  /// Completes when the registration work requested so far is done. For tests.
  Future<void> get idle => _work;

  void dispose() {
    _disposed = true;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
  }

  Future<void> _registerThisDevice(String userId) async {
    if (!await _services.messaging.requestPermission()) return;
    final token = await _services.messaging.getToken();
    if (token == null) return;
    await _register(token, userId);
  }

  void _onTokenRefresh(String token) {
    _chain(() async {
      final userId = _userId;
      if (userId != null) await _register(token, userId);
    });
  }

  Future<void> _register(String token, String userId) async {
    final stored = await _services.store.read();
    final unchanged =
        stored != null &&
        stored.token == token &&
        stored.userId == userId &&
        _now().difference(stored.registeredAt) < reregisterAfter;
    if (unchanged) return;
    if (_userId != userId || _disposed) return;
    await _services.registry.register(token);
    if (_userId != userId || _disposed) return;
    await _services.store.write(
      PushRegistration(token: token, userId: userId, registeredAt: _now()),
    );
  }

  void _onForegroundMessage(PushMessage message) {
    unawaited(
      _guarded(
        'Could not show a push notification.',
        () => _services.display.show(message),
      ),
    );
  }

  void _onTap(String? route) {
    final role = _role;
    if (role == null) {
      // Not signed in (or access not resolved yet): open it once it is.
      _pendingRoute = route;
      _hasPendingTap = true;
      return;
    }
    _navigate(PushRouteValidator.resolve(route, role));
  }

  void _openPendingRoute() {
    final role = _role;
    if (!_hasPendingTap || role == null) return;
    final route = _pendingRoute;
    _pendingRoute = null;
    _hasPendingTap = false;
    _navigate(PushRouteValidator.resolve(route, role));
  }

  void _chain(Future<void> Function() job) {
    _work = _work.then(
      (_) => _guarded('Could not update push registration.', job),
    );
  }

  /// Runs [job], logging (never throwing) a failure. Nothing sensitive (token,
  /// message text) is logged.
  Future<void> _guarded(String description, Future<void> Function() job) async {
    try {
      await job();
    } catch (error, stackTrace) {
      developer.log(
        description,
        name: 'workaxis.push',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}

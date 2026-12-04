import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/push_notifications/domain/models/push_message.dart';
import 'package:workaxis/features/push_notifications/presentation/controllers/push_notifications_controller.dart';

import '../../helpers/session_fakes.dart';
import 'push_fakes.dart';

void main() {
  late PushFixture f;
  late List<String> navigated;
  late DateTime clock;
  late PushNotificationsController controller;

  UserAccessContext access(UserRole role, {String id = 'user-1'}) =>
      UserAccessContext(user: testUser(role, id: id));

  PushNotificationsController controllerAt(Duration later) {
    final created = PushNotificationsController(
      services: f.services,
      navigate: navigated.add,
      now: () => clock.add(later),
    );
    addTearDown(created.dispose);
    return created;
  }

  setUp(() {
    f = PushFixture();
    navigated = [];
    clock = DateTime.utc(2026, 1, 1, 9);
    controller = controllerAt(Duration.zero);
  });

  Future<void> signIn(
    UserRole role, {
    String id = 'user-1',
    PushNotificationsController? using,
  }) async {
    final target = using ?? controller;
    target.onAccessChanged(access(role, id: id));
    await target.idle;
  }

  group('registration', () {
    for (final role in [
      UserRole.employee,
      UserRole.branchManager,
      UserRole.orgAdmin,
    ]) {
      test('registers the token after sign-in as ${role.name}', () async {
        await controller.start();
        await signIn(role);
        expect(f.registry.registered, ['token-1']);
        expect((await f.store.read())?.userId, 'user-1');
      });
    }

    for (final role in [UserRole.platformOwner, UserRole.platformAdmin]) {
      test('does not register for ${role.name}', () async {
        await controller.start();
        await signIn(role);
        expect(f.messaging.permissionRequests, 0);
        expect(f.registry.registered, isEmpty);
      });
    }

    test('prepares the channel and background handling at start', () async {
      await controller.start();
      expect(f.display.prepared, isTrue);
      expect(f.messaging.prepared, isTrue);
    });

    test('does nothing when access is cleared', () async {
      await controller.start();
      controller.onAccessChanged(null);
      await controller.idle;
      expect(f.registry.registered, isEmpty);
    });

    test('a token refresh registers the new token', () async {
      await controller.start();
      await signIn(UserRole.employee);
      f.messaging.tokenRefresh.add('token-2');
      await pumpEventQueue();
      await controller.idle;
      expect(f.registry.registered, ['token-1', 'token-2']);
    });

    test('a token refresh before sign-in registers nothing', () async {
      await controller.start();
      f.messaging.tokenRefresh.add('token-2');
      await pumpEventQueue();
      await controller.idle;
      expect(f.registry.registered, isEmpty);
    });

    test('same token and user within a day is not sent again', () async {
      await controller.start();
      await signIn(UserRole.employee);
      // A later app start with the same stored registration.
      final later = controllerAt(const Duration(hours: 23));
      await signIn(UserRole.employee, using: later);
      expect(f.registry.registered, ['token-1']);
    });

    test('same token and user after a day is sent again', () async {
      await controller.start();
      await signIn(UserRole.employee);
      final later = controllerAt(const Duration(hours: 25));
      await signIn(UserRole.employee, using: later);
      expect(f.registry.registered, ['token-1', 'token-1']);
    });

    test('repeated access refreshes for one user register once', () async {
      await controller.start();
      await signIn(UserRole.employee);
      await signIn(UserRole.employee);
      expect(f.registry.registered, ['token-1']);
      expect(f.messaging.permissionRequests, 1);
    });

    test('a different user on the same phone registers again', () async {
      await controller.start();
      await signIn(UserRole.employee);
      controller.onAccessChanged(null);
      await signIn(UserRole.branchManager, id: 'user-2');
      expect(f.registry.registered, ['token-1', 'token-1']);
      expect((await f.store.read())?.userId, 'user-2');
    });

    test('a failed registration is not remembered and can retry', () async {
      await controller.start();
      f.registry.failRegister = true;
      await signIn(UserRole.employee);
      expect(await f.store.read(), isNull);
      f.registry.failRegister = false;
      controller.onAccessChanged(null);
      await signIn(UserRole.employee);
      expect(f.registry.registered, ['token-1']);
    });

    test('permission denied: no registration and no crash', () async {
      await controller.start();
      f.messaging.permissionGranted = false;
      await signIn(UserRole.employee);
      expect(f.registry.registered, isEmpty);
      expect(await f.store.read(), isNull);
    });

    test('no token available: nothing registered', () async {
      await controller.start();
      f.messaging.token = null;
      await signIn(UserRole.employee);
      expect(f.registry.registered, isEmpty);
    });
  });

  group('sign-out', () {
    test('unregisters the stored token and forgets it', () async {
      await controller.start();
      await signIn(UserRole.employee);
      await controller.beforeSignOut();
      expect(f.registry.unregistered, ['token-1']);
      expect(await f.store.read(), isNull);
    });

    test('survives a server failure and still forgets the token', () async {
      await controller.start();
      await signIn(UserRole.employee);
      f.registry.failUnregister = true;
      await controller.beforeSignOut();
      expect(await f.store.read(), isNull);
    });

    test('does nothing when nobody was registered', () async {
      await controller.start();
      await controller.beforeSignOut();
      expect(f.registry.unregistered, isEmpty);
    });

    test('a token refresh after sign-out registers nothing', () async {
      await controller.start();
      await signIn(UserRole.employee);
      await controller.beforeSignOut();
      f.messaging.tokenRefresh.add('token-2');
      await pumpEventQueue();
      await controller.idle;
      expect(f.registry.registered, ['token-1']);
    });
  });

  group('foreground messages', () {
    test('show a local notification carrying the route', () async {
      await controller.start();
      f.messaging.foreground.add(
        const PushMessage(
          title: 'Leave approved',
          body: 'Your leave was approved.',
          type: 'leave',
          route: '/employee/leaves',
        ),
      );
      await pumpEventQueue();
      expect(f.display.shown, hasLength(1));
      expect(f.display.shown.single.title, 'Leave approved');
      expect(f.display.shown.single.route, '/employee/leaves');
    });
  });

  group('taps', () {
    const message = PushMessage(
      title: 't',
      body: 'b',
      route: '/employee/leaves',
    );

    test('background tap opens the validated route', () async {
      await controller.start();
      await signIn(UserRole.employee);
      f.messaging.opened.add(message);
      await pumpEventQueue();
      expect(navigated, ['/employee/leaves']);
    });

    test('a foreground notification tap opens its route', () async {
      await controller.start();
      await signIn(UserRole.employee);
      f.display.tapStream.add('/employee/returns');
      await pumpEventQueue();
      expect(navigated, ['/employee/returns']);
    });

    test('cold start tap waits for sign-in and then opens', () async {
      f.messaging.initialMessage = message;
      await controller.start();
      expect(navigated, isEmpty);
      await signIn(UserRole.employee);
      expect(navigated, ['/employee/leaves']);
    });

    test('a pending route is opened once only', () async {
      f.messaging.initialMessage = message;
      await controller.start();
      await signIn(UserRole.employee);
      controller.onAccessChanged(null);
      await signIn(UserRole.employee, id: 'user-2');
      expect(navigated, ['/employee/leaves']);
    });

    test('a pending route of another role area opens home', () async {
      f.messaging.initialMessage = message;
      await controller.start();
      await signIn(UserRole.orgAdmin);
      expect(navigated, ['/organization']);
    });

    test('a pending route is dropped by a sign-out before access', () async {
      f.messaging.initialMessage = message;
      await controller.start();
      await controller.beforeSignOut();
      await signIn(UserRole.employee);
      expect(navigated, isEmpty);
    });

    test('an unsafe route opens home', () async {
      await controller.start();
      await signIn(UserRole.employee);
      f.display.tapStream.add('/platform/users');
      await pumpEventQueue();
      expect(navigated, ['/employee']);
    });

    test('a tap without a route opens home', () async {
      await controller.start();
      await signIn(UserRole.branchManager);
      f.messaging.opened.add(const PushMessage(title: 't', body: 'b'));
      await pumpEventQueue();
      expect(navigated, ['/branch-manager']);
    });

    test('platform users are never navigated by a tap', () async {
      await controller.start();
      await signIn(UserRole.platformOwner);
      f.display.tapStream.add('/employee');
      await pumpEventQueue();
      expect(navigated, isEmpty);
    });
  });

  test('unsupported services do nothing', () async {
    final disabled = PushFixture(isSupported: false);
    final unsupported = PushNotificationsController(
      services: disabled.services,
      navigate: navigated.add,
    );
    addTearDown(unsupported.dispose);
    await unsupported.start();
    unsupported.onAccessChanged(access(UserRole.employee));
    await unsupported.idle;
    disabled.messaging.foreground.add(const PushMessage(title: 't', body: 'b'));
    await pumpEventQueue();
    expect(disabled.registry.registered, isEmpty);
    expect(disabled.display.shown, isEmpty);
    expect(disabled.display.prepared, isFalse);
  });
}

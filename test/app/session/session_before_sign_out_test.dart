import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/app/session/session_controller.dart';
import 'package:workaxis/features/access/presentation/controllers/access_controller.dart';
import 'package:workaxis/features/access/presentation/controllers/branch_context_controller.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/authentication/presentation/controllers/auth_controller.dart';

import '../../helpers/session_fakes.dart';

void main() {
  late FakeAuthRepository authRepo;
  late AuthController auth;
  late AccessController access;
  late BranchContextController branch;

  setUp(() {
    authRepo = FakeAuthRepository(testUser(UserRole.employee));
    branch = BranchContextController();
    access = AccessController(
      accessRepository: FakeAccessRepository(
        (u) => branchManagerContext(u, []),
      ),
    );
    auth = AuthController(authRepository: authRepo);
  });

  tearDown(() {
    auth.dispose();
    access.dispose();
    branch.dispose();
  });

  SessionController build(Future<void> Function() hook) => SessionController(
    auth: auth,
    access: access,
    branch: branch,
    sessionScoped: const [],
    beforeSignOut: hook,
  );

  test('runs the hook while the user is still signed in', () async {
    await auth.signIn(identifier: 'x', password: 'y');
    bool? signedInDuringHook;
    final session = build(
      () async => signedInDuringHook = auth.isAuthenticated,
    );
    addTearDown(session.dispose);

    await session.signOut();

    expect(signedInDuringHook, isTrue);
    expect(auth.isAuthenticated, isFalse);
    expect(authRepo.signOutCalls, 1);
  });

  test('a failing hook never blocks sign-out', () async {
    await auth.signIn(identifier: 'x', password: 'y');
    final session = build(() async => throw StateError('server down'));
    addTearDown(session.dispose);

    await session.signOut();

    expect(auth.isAuthenticated, isFalse);
    expect(authRepo.signOutCalls, 1);
  });

  test('a hanging hook is abandoned after the timeout', () async {
    await auth.signIn(identifier: 'x', password: 'y');
    final session = build(() => Completer<void>().future);
    addTearDown(session.dispose);

    final watch = Stopwatch()..start();
    await session.signOut();

    expect(auth.isAuthenticated, isFalse);
    expect(authRepo.signOutCalls, 1);
    expect(watch.elapsed, lessThan(SessionController.beforeSignOutTimeout * 2));
  });
}

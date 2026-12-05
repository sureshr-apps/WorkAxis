import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/push_notifications/domain/services/push_route_validator.dart';

void main() {
  const accepted = {
    UserRole.employee: [
      '/employee',
      '/employee/leaves',
      '/employee/overtime',
      '/employee/returns',
      '/employee/off-site-work/abc-123',
    ],
    UserRole.branchManager: [
      '/branch-manager',
      '/branch-manager/attendance',
      '/branch-manager/leaves',
      '/branch-manager/overtime',
      '/branch-manager/returns',
      '/branch-manager/off-site-work/abc-123',
    ],
    UserRole.orgAdmin: [
      '/organization',
      '/organization/attendance',
      '/organization/leaves',
      '/organization/overtime',
      '/organization/returns',
      '/organization/off-site-work/abc-123',
    ],
  };
  const homes = {
    UserRole.employee: '/employee',
    UserRole.branchManager: '/branch-manager',
    UserRole.orgAdmin: '/organization',
  };

  for (final entry in accepted.entries) {
    test('${entry.key.name} keeps its own routes', () {
      for (final route in entry.value) {
        expect(PushRouteValidator.resolve(route, entry.key), route);
      }
    });
  }

  test('another role area opens the workspace home', () {
    for (final role in homes.keys) {
      for (final other in homes.keys.where((r) => r != role)) {
        expect(
          PushRouteValidator.resolve('${homes[other]}/leaves', role),
          homes[role],
        );
      }
      expect(PushRouteValidator.resolve('/platform/users', role), homes[role]);
    }
  });

  test('a prefix that is not the whole segment is rejected', () {
    expect(
      PushRouteValidator.resolve('/employees/x', UserRole.employee),
      '/employee',
    );
  });

  test('unsafe routes open the workspace home', () {
    const unsafe = [
      '/employee/../platform',
      '/employee/%2e%2e/platform',
      'https://evil.example/employee',
      '//evil.example/employee',
      'employee/leaves',
      'javascript:alert(1)',
      r'/employee\..\x',
      '/employee/leaves?next=/platform',
      '/employee/leaves#x',
      '/employee/\nleaves',
      '',
      '   ',
    ];
    for (final route in unsafe) {
      expect(
        PushRouteValidator.resolve(route, UserRole.employee),
        '/employee',
        reason: route,
      );
    }
  });

  test('null route opens the workspace home', () {
    expect(
      PushRouteValidator.resolve(null, UserRole.orgAdmin),
      '/organization',
    );
  });

  test('platform roles never follow a route', () {
    expect(
      PushRouteValidator.resolve('/employee', UserRole.platformOwner),
      '/platform',
    );
    expect(
      PushRouteValidator.resolve('/platform/users', UserRole.platformAdmin),
      '/platform',
    );
  });
}

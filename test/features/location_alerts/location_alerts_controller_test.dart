import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/location_alerts/data/mock_location_alerts_repository.dart';
import 'package:workaxis/features/location_alerts/domain/models/location_alert.dart';
import 'package:workaxis/features/location_alerts/domain/repositories/location_alerts_repository.dart';
import 'package:workaxis/features/location_alerts/presentation/controllers/location_alerts_controller.dart';

import '../../helpers/access_fixtures.dart';
import '../../helpers/fixed_clock.dart';

/// Every call fails with a raw error that must never reach the user.
class _FailingRepository implements LocationAlertsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      Future<Never>.error(Exception('raw backend failure: secret-table'));
}

void main() {
  late MockLocationAlertsRepository repository;
  late LocationAlertsController controller;

  setUp(() {
    repository = MockLocationAlertsRepository(now: fixedNow);
    controller = LocationAlertsController(repository: repository);
  });

  tearDown(() => controller.dispose());

  test('Org Admin sees pending alerts, open first, then newest', () async {
    await controller.load(access: orgAdminAccess());

    expect(controller.hasLoaded, isTrue);
    expect(controller.errorMessage, isNull);
    expect(controller.needingAttention.map((a) => a.id), [
      'loc-demo-gap-open', // silent for 25 min
      'loc-demo-off', // still outside
      'loc-demo-gap-counted', // 2 h ago
      'loc-demo-outside', // 3 h ago
      'loc-demo-manager', // 4 h ago
      'loc-demo-gap-uncounted', // 6 h ago
      'loc-demo-mocked', // 7 h ago
    ]);
    expect(controller.needingAttention.first.isOpen, isTrue);
    expect(controller.reviewed.map((a) => a.id), ['loc-demo-authorized']);
    expect(controller.pendingCount, 7);
  });

  test('Branch Manager never gets managers alerts', () async {
    await controller.load(
      access: branchManagerAccess(),
      activeBranchId: 'br-01',
    );

    expect(controller.needingAttention.map((a) => a.id), [
      'loc-demo-gap-open',
      'loc-demo-off',
      'loc-demo-gap-counted',
      'loc-demo-outside',
      'loc-demo-gap-uncounted',
      'loc-demo-mocked',
    ]);
    expect(controller.reviewed.map((a) => a.id), ['loc-demo-authorized']);
  });

  test('voided alerts never reach the manager', () async {
    final voided = LocationAlert(
      id: 'quiet',
      organizationId: 'org-acme',
      branchId: 'br-01',
      employeeId: 'user-emp-01',
      employeeName: 'Sarah Connor',
      isBranchManager: false,
      entryId: 'att-quiet',
      workDate: DateTime(2026, 11, 7),
      reason: LocationAlertReason.trackingInterrupted,
      kind: LocationAlertKind.gap,
      outsideSince: fixedNow(),
      alertedAt: fixedNow(),
      status: LocationAlertStatus.voided,
      authorization: LocationAlertAuthorization.pending,
    );
    final c = LocationAlertsController(
      repository: MockLocationAlertsRepository(now: fixedNow, alerts: [voided]),
    );
    addTearDown(c.dispose);

    await c.load(access: orgAdminAccess());

    expect(c.pendingCount, 0);
    expect(c.reviewed, isEmpty);
  });

  test('reset on branch change clears everything', () async {
    final access = branchManagerAccess();
    await controller.load(access: access, activeBranchId: 'br-01');
    controller.setShowReviewed(true);

    controller.reset();
    expect(controller.hasLoaded, isFalse);
    expect(controller.pendingCount, 0);
    expect(controller.showReviewed, isFalse);

    await controller.load(access: access, activeBranchId: 'br-02');
    expect(controller.hasLoaded, isTrue);
    expect(controller.pendingCount, 0);
  });

  test('a load in flight when reset runs does not repopulate', () async {
    final slow = LocationAlertsController(
      repository: MockLocationAlertsRepository(
        now: fixedNow,
        delay: const Duration(milliseconds: 20),
      ),
    );
    addTearDown(slow.dispose);
    final pending = slow.load(access: orgAdminAccess());
    slow.reset();
    await pending;

    expect(slow.hasLoaded, isFalse);
    expect(slow.pendingCount, 0);
  });

  test(
    'Branch Manager without an active branch gets a clear message',
    () async {
      await controller.load(access: branchManagerAccess());

      expect(controller.hasLoaded, isFalse);
      expect(
        controller.errorMessage,
        'You do not have permission to perform this action.',
      );
    },
  );

  test('a backend failure shows a safe message, never the raw error', () async {
    final failing = LocationAlertsController(repository: _FailingRepository());
    addTearDown(failing.dispose);

    await failing.load(access: orgAdminAccess());

    expect(failing.errorMessage, 'Could not load location alerts. Try again.');
    expect(failing.errorMessage, isNot(contains('secret-table')));
  });

  group('review', () {
    test('authorizing needs a note and removes it from the queue', () async {
      final access = orgAdminAccess();
      await controller.load(access: access);

      final blank = await controller.authorize(
        access: access,
        alertId: 'loc-demo-outside',
        note: '   ',
      );
      expect(blank, isFalse);
      expect(
        controller.actionErrorMessage,
        'Add a note to authorize this period.',
      );
      expect(controller.isSaving, isFalse);
      expect(controller.pendingCount, 7);

      final ok = await controller.authorize(
        access: access,
        alertId: 'loc-demo-outside',
        note: 'Bank errand',
      );
      expect(ok, isTrue);
      expect(controller.actionErrorMessage, isNull);
      expect(
        controller.needingAttention.map((a) => a.id),
        isNot(contains('loc-demo-outside')),
      );
      final reviewed = controller.reviewed.firstWhere(
        (a) => a.id == 'loc-demo-outside',
      );
      expect(reviewed.authorization, LocationAlertAuthorization.authorized);
      expect(reviewed.reviewNote, 'Bank errand');
      expect(reviewed.reviewedBy, access.user.name);
    });

    test('confirming unauthorized moves it to reviewed', () async {
      final access = branchManagerAccess();
      await controller.load(access: access, activeBranchId: 'br-01');

      final ok = await controller.confirmUnauthorized(
        access: access,
        alertId: 'loc-demo-outside',
        activeBranchId: 'br-01',
      );

      expect(ok, isTrue);
      expect(controller.pendingCount, 5);
      expect(
        controller.reviewed.map((a) => a.authorization),
        containsAll([
          LocationAlertAuthorization.unauthorized,
          LocationAlertAuthorization.authorized,
        ]),
      );
    });

    test('an authorized period can be put back as unauthorized', () async {
      final access = orgAdminAccess();
      await controller.load(access: access);

      final ok = await controller.confirmUnauthorized(
        access: access,
        alertId: 'loc-demo-authorized',
      );

      expect(ok, isTrue);
      expect(
        controller.reviewed
            .firstWhere((a) => a.id == 'loc-demo-authorized')
            .authorization,
        LocationAlertAuthorization.unauthorized,
      );
    });

    test('gap alerts are reviewed like outside alerts', () async {
      final access = orgAdminAccess();
      await controller.load(access: access);

      // An open gap alert can be authorized, with a note.
      expect(
        await controller.authorize(
          access: access,
          alertId: 'loc-demo-gap-open',
          note: 'Flat battery',
        ),
        isTrue,
      );
      expect(
        await controller.confirmUnauthorized(
          access: access,
          alertId: 'loc-demo-gap-counted',
        ),
        isTrue,
      );

      final byId = {for (final a in controller.reviewed) a.id: a};
      expect(
        byId['loc-demo-gap-open']!.authorization,
        LocationAlertAuthorization.authorized,
      );
      expect(byId['loc-demo-gap-open']!.isGap, isTrue);
      expect(
        byId['loc-demo-gap-counted']!.authorization,
        LocationAlertAuthorization.unauthorized,
      );
      expect(controller.pendingCount, 5);
    });

    test('a Branch Manager cannot review a manager alert', () async {
      final access = branchManagerAccess();
      await controller.load(access: access, activeBranchId: 'br-01');

      final ok = await controller.confirmUnauthorized(
        access: access,
        alertId: 'loc-demo-manager',
        activeBranchId: 'br-01',
      );

      expect(ok, isFalse);
      expect(controller.actionErrorMessage, isNotNull);
    });

    test('a failed review keeps the list and shows a safe message', () async {
      final failing = LocationAlertsController(
        repository: _FailingRepository(),
      );
      addTearDown(failing.dispose);

      final ok = await failing.confirmUnauthorized(
        access: orgAdminAccess(),
        alertId: 'x',
      );

      expect(ok, isFalse);
      expect(
        failing.actionErrorMessage,
        'This alert could not be reviewed. Try again.',
      );
      failing.clearActionError();
      expect(failing.actionErrorMessage, isNull);
    });

    test('a decision finishing after reset does not touch state', () async {
      final slow = LocationAlertsController(
        repository: MockLocationAlertsRepository(
          now: fixedNow,
          delay: const Duration(milliseconds: 20),
        ),
      );
      addTearDown(slow.dispose);
      final access = orgAdminAccess();
      await slow.load(access: access);

      final decision = slow.confirmUnauthorized(
        access: access,
        alertId: 'loc-demo-outside',
      );
      slow.reset();

      expect(await decision, isFalse);
      expect(slow.hasLoaded, isFalse);
      expect(slow.isSaving, isFalse);
    });
  });
}

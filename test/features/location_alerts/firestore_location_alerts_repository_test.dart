import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/core/errors/app_exceptions.dart';
import 'package:workaxis/features/location_alerts/data/firestore_location_alerts_repository.dart';
import 'package:workaxis/features/location_alerts/domain/models/location_alert.dart';

import '../../helpers/access_fixtures.dart';
import '../../helpers/fake_data_gateway.dart';

void main() {
  late FakeFirebaseFirestore db;
  late FakeDataGateway gateway;
  late FirestoreLocationAlertsRepository repo;

  Future<void> seed(
    String id, {
    String org = 'org-acme',
    String branch = 'br-01',
    String employeeId = 'user-emp-01',
    String role = 'employee',
    int minutesAgo = 60,
  }) => db.collection('location_alerts').doc(id).set({
    'organizationId': org,
    'branchId': branch,
    'employeeId': employeeId,
    'employeeName': 'Name $id',
    'employeeRole': role,
    'entryId': 'att-$id',
    'workDateString': '2026-11-07',
    'reason': 'outside',
    'outsideSince': Timestamp.fromDate(
      DateTime.utc(2026, 11, 7, 5).subtract(Duration(minutes: minutesAgo)),
    ),
    'alertedAt': Timestamp.fromDate(DateTime.utc(2026, 11, 7, 5)),
    'status': 'closed',
    'durationSeconds': 1200,
    'authorization': 'pending',
  });

  setUp(() async {
    db = FakeFirebaseFirestore();
    gateway = FakeDataGateway();
    repo = FirestoreLocationAlertsRepository(gateway: gateway, firestore: db);
    await seed('emp-br1-new', minutesAgo: 10);
    await seed('emp-br1-old', minutesAgo: 120);
    await seed('emp-br2', branch: 'br-02', minutesAgo: 30);
    await seed(
      'mgr-br1',
      employeeId: 'user-bm-01',
      role: 'branchManager',
      minutesAgo: 20,
    );
    await seed(
      'other-mgr-br1',
      employeeId: 'user-bm-02',
      role: 'branchManager',
      minutesAgo: 40,
    );
    await seed('own-as-employee-role', employeeId: 'user-bm-01');
    await seed('other-org', org: 'org-other');
  });

  test('Org Admin reads the whole organization, newest first', () async {
    final alerts = await repo.getAlerts(access: orgAdminAccess());

    expect(alerts.map((a) => a.id), [
      'emp-br1-new',
      'mgr-br1',
      'emp-br2',
      'other-mgr-br1',
      'own-as-employee-role',
      'emp-br1-old',
    ]);
    expect(alerts.where((a) => a.isBranchManager), hasLength(2));
  });

  test('voided alerts are never returned', () async {
    await seed('quiet-phone', minutesAgo: 5);
    await db.collection('location_alerts').doc('quiet-phone').update({
      'kind': 'gap',
      'reason': 'trackingInterrupted',
      'status': 'voided',
      'counted': false,
    });
    await seed('real-gap', minutesAgo: 6);
    await db.collection('location_alerts').doc('real-gap').update({
      'kind': 'gap',
      'reason': 'trackingInterrupted',
      'counted': true,
    });

    final alerts = await repo.getAlerts(access: orgAdminAccess());

    expect(alerts.map((a) => a.id), isNot(contains('quiet-phone')));
    final gap = alerts.firstWhere((a) => a.id == 'real-gap');
    expect(gap.isGap, isTrue);
    expect(gap.counted, isTrue);
  });

  test('pending alerts remain visible beyond a full page of newer reviewed records', () async {
    final template = (await db.doc('location_alerts/emp-br1-new').get())
        .data()!;
    for (var i = 0; i <= FirestoreLocationAlertsRepository.maxPerQuery; i++) {
      await db.collection('location_alerts').doc('reviewed-$i').set({
        ...template,
        'outsideSince': Timestamp.fromDate(DateTime.utc(2026, 11, 7, 6)),
        'authorization': 'authorized',
      });
    }
    final alerts = await repo.getAlerts(access: orgAdminAccess());
    expect(
      alerts.any((alert) => alert.id == 'emp-br1-old' && alert.isPending),
      isTrue,
    );
  });

  test('Branch Manager reads only employees of the active branch', () async {
    final alerts = await repo.getAlerts(
      access: branchManagerAccess(),
      activeBranchId: 'br-01',
    );

    // The mislabelled own alert (employeeRole employee) is dropped client-side
    // as a second line of defence; the manager roles by the query itself.
    expect(alerts.map((a) => a.id), ['emp-br1-new', 'emp-br1-old']);
    expect(alerts.every((a) => !a.isBranchManager), isTrue);
  });

  test('Branch Manager switching branch reads that branch only', () async {
    final alerts = await repo.getAlerts(
      access: branchManagerAccess(),
      activeBranchId: 'br-02',
    );
    expect(alerts.map((a) => a.id), ['emp-br2']);
  });

  test('a Branch Manager needs an assigned active branch', () async {
    await expectLater(
      repo.getAlerts(access: branchManagerAccess()),
      throwsA(isA<AccessDeniedException>()),
    );
    await expectLater(
      repo.getAlerts(access: branchManagerAccess(), activeBranchId: 'br-04'),
      throwsA(isA<AccessDeniedException>()),
    );
  });

  test('employees and platform users have no alert scope', () async {
    await expectLater(
      repo.getAlerts(access: employeeAccess()),
      throwsA(isA<AccessDeniedException>()),
    );
    await expectLater(
      repo.getAlerts(access: platformAccess()),
      throwsA(isA<AccessDeniedException>()),
    );
  });

  group('ReviewLocationAlert', () {
    setUp(() {
      gateway.respond('ReviewLocationAlert', {
        'alert': {
          'id': 'emp-br1-new',
          'authorization': 'authorized',
          'unauthorizedOutsideSeconds': 600,
          'outsideAlertCount': 1,
        },
      });
    });

    test(
      'Branch Manager sends the decision, trimmed note and branch',
      () async {
        final result = await repo.reviewAlert(
          access: branchManagerAccess(),
          alertId: 'emp-br1-new',
          decision: LocationAlertDecision.authorize,
          note: '  Bank errand  ',
          activeBranchId: 'br-01',
        );

        expect(gateway.singleVarsOf('ReviewLocationAlert'), {
          'id': 'emp-br1-new',
          'decision': 'authorize',
          'note': 'Bank errand',
          'activeBranchId': 'br-01',
        });
        expect(result.authorization, LocationAlertAuthorization.authorized);
        expect(result.unauthorizedOutsideSeconds, 600);
        expect(result.outsideAlertCount, 1);
      },
    );

    test('Org Admin omits the branch and an empty note', () async {
      await repo.reviewAlert(
        access: orgAdminAccess(),
        alertId: 'emp-br1-new',
        decision: LocationAlertDecision.unauthorize,
        note: '   ',
      );

      expect(gateway.singleVarsOf('ReviewLocationAlert'), {
        'id': 'emp-br1-new',
        'decision': 'unauthorize',
      });
    });

    test('employees cannot review', () async {
      await expectLater(
        repo.reviewAlert(
          access: employeeAccess(),
          alertId: 'x',
          decision: LocationAlertDecision.unauthorize,
        ),
        throwsA(isA<AccessDeniedException>()),
      );
      expect(gateway.calls, isEmpty);
    });
  });
}

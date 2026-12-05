import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';
import 'package:workaxis/features/overtime/domain/services/overtime_actions.dart';

import '../../helpers/fixed_clock.dart';
import 'overtime_fixtures.dart';

void main() {
  bool respond(
    OvertimeRequest request,
    UserRole role,
    String uid, {
    DateTime? now,
  }) => OvertimeActions.canRespond(
    request: request,
    role: role,
    uid: uid,
    now: now ?? testNow,
  );

  bool cancel(
    OvertimeRequest request,
    UserRole role,
    String uid, {
    DateTime? now,
  }) => OvertimeActions.canCancel(
    request: request,
    role: role,
    uid: uid,
    now: now ?? testNow,
  );

  group('canRespond', () {
    test('the employee answers a manager request', () {
      final request = overtimeRequest();
      expect(respond(request, UserRole.employee, 'user-emp-01'), isTrue);
      expect(respond(request, UserRole.employee, 'user-emp-02'), isFalse);
      // The manager who asked cannot answer for the employee.
      expect(respond(request, UserRole.branchManager, 'user-bm-01'), isFalse);
      expect(respond(request, UserRole.orgAdmin, 'user-oa-01'), isFalse);
    });

    test('a manager or admin answers an employee request', () {
      final request = overtimeRequest(
        initiatedBy: OvertimeInitiator.employee,
        requestedByUid: 'user-emp-01',
        requestedByRole: UserRole.employee,
      );
      expect(respond(request, UserRole.branchManager, 'user-bm-01'), isTrue);
      expect(respond(request, UserRole.orgAdmin, 'user-oa-01'), isTrue);
      expect(respond(request, UserRole.employee, 'user-emp-01'), isFalse);
    });

    test('only a pending request, and only before the window starts', () {
      for (final status in OvertimeRequestStatus.values.where(
        (s) => s != OvertimeRequestStatus.pending,
      )) {
        expect(
          respond(
            overtimeRequest(status: status),
            UserRole.employee,
            'user-emp-01',
          ),
          isFalse,
          reason: status.name,
        );
      }
      final request = overtimeRequest();
      expect(
        respond(
          request,
          UserRole.employee,
          'user-emp-01',
          now: request.startAt,
        ),
        isFalse,
      );
      expect(
        respond(
          request,
          UserRole.employee,
          'user-emp-01',
          now: request.startAt.subtract(const Duration(minutes: 1)),
        ),
        isTrue,
      );
    });
  });

  group('canCancel', () {
    test('either side may withdraw a pending or accepted request', () {
      for (final status in [
        OvertimeRequestStatus.pending,
        OvertimeRequestStatus.accepted,
      ]) {
        final request = overtimeRequest(status: status);
        expect(cancel(request, UserRole.employee, 'user-emp-01'), isTrue);
        expect(cancel(request, UserRole.branchManager, 'user-bm-01'), isTrue);
        expect(cancel(request, UserRole.orgAdmin, 'user-oa-01'), isTrue);
      }
    });

    test('not another employee, a closed request or a started window', () {
      final request = overtimeRequest();
      expect(cancel(request, UserRole.employee, 'user-emp-02'), isFalse);
      for (final status in [
        OvertimeRequestStatus.declined,
        OvertimeRequestStatus.cancelled,
        OvertimeRequestStatus.expired,
      ]) {
        expect(
          cancel(
            overtimeRequest(status: status),
            UserRole.orgAdmin,
            'user-oa-01',
          ),
          isFalse,
          reason: status.name,
        );
      }
      expect(
        cancel(
          overtimeRequest(status: OvertimeRequestStatus.accepted),
          UserRole.orgAdmin,
          'user-oa-01',
          now: request.startAt,
        ),
        isFalse,
      );
    });
  });

  group('waitingOn', () {
    String? waiting(OvertimeRequest request, UserRole role, String uid) =>
        OvertimeActions.waitingOn(
          request: request,
          role: role,
          uid: uid,
          now: testNow,
        );

    test('tells who has to answer', () {
      final offered = overtimeRequest();
      expect(
        waiting(offered, UserRole.employee, 'user-emp-01'),
        'Waiting for your answer',
      );
      expect(
        waiting(offered, UserRole.branchManager, 'user-bm-01'),
        'Waiting for Sarah Connor',
      );
      final asked = overtimeRequest(
        initiatedBy: OvertimeInitiator.employee,
        requestedByUid: 'user-emp-01',
        requestedByRole: UserRole.employee,
      );
      expect(
        waiting(asked, UserRole.employee, 'user-emp-01'),
        'Waiting for a manager',
      );
      expect(
        waiting(asked, UserRole.branchManager, 'user-bm-01'),
        'Waiting for your answer',
      );
    });

    test('says nothing once decided', () {
      expect(
        waiting(
          overtimeRequest(status: OvertimeRequestStatus.accepted),
          UserRole.employee,
          'user-emp-01',
        ),
        isNull,
      );
    });
  });
}

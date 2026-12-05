import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/core/errors/app_exceptions.dart';
import 'package:workaxis/core/errors/validation_exception.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/employees/data/mock_organization_members_repository.dart';
import 'package:workaxis/features/overtime/data/mock_overtime_repository.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request_draft.dart';

import '../../helpers/access_fixtures.dart';
import '../../helpers/fixed_clock.dart';
import 'overtime_fixtures.dart';

void main() {
  MockOvertimeRepository repositoryWith(List<OvertimeRequest> seed) =>
      MockOvertimeRepository(
        members: MockOrganizationMembersRepository(),
        now: fixedNow,
        delay: Duration.zero,
        seed: seed,
      );

  OvertimeRequestDraft draft({
    String? employeeMemberId = 'user-emp-01',
    DateTime? startAt,
    DateTime? endAt,
  }) => OvertimeRequestDraft(
    branchId: 'br-01',
    employeeMemberId: employeeMemberId,
    startAt: startAt ?? windowStart,
    endAt: endAt ?? windowEnd,
    reason: 'Stock count',
  );

  group('visibility', () {
    final seed = [
      overtimeRequest(id: 'mine'),
      overtimeRequest(id: 'colleague', employeeUid: 'user-emp-02'),
      overtimeRequest(id: 'elsewhere', branchId: 'br-02'),
    ];

    test('an employee sees only their own', () async {
      final page = await repositoryWith(seed)
          .getRequestsPage(access: employeeAccess());

      expect(
        page.items.map((r) => r.id),
        unorderedEquals(['mine', 'elsewhere']),
      );
    });

    test('a Branch Manager sees the active branch only', () async {
      final page = await repositoryWith(
        seed,
      ).getRequestsPage(access: branchManagerAccess(), activeBranchId: 'br-01');

      expect(
        page.items.map((r) => r.id),
        unorderedEquals(['mine', 'colleague']),
      );
    });

    test('an Org Admin sees the whole organization', () async {
      final page = await repositoryWith(seed)
          .getRequestsPage(access: orgAdminAccess());

      expect(page.total, 3);
    });

    test(
      'pending comes first, then the newest window; filters and pages',
      () async {
        final repo = repositoryWith([
          overtimeRequest(
            id: 'old-accepted',
            status: OvertimeRequestStatus.accepted,
            startAt: windowStart.subtract(const Duration(days: 5)),
          ),
          overtimeRequest(
            id: 'pending-late',
            startAt: windowStart.add(const Duration(days: 2)),
          ),
          overtimeRequest(id: 'pending-soon'),
          overtimeRequest(
            id: 'new-accepted',
            status: OvertimeRequestStatus.accepted,
            startAt: windowStart.add(const Duration(days: 4)),
          ),
        ]);

        final all = await repo.getRequestsPage(access: orgAdminAccess());
        expect(all.items.map((r) => r.id), [
          'pending-soon',
          'pending-late',
          'new-accepted',
          'old-accepted',
        ]);

        final accepted = await repo.getRequestsPage(
          access: orgAdminAccess(),
          status: OvertimeRequestStatus.accepted,
          limit: 1,
          offset: 1,
        );
        expect(accepted.items.map((r) => r.id), ['old-accepted']);
        expect(accepted.total, 2);
      },
    );

    test('a pending request whose window started shows as expired', () async {
      final page = await repositoryWith([
        overtimeRequest(startAt: testNow.subtract(const Duration(hours: 1))),
      ]).getRequestsPage(access: orgAdminAccess());

      expect(page.items.single.status, OvertimeRequestStatus.expired);
    });
  });

  group('creating', () {
    test('a manager creates a pending request for an employee', () async {
      final repo = repositoryWith(const []);

      final created = await repo.createRequest(
        access: branchManagerAccess(),
        activeBranchId: 'br-01',
        draft: draft(),
      );

      expect(created.status, OvertimeRequestStatus.pending);
      expect(created.initiatedBy, OvertimeInitiator.manager);
      expect(created.employeeName, 'Sarah Connor');
      expect(created.requestedByRole, UserRole.branchManager);
      final page = await repo.getRequestsPage(access: orgAdminAccess());
      expect(page.items.single.id, created.id);
    });

    test('an employee creates a request for themselves', () async {
      final created = await repositoryWith(const []).createRequest(
        access: employeeAccess(),
        draft: draft(employeeMemberId: null),
      );

      expect(created.initiatedBy, OvertimeInitiator.employee);
      expect(created.employeeUid, 'user-emp-01');
    });

    test('the window must start in the future and end after it starts', () {
      final repo = repositoryWith(const []);
      expect(
        repo.createRequest(
          access: orgAdminAccess(),
          draft: draft(startAt: testNow.subtract(const Duration(hours: 1))),
        ),
        throwsA(isA<ValidationException>()),
      );
      expect(
        repo.createRequest(
          access: orgAdminAccess(),
          draft: draft(startAt: windowEnd, endAt: windowStart),
        ),
        throwsA(isA<ValidationException>()),
      );
    });

    test('overlapping a pending or accepted window is refused', () async {
      final repo = repositoryWith([
        overtimeRequest(status: OvertimeRequestStatus.accepted),
      ]);

      await expectLater(
        repo.createRequest(
          access: orgAdminAccess(),
          draft: draft(
            startAt: windowStart.add(const Duration(hours: 1)),
            endAt: windowEnd.add(const Duration(hours: 1)),
          ),
        ),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.message,
            'message',
            contains('overlaps'),
          ),
        ),
      );
      // A window right after is fine, as is one overlapping a declined one.
      await repo.createRequest(
        access: orgAdminAccess(),
        draft: draft(
          startAt: windowEnd,
          endAt: windowEnd.add(const Duration(hours: 1)),
        ),
      );
    });

    test('an unknown employee or branch is refused', () {
      final repo = repositoryWith(const []);
      expect(
        repo.createRequest(
          access: orgAdminAccess(),
          draft: draft(employeeMemberId: 'nobody'),
        ),
        throwsA(isA<ValidationException>()),
      );
      expect(
        repo.createRequest(
          access: orgAdminAccess(branchIds: const ['br-02']),
          draft: draft(),
        ),
        throwsA(isA<AccessDeniedException>()),
      );
    });
  });

  group('responding', () {
    test('the employee accepts a manager request', () async {
      final repo = repositoryWith([overtimeRequest()]);

      final accepted = await repo.respond(
        access: employeeAccess(),
        requestId: 'ot-1',
        response: OvertimeResponse.accept,
      );

      expect(accepted.status, OvertimeRequestStatus.accepted);
      expect(accepted.respondedByUid, 'user-emp-01');
      expect(accepted.respondedAt, testNow);
    });

    test('a manager declines an employee request with a note', () async {
      final repo = repositoryWith([
        overtimeRequest(
          initiatedBy: OvertimeInitiator.employee,
          requestedByUid: 'user-emp-01',
          requestedByRole: UserRole.employee,
        ),
      ]);

      final declined = await repo.respond(
        access: branchManagerAccess(),
        activeBranchId: 'br-01',
        requestId: 'ot-1',
        response: OvertimeResponse.decline,
        note: ' Not needed ',
      );

      expect(declined.status, OvertimeRequestStatus.declined);
      expect(declined.responseNote, 'Not needed');
    });

    test('the requester cannot answer their own request', () {
      final repo = repositoryWith([overtimeRequest()]);

      expect(
        repo.respond(
          access: branchManagerAccess(),
          activeBranchId: 'br-01',
          requestId: 'ot-1',
          response: OvertimeResponse.accept,
        ),
        throwsA(isA<ValidationException>()),
      );
    });

    test('an answer after the window started is refused', () {
      final repo = repositoryWith([
        overtimeRequest(startAt: testNow.subtract(const Duration(minutes: 5))),
      ]);

      expect(
        repo.respond(
          access: employeeAccess(),
          requestId: 'ot-1',
          response: OvertimeResponse.accept,
        ),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.message,
            'message',
            contains('window has started'),
          ),
        ),
      );
    });

    test('a request the person cannot see is not found', () {
      final repo = repositoryWith([
        overtimeRequest(employeeUid: 'user-emp-02'),
      ]);

      expect(
        repo.respond(
          access: employeeAccess(),
          requestId: 'ot-1',
          response: OvertimeResponse.accept,
        ),
        throwsA(isA<NotFoundException>()),
      );
    });
  });

  group('cancelling', () {
    test('either side cancels before the window starts', () async {
      final repo = repositoryWith([
        overtimeRequest(status: OvertimeRequestStatus.accepted),
      ]);

      final cancelled = await repo.cancel(
        access: employeeAccess(),
        requestId: 'ot-1',
      );

      expect(cancelled.status, OvertimeRequestStatus.cancelled);
    });

    test('a started or closed request cannot be cancelled', () {
      final started = repositoryWith([
        overtimeRequest(
          status: OvertimeRequestStatus.accepted,
          startAt: testNow.subtract(const Duration(minutes: 5)),
        ),
      ]);
      final declined = repositoryWith([
        overtimeRequest(status: OvertimeRequestStatus.declined),
      ]);

      expect(
        started.cancel(access: orgAdminAccess(), requestId: 'ot-1'),
        throwsA(isA<ValidationException>()),
      );
      expect(
        declined.cancel(access: orgAdminAccess(), requestId: 'ot-1'),
        throwsA(isA<ValidationException>()),
      );
    });
  });

  test(
    'demo data covers an offer, a request, an accepted and a declined',
    () async {
      final repo = MockOvertimeRepository(
        members: MockOrganizationMembersRepository(),
        now: fixedNow,
        delay: Duration.zero,
      );

      final page = await repo.getRequestsPage(access: orgAdminAccess());

      expect(page.items.map((r) => r.status).toSet(), {
        OvertimeRequestStatus.pending,
        OvertimeRequestStatus.accepted,
        OvertimeRequestStatus.declined,
      });
      expect(
        page.items.map((r) => r.initiatedBy).toSet(),
        OvertimeInitiator.values.toSet(),
      );
    },
  );
}

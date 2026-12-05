import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/core/pagination/page_result.dart';
import 'package:workaxis/features/employees/data/mock_organization_members_repository.dart';
import 'package:workaxis/features/overtime/data/mock_overtime_repository.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request_draft.dart';
import 'package:workaxis/features/overtime/domain/repositories/overtime_repository.dart';
import 'package:workaxis/features/overtime/presentation/controllers/overtime_controller.dart';

import '../../helpers/access_fixtures.dart';
import '../../helpers/fixed_clock.dart';
import 'overtime_fixtures.dart';

/// Every call fails with a raw error that must never reach the user.
class _FailingRepository implements OvertimeRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      Future<Never>.error(Exception('raw backend failure'));
}

void main() {
  late OvertimeController controller;
  final access = orgAdminAccess();

  OvertimeController controllerWith(
    List<OvertimeRequest> seed, {
    int pageSize = 25,
  }) => OvertimeController(
    repository: MockOvertimeRepository(
      members: MockOrganizationMembersRepository(),
      now: fixedNow,
      delay: Duration.zero,
      seed: seed,
    ),
    pageSize: pageSize,
  );

  tearDown(() => controller.dispose());

  test(
    'loads the first page and appends the next without duplicates',
    () async {
      controller = controllerWith([
        for (var i = 0; i < 5; i++)
          overtimeRequest(
            id: 'ot-$i',
            startAt: windowStart.add(Duration(days: i)),
          ),
      ], pageSize: 2);

      await controller.load(access: access);
      expect(controller.items.map((r) => r.id), ['ot-0', 'ot-1']);
      expect(controller.totalCount, 5);
      expect(controller.hasMore, isTrue);

      await controller.loadMore(access: access);
      await controller.loadMore(access: access);
      expect(controller.items.map((r) => r.id), [
        'ot-0',
        'ot-1',
        'ot-2',
        'ot-3',
        'ot-4',
      ]);
      expect(controller.hasMore, isFalse);

      await controller.loadMore(access: access);
      expect(controller.items, hasLength(5));
    },
  );

  test('a status filter reloads and keeps only that status', () async {
    controller = controllerWith([
      overtimeRequest(id: 'p'),
      overtimeRequest(
        id: 'a',
        status: OvertimeRequestStatus.accepted,
        startAt: windowStart.add(const Duration(days: 1)),
      ),
    ]);
    await controller.load(access: access);

    await controller.setStatusFilter(
      access: access,
      status: OvertimeRequestStatus.accepted,
    );

    expect(controller.statusFilter, OvertimeRequestStatus.accepted);
    expect(controller.items.map((r) => r.id), ['a']);
  });

  test('creating adds the pending request at the top', () async {
    controller = controllerWith([
      overtimeRequest(id: 'existing', employeeUid: 'user-emp-02'),
    ]);
    await controller.load(access: access);

    final ok = await controller.createRequest(
      access: access,
      draft: OvertimeRequestDraft(
        branchId: 'br-01',
        employeeMemberId: 'user-emp-01',
        startAt: windowStart.add(const Duration(days: 3)),
        endAt: windowEnd.add(const Duration(days: 3)),
        reason: 'Audit prep',
      ),
    );

    expect(ok, isTrue);
    expect(controller.items, hasLength(2));
    expect(controller.items.first.reason, 'Audit prep');
    expect(controller.totalCount, 2);
    expect(controller.isSaving, isFalse);
  });

  test('a refused create keeps the list and shows the server rule', () async {
    controller = controllerWith([overtimeRequest()]);
    await controller.load(access: access);

    final ok = await controller.createRequest(
      access: access,
      draft: OvertimeRequestDraft(
        branchId: 'br-01',
        employeeMemberId: 'user-emp-01',
        startAt: windowStart,
        endAt: windowEnd,
        reason: 'Overlaps the pending request',
      ),
    );

    expect(ok, isFalse);
    expect(controller.actionErrorMessage, contains('overlaps'));
    expect(controller.items, hasLength(1));

    controller.clearActionError();
    expect(controller.actionErrorMessage, isNull);
  });

  test('accepting updates the request in place', () async {
    final employee = employeeAccess();
    controller = controllerWith([overtimeRequest()]);
    await controller.load(access: employee);

    final ok = await controller.respond(
      access: employee,
      request: controller.items.single,
      response: OvertimeResponse.accept,
    );

    expect(ok, isTrue);
    expect(controller.items.single.status, OvertimeRequestStatus.accepted);
  });

  test('a decided request leaves a filtered list', () async {
    final employee = employeeAccess();
    controller = controllerWith([overtimeRequest()]);
    await controller.setStatusFilter(
      access: employee,
      status: OvertimeRequestStatus.pending,
    );
    expect(controller.items, hasLength(1));

    await controller.respond(
      access: employee,
      request: controller.items.single,
      response: OvertimeResponse.decline,
    );

    expect(controller.items, isEmpty);
    expect(controller.totalCount, 0);
  });

  test('cancelling marks the request cancelled', () async {
    controller = controllerWith([
      overtimeRequest(status: OvertimeRequestStatus.accepted),
    ]);
    await controller.load(access: access);

    final ok = await controller.cancel(
      access: access,
      request: controller.items.single,
    );

    expect(ok, isTrue);
    expect(controller.items.single.status, OvertimeRequestStatus.cancelled);
  });

  test('a load failure shows the fallback, never the raw error', () async {
    controller = OvertimeController(repository: _FailingRepository());

    await controller.load(access: access);

    expect(
      controller.errorMessage,
      'Overtime requests could not be loaded. Please try again.',
    );
    expect(controller.isLoading, isFalse);
  });

  test('a save finishing after reset leaves the cleared state', () async {
    controller = controllerWith([
      overtimeRequest(status: OvertimeRequestStatus.accepted),
    ]);
    await controller.load(access: access);

    final pending = controller.cancel(
      access: access,
      request: controller.items.single,
    );
    controller.reset();

    expect(await pending, isFalse);
    expect(controller.items, isEmpty);
    expect(controller.totalCount, 0);
    expect(controller.statusFilter, isNull);
  });

  test('reset drops the loaded page', () async {
    controller = controllerWith([overtimeRequest()]);
    await controller.load(access: access);

    controller.reset();

    expect(controller.items, isEmpty);
    expect(controller.hasMore, isFalse);
  });

  test('a stale page does not replace a newer one', () async {
    controller = controllerWith([overtimeRequest()]);

    final first = controller.load(access: access);
    final second = controller.load(access: access);
    await Future.wait([first, second]);

    expect(controller.items, hasLength(1));
    expect(controller.isLoading, isFalse);
  });

  test('defaults to the standard page size', () {
    controller = OvertimeController(repository: _FailingRepository());
    expect(controller.pageSize, defaultPageSize);
  });
}

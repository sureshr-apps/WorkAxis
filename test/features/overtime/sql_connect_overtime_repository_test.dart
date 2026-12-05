import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/core/errors/app_exceptions.dart';
import 'package:workaxis/core/errors/validation_exception.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/overtime/data/overtime_remote_data_source.dart';
import 'package:workaxis/features/overtime/data/sql_connect_overtime_repository.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request_draft.dart';

import '../../helpers/access_fixtures.dart';
import '../../helpers/fake_data_gateway.dart';
import 'overtime_fixtures.dart';

void main() {
  late FakeDataGateway gateway;
  late SqlConnectOvertimeRepository repository;

  Map<String, dynamic> one(OvertimeRequest request) => {
    'overtimeRequest': overtimeRow(request),
  };

  setUp(() {
    gateway = FakeDataGateway();
    repository = SqlConnectOvertimeRepository(gateway: gateway);
  });

  group('listing', () {
    test('an employee reads their own page with no branch', () async {
      gateway.respond('ListOvertimeRequests', {
        'overtimeRequests': [
          overtimeRow(overtimeRequest(id: 'a')),
          overtimeRow(overtimeRequest(id: 'b')),
        ],
        'total': [
          {'_count': 7},
        ],
      });

      final page = await repository.getRequestsPage(
        access: employeeAccess(),
        offset: 25,
        limit: 2,
      );

      expect(gateway.singleVarsOf('ListOvertimeRequests'), {
        'limit': 2,
        'offset': 25,
      });
      expect(page.items.map((r) => r.id), ['a', 'b']);
      expect(page.total, 7);
      expect(page.offset, 25);
    });

    test('a Branch Manager sends the active branch and the status', () async {
      gateway.respond('ListOvertimeRequests', {
        'overtimeRequests': <Map<String, dynamic>>[],
      });

      await repository.getRequestsPage(
        access: branchManagerAccess(),
        activeBranchId: 'br-02',
        status: OvertimeRequestStatus.pending,
      );

      expect(
        gateway.singleVarsOf('ListOvertimeRequests'),
        containsPair('activeBranchId', 'br-02'),
      );
      expect(
        gateway.singleVarsOf('ListOvertimeRequests'),
        containsPair('status', 'pending'),
      );
    });

    test('a Branch Manager falls back to the access active branch', () async {
      gateway.respond('ListOvertimeRequests', {
        'overtimeRequests': <Map<String, dynamic>>[],
      });

      await repository.getRequestsPage(access: branchManagerAccess());

      expect(
        gateway.singleVarsOf('ListOvertimeRequests')['activeBranchId'],
        'br-01',
      );
    });

    test('a Branch Manager without a branch is refused before the call', () {
      expect(
        repository.getRequestsPage(
          access: branchManagerAccess(activeBranchId: null),
        ),
        throwsA(isA<ValidationException>()),
      );
      expect(gateway.calls, isEmpty);
    });

    test('an Org Admin sends no branch', () async {
      gateway.respond('ListOvertimeRequests', {
        'overtimeRequests': <Map<String, dynamic>>[],
      });

      await repository.getRequestsPage(
        access: orgAdminAccess(),
        activeBranchId: 'br-01',
      );

      expect(
        gateway
            .singleVarsOf('ListOvertimeRequests')
            .containsKey('activeBranchId'),
        isFalse,
      );
    });
  });

  group('creating', () {
    final draft = OvertimeRequestDraft(
      branchId: 'br-01',
      employeeMemberId: 'member-1',
      startAt: windowStart,
      endAt: windowEnd,
      reason: '  Stock count  ',
    );

    test(
      'a manager sends the employee, UTC instants and a request id',
      () async {
        gateway.respond('CreateOvertimeRequest', one(overtimeRequest()));

        final saved = await repository.createRequest(
          access: branchManagerAccess(),
          draft: draft,
        );

        final vars = gateway.singleVarsOf('CreateOvertimeRequest');
        expect(vars['branchId'], 'br-01');
        expect(vars['employeeMemberId'], 'member-1');
        expect(vars['startAt'], '2026-11-08T12:30:00.000Z');
        expect(vars['endAt'], '2026-11-08T14:30:00.000Z');
        expect(vars['reason'], 'Stock count');
        expect(vars['activeBranchId'], 'br-01');
        expect(vars['requestId'], isA<String>());
        expect(saved.id, 'ot-1');
      },
    );

    test('an employee asks for their own overtime without a member', () async {
      gateway.respond('CreateOvertimeRequest', one(overtimeRequest()));

      await repository.createRequest(
        access: employeeAccess(),
        draft: OvertimeRequestDraft(
          branchId: 'br-01',
          startAt: windowStart,
          endAt: windowEnd,
          reason: 'Finish reconciliation',
        ),
      );

      final vars = gateway.singleVarsOf('CreateOvertimeRequest');
      expect(vars.containsKey('employeeMemberId'), isFalse);
      expect(vars.containsKey('activeBranchId'), isFalse);
    });

    test('an employee cannot name someone else', () {
      expect(
        repository.createRequest(access: employeeAccess(), draft: draft),
        throwsA(isA<ValidationException>()),
      );
      expect(gateway.calls, isEmpty);
    });

    test('a manager must name the employee', () {
      expect(
        repository.createRequest(
          access: orgAdminAccess(),
          draft: OvertimeRequestDraft(
            branchId: 'br-01',
            startAt: windowStart,
            endAt: windowEnd,
            reason: 'Audit',
          ),
        ),
        throwsA(isA<ValidationException>()),
      );
      expect(gateway.calls, isEmpty);
    });

    test('a retried create reuses its request id', () async {
      var attempts = 0;
      gateway.handlers['CreateOvertimeRequest'] = (_) {
        if (attempts++ == 0) throw StateError('network down');
        return one(overtimeRequest());
      };

      await expectLater(
        repository.createRequest(access: orgAdminAccess(), draft: draft),
        throwsA(isA<AppException>()),
      );
      await repository.createRequest(access: orgAdminAccess(), draft: draft);

      final ids = gateway
          .varsOf('CreateOvertimeRequest')
          .map((v) => v['requestId'])
          .toSet();
      expect(ids, hasLength(1));
    });
  });

  group('responding and cancelling', () {
    test('accept sends the decision and a trimmed note', () async {
      gateway.respond(
        'RespondToOvertimeRequest',
        one(overtimeRequest(status: OvertimeRequestStatus.accepted)),
      );

      final saved = await repository.respond(
        access: employeeAccess(),
        requestId: 'ot-1',
        response: OvertimeResponse.accept,
        note: '  Happy to help  ',
      );

      expect(gateway.singleVarsOf('RespondToOvertimeRequest'), {
        'id': 'ot-1',
        'decision': 'accept',
        'note': 'Happy to help',
      });
      expect(saved.status, OvertimeRequestStatus.accepted);
    });

    test('a blank note is omitted and a manager sends the branch', () async {
      gateway.respond(
        'RespondToOvertimeRequest',
        one(overtimeRequest(status: OvertimeRequestStatus.declined)),
      );

      await repository.respond(
        access: branchManagerAccess(),
        requestId: 'ot-1',
        response: OvertimeResponse.decline,
        note: '   ',
      );

      expect(gateway.singleVarsOf('RespondToOvertimeRequest'), {
        'id': 'ot-1',
        'decision': 'decline',
        'activeBranchId': 'br-01',
      });
    });

    test('cancel sends the id and the manager branch', () async {
      gateway.respond(
        'CancelOvertimeRequest',
        one(overtimeRequest(status: OvertimeRequestStatus.cancelled)),
      );

      final saved = await repository.cancel(
        access: branchManagerAccess(),
        requestId: 'ot-1',
      );

      expect(gateway.singleVarsOf('CancelOvertimeRequest'), {
        'id': 'ot-1',
        'activeBranchId': 'br-01',
      });
      expect(saved.status, OvertimeRequestStatus.cancelled);
    });
  });

  group('mapping a server row', () {
    test('reads every field including the optional ones', () {
      final request = OvertimeRemoteDataSource.map({
        ...overtimeRow(overtimeRequest(status: OvertimeRequestStatus.declined)),
        'respondedByUid': 'user-emp-01',
        'respondedByName': 'Sarah Connor',
        'respondedAt': '2026-11-07T06:00:00.000Z',
        'responseNote': 'Not available',
      });

      expect(request.status, OvertimeRequestStatus.declined);
      expect(request.initiatedBy, OvertimeInitiator.manager);
      expect(request.requestedByRole, UserRole.branchManager);
      expect(request.startAt, windowStart);
      expect(request.length, const Duration(hours: 2));
      expect(request.respondedByName, 'Sarah Connor');
      expect(request.respondedAt, DateTime.utc(2026, 11, 7, 6));
      expect(request.responseNote, 'Not available');
    });

    test('an unknown status is a malformed response, not a crash', () {
      expect(
        () => OvertimeRemoteDataSource.map({
          ...overtimeRow(overtimeRequest()),
          'status': 'approved',
        }),
        throwsA(isA<DatabaseException>()),
      );
    });

    test('a missing field names itself', () {
      final row = overtimeRow(overtimeRequest())..remove('reason');
      expect(
        () => OvertimeRemoteDataSource.map(row),
        throwsA(
          isA<DatabaseException>().having(
            (e) => e.message,
            'message',
            contains('reason'),
          ),
        ),
      );
    });
  });
}

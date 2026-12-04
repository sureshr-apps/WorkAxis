import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/core/errors/validation_exception.dart';
import 'package:workaxis/core/pagination/page_result.dart';
import 'package:workaxis/core/storage/mock_attachment_storage.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/authentication/domain/models/account_status.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/employee_home/domain/models/device_location.dart';
import 'package:workaxis/features/employee_home/domain/models/location_peek.dart';
import 'package:workaxis/features/employee_home/domain/services/attendance_location_provider.dart';
import 'package:workaxis/features/employees/domain/models/organization_member.dart';
import 'package:workaxis/features/employees/domain/repositories/organization_members_repository.dart';
import 'package:workaxis/features/off_site_work/data/mock_off_site_work_repository.dart';
import 'package:workaxis/features/off_site_work/data/off_site_work_remote_data_source.dart';
import 'package:workaxis/features/off_site_work/domain/models/off_site_work_assignment.dart';

import '../../contracts/acme_scenario.dart';
import '../../helpers/fake_data_gateway.dart';

Map<String, dynamic> _row({Map<String, dynamic> extra = const {}}) => {
  'id': 'a1',
  'organizationId': 'org-acme',
  'branchId': 'br-01',
  'branchName': 'Downtown Flagship',
  'employeeMemberId': 'user-emp-01',
  'employeeUid': 'user-emp-01',
  'employeeName': 'Sarah Connor',
  'assignedByUid': 'user-bm-01',
  'assignedByName': 'Marcus Chen',
  'title': 'Bank deposit',
  'destination': '12.9, 77.5',
  'status': 'assigned',
  'createdAt': '2026-12-01T09:00:00Z',
  'updatedAt': '2026-12-01T09:00:00Z',
  ...extra,
};

OffSiteWorkAssignmentDraft _draft({bool finish = false}) =>
    OffSiteWorkAssignmentDraft(
      branchId: 'br-01',
      employeeMemberId: 'user-emp-01',
      title: 'Bank deposit',
      destination: '12.9, 77.5',
      destinationLatitude: 12.9,
      destinationLongitude: 77.5,
      finishWithoutReturn: finish,
    );

class _Members implements OrganizationMembersRepository {
  @override
  Future<PageResult<OrganizationMember>> getMembersPage({
    required UserAccessContext access,
    String? activeBranchId,
    String? query,
    AccountStatus? status,
    UserRole? role,
    int offset = 0,
    int limit = 20,
  }) async {
    final items = acmeMemberSeed()
        .where((m) => role == null || m.role == role)
        .toList();
    return PageResult(items: items, total: items.length, offset: 0);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Location implements AttendanceLocationProvider {
  @override
  Future<DeviceLocation> currentLocation() async =>
      const DeviceLocation(latitude: 12.9, longitude: 77.5, accuracyMeters: 5);

  @override
  Future<LocationPeek> peekLocation() => throw UnimplementedError();
}

void main() {
  group('remote data source', () {
    test('older rows default the flag to false', () async {
      final gateway = FakeDataGateway()
        ..respond('GetOffSiteWorkAssignment', {
          'offSiteWorkAssignment': _row(),
        });
      final assignment = await OffSiteWorkRemoteDataSource(gateway: gateway)
          .get(assignmentId: 'a1');
      expect(assignment.finishWithoutReturn, isFalse);
      expect(assignment.attendanceEntryId, isNull);
      expect(assignment.countedHours, isNull);
    });

    test('parses the flag, entry id and counted hours', () async {
      final gateway = FakeDataGateway()
        ..respond('GetOffSiteWorkAssignment', {
          'offSiteWorkAssignment': _row(
            extra: {
              'finishWithoutReturn': true,
              'attendanceEntryId': 'offsite_a1',
              'countedHours': 2.5,
            },
          ),
        });
      final assignment = await OffSiteWorkRemoteDataSource(gateway: gateway)
          .get(assignmentId: 'a1');
      expect(assignment.finishWithoutReturn, isTrue);
      expect(assignment.attendanceEntryId, 'offsite_a1');
      expect(assignment.countedHours, 2.5);
    });

    test('create sends the flag only when it is on', () async {
      final gateway = FakeDataGateway()
        ..respond('CreateOffSiteWorkAssignment', {
          'offSiteWorkAssignment': _row(),
        });
      final source = OffSiteWorkRemoteDataSource(gateway: gateway);
      await source.create(draft: _draft());
      await source.create(draft: _draft(finish: true));
      final sent = gateway.varsOf('CreateOffSiteWorkAssignment');
      expect(sent[0].containsKey('finishWithoutReturn'), isFalse);
      expect(sent[1]['finishWithoutReturn'], isTrue);
    });
  });

  group('mock repository', () {
    late DateTime now;
    late MockOffSiteWorkRepository repository;
    final manager = branchManagerAccess();
    final employee = employeeAccess();

    setUp(() {
      now = DateTime.utc(2026, 12, 1, 9);
      repository = MockOffSiteWorkRepository(
        members: _Members(),
        attachments: MockAttachmentStorage(),
        locationProvider: _Location(),
        now: () => now,
      );
    });

    Future<OffSiteWorkAssignment> arrivedAssignment(bool finish) async {
      final created = await repository.createAssignment(
        access: manager,
        activeBranchId: 'br-01',
        draft: _draft(finish: finish),
      );
      for (final milestone in [
        OffSiteWorkMilestone.start,
        OffSiteWorkMilestone.arrival,
      ]) {
        await repository.recordMilestone(
          access: employee,
          assignmentId: created.id,
          milestone: milestone,
        );
        now = now.add(const Duration(minutes: 45));
      }
      return created;
    }

    test('create stores the flag', () async {
      final created = await repository.createAssignment(
        access: manager,
        activeBranchId: 'br-01',
        draft: _draft(finish: true),
      );
      expect(created.finishWithoutReturn, isTrue);
    });

    test('completing a flagged assignment counts the hours', () async {
      final created = await arrivedAssignment(true);
      final done = await repository.recordMilestone(
        access: employee,
        assignmentId: created.id,
        milestone: OffSiteWorkMilestone.completion,
      );
      expect(done.attendanceEntryId, 'offsite_${created.id}');
      expect(done.countedHours, 1.5);
    });

    test('unable to complete also counts the hours', () async {
      final created = await arrivedAssignment(true);
      final done = await repository.recordMilestone(
        access: employee,
        assignmentId: created.id,
        milestone: OffSiteWorkMilestone.unableToComplete,
        note: 'Closed',
      );
      expect(done.countedHours, 1.5);
    });

    test('returning to the branch is rejected for a flagged one', () async {
      final created = await arrivedAssignment(true);
      await repository.recordMilestone(
        access: employee,
        assignmentId: created.id,
        milestone: OffSiteWorkMilestone.completion,
      );
      expect(
        () => repository.recordMilestone(
          access: employee,
          assignmentId: created.id,
          milestone: OffSiteWorkMilestone.returnToBranch,
        ),
        throwsA(isA<ValidationException>()),
      );
    });

    test('an unflagged assignment counts nothing and can return', () async {
      final created = await arrivedAssignment(false);
      final done = await repository.recordMilestone(
        access: employee,
        assignmentId: created.id,
        milestone: OffSiteWorkMilestone.completion,
      );
      expect(done.attendanceEntryId, isNull);
      expect(done.countedHours, isNull);
      final returned = await repository.recordMilestone(
        access: employee,
        assignmentId: created.id,
        milestone: OffSiteWorkMilestone.returnToBranch,
      );
      expect(returned.status, OffSiteWorkStatus.returned);
    });
  });
}

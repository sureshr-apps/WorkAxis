import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/core/pagination/page_result.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/attendance/domain/models/group_attendance_request.dart';
import 'package:workaxis/features/attendance/presentation/screens/widgets/group_attendance_form_controller.dart';
import 'package:workaxis/features/authentication/domain/models/account_status.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/employees/data/mock_organization_members_repository.dart';
import 'package:workaxis/features/employees/domain/models/organization_member.dart';
import 'package:workaxis/features/employees/presentation/screens/widgets/staff_picker.dart';

import '../../helpers/access_fixtures.dart';

class _LargeRoster extends MockOrganizationMembersRepository {
  final calls =
      <
        ({
          String? branch,
          String? query,
          UserRole? role,
          AccountStatus? status,
          int offset,
        })
      >[];
  final members = List.generate(
    501,
    (index) => OrganizationMember(
      id: 'm-$index',
      authUid: 'u-$index',
      organizationId: 'org-acme',
      fullName: 'Staff member $index',
      username: 'member-$index',
      email: '',
      role: UserRole.employee,
      status: AccountStatus.active,
      branchIds: const ['br-01'],
    ),
  );

  @override
  Future<PageResult<OrganizationMember>> getMembersPage({
    required UserAccessContext access,
    String? activeBranchId,
    String? query,
    AccountStatus? status,
    UserRole? role,
    int offset = 0,
    int limit = defaultPageSize,
  }) async {
    calls.add((
      branch: activeBranchId,
      query: query,
      role: role,
      status: status,
      offset: offset,
    ));
    final matches = members
        .where((member) => member.fullName.contains(query ?? ''))
        .toList();
    return PageResult(
      items: matches.skip(offset).take(limit).toList(),
      total: matches.length,
      offset: offset,
    );
  }
}

void main() {
  testWidgets(
    'staff search can select a member beyond the initial limit in the chosen branch',
    (tester) async {
      final repository = _LargeRoster();
      OrganizationMember? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => selected = await showStaffPicker(
                  context,
                  repository: repository,
                  access: branchManagerAccess(),
                  includeManagers: false,
                  branchId: 'br-01',
                ),
                child: const Text('Open picker'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      expect(find.text('Staff member 500'), findsNothing);
      await tester.enterText(find.byType(EditableText), '500');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(repository.calls.last, (
        branch: 'br-01',
        query: '500',
        role: UserRole.employee,
        status: AccountStatus.active,
        offset: 0,
      ));
      await tester.tap(find.text('Staff member 500'));
      await tester.pumpAndSettle();
      expect(selected?.authUid, 'u-500');
    },
  );

  test(
    'the group roster pages beyond one batch and stops bulk selection at 200',
    () async {
      final repository = _LargeRoster();
      GroupAttendanceRequest? request;
      final controller = GroupAttendanceFormController(
        access: branchManagerAccess(),
        membersRepository: repository,
        existingEntries: const [],
        initialDate: DateTime(2026, 11, 7),
        onSubmit: (value) async {
          request = value;
          return true;
        },
      );
      addTearDown(controller.dispose);
      await controller.loadMembers();
      await controller.loadMoreMembers();
      await controller.loadMoreMembers();
      expect(repository.calls.map((call) => call.offset), [0, 100, 200]);
      expect(controller.memberCount, 300);
      controller.selectAllUnrecorded();
      expect(controller.selectedCount, 200);
      expect(await controller.submit(), isTrue);
      expect(request?.attendees.length, 200);
      controller.clearSelection();
      controller.toggle(repository.members[200], true);
      expect(controller.selectedCount, 1);
    },
  );
}

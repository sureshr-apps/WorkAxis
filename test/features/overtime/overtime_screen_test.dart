import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/app/theme/app_theme.dart';
import 'package:workaxis/features/access/presentation/controllers/access_controller.dart';
import 'package:workaxis/features/access/presentation/controllers/branch_context_controller.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/employees/data/mock_organization_members_repository.dart';
import 'package:workaxis/features/employees/domain/repositories/organization_members_repository.dart';
import 'package:workaxis/features/overtime/data/mock_overtime_repository.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';
import 'package:workaxis/features/overtime/domain/repositories/overtime_repository.dart';
import 'package:workaxis/features/overtime/presentation/controllers/overtime_controller.dart';
import 'package:workaxis/features/overtime/presentation/screens/overtime_screen.dart';

import '../../helpers/access_controller_fixture.dart';
import '../../helpers/fixed_clock.dart';
import 'overtime_fixtures.dart';

class _FailingRepository implements OvertimeRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      Future<Never>.error(Exception('raw backend failure'));
}

void main() {
  late AccessController accessController;
  late BranchContextController branchController;
  late OvertimeController overtimeController;

  tearDown(() {
    overtimeController.dispose();
    branchController.dispose();
    accessController.dispose();
  });

  Future<void> pumpScreen(
    WidgetTester tester, {
    required UserRole role,
    required String userId,
    List<OvertimeRequest> seed = const [],
    OvertimeRepository? repository,
    double width = 1000,
  }) async {
    tester.view.physicalSize = Size(width, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    accessController = await resolvedAccessController(role, userId);
    branchController = BranchContextController()
      ..initFromAccessContext(accessController.accessContext!);
    final members = MockOrganizationMembersRepository();
    overtimeController = OvertimeController(
      repository:
          repository ??
          MockOvertimeRepository(
            members: members,
            now: fixedNow,
            delay: Duration.zero,
            seed: seed,
          ),
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<OrganizationMembersRepository>.value(value: members),
          ChangeNotifierProvider.value(value: accessController),
          ChangeNotifierProvider.value(value: branchController),
          ChangeNotifierProvider.value(value: overtimeController),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const OvertimeScreen(now: fixedNow),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder inDialog(String text) =>
      find.descendant(of: find.byType(Dialog), matching: find.text(text));

  testWidgets('an employee sees a manager request and accepts it', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      role: UserRole.employee,
      userId: 'user-emp-01',
      seed: [overtimeRequest()],
    );

    expect(find.text('My Overtime'), findsOneWidget);
    expect(find.text('Waiting for your answer'), findsOneWidget);
    expect(find.text('Nov 8, 2026 6:00 PM – 8:00 PM (2h)'), findsOneWidget);

    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(find.text('Accept overtime?'), findsOneWidget);
    await tester.tap(inDialog('Accept'));
    await tester.pumpAndSettle();

    expect(find.text('Overtime accepted.'), findsOneWidget);
    expect(find.text('Accepted'), findsWidgets);
    expect(find.text('Waiting for your answer'), findsNothing);
    // An accepted request can still be withdrawn before it starts.
    expect(find.text('Cancel request'), findsOneWidget);
  });

  testWidgets('an employee declines with a note', (tester) async {
    await pumpScreen(
      tester,
      role: UserRole.employee,
      userId: 'user-emp-01',
      seed: [overtimeRequest()],
    );

    await tester.tap(find.text('Decline'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Family event');
    await tester.tap(inDialog('Decline'));
    await tester.pumpAndSettle();

    expect(
      overtimeController.items.single.status,
      OvertimeRequestStatus.declined,
    );
    expect(overtimeController.items.single.responseNote, 'Family event');
    expect(find.text('Overtime declined.'), findsOneWidget);
  });

  testWidgets('an employee asks for overtime and it waits for a manager', (
    tester,
  ) async {
    await pumpScreen(tester, role: UserRole.employee, userId: 'user-emp-01');
    expect(find.text('No overtime requests'), findsOneWidget);

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    // The reason is required before anything is sent.
    await tester.tap(inDialog('Send request'));
    await tester.pumpAndSettle();
    expect(find.text('Say why the overtime is needed.'), findsOneWidget);

    await tester.enterText(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      ),
      'Finish the reconciliation',
    );
    await tester.tap(inDialog('Send request'));
    await tester.pumpAndSettle();

    expect(
      find.text('Overtime request sent to your managers.'),
      findsOneWidget,
    );
    expect(find.text('Waiting for a manager'), findsOneWidget);
    expect(find.text('Finish the reconciliation'), findsOneWidget);
    // Waiting on a manager: the employee may only withdraw it.
    expect(find.text('Accept'), findsNothing);
    expect(find.text('Cancel request'), findsOneWidget);
  });

  testWidgets('an Org Admin requests overtime for a chosen employee', (
    tester,
  ) async {
    await pumpScreen(tester, role: UserRole.orgAdmin, userId: 'user-oa-01');

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      ),
      'Stock count',
    );
    // An employee has to be chosen first.
    await tester.tap(inDialog('Send request'));
    await tester.pumpAndSettle();
    expect(find.text('Choose an employee.'), findsOneWidget);

    await tester.tap(
      find.widgetWithText(DropdownButtonFormField<String>, 'Employee'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sarah Connor').last);
    await tester.pumpAndSettle();
    await tester.tap(inDialog('Send request'));
    await tester.pumpAndSettle();

    expect(find.text('Overtime request sent to the employee.'), findsOneWidget);
    final created = overtimeController.items.single;
    expect(created.employeeName, 'Sarah Connor');
    expect(created.initiatedBy, OvertimeInitiator.manager);
    expect(find.text('Waiting for Sarah Connor'), findsOneWidget);
  });

  testWidgets('an Org Admin answers an employee request and cancels others', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      role: UserRole.orgAdmin,
      userId: 'user-oa-01',
      seed: [
        overtimeRequest(
          id: 'asked',
          initiatedBy: OvertimeInitiator.employee,
          requestedByUid: 'user-emp-01',
          requestedByRole: UserRole.employee,
        ),
        overtimeRequest(
          id: 'offered',
          status: OvertimeRequestStatus.accepted,
          employeeUid: 'user-emp-02',
          startAt: windowStart.add(const Duration(days: 1)),
        ),
      ],
    );

    expect(find.text('Overtime'), findsWidgets);
    expect(find.text('Waiting for your answer'), findsOneWidget);
    expect(find.text('Cancel request'), findsOneWidget);

    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    await tester.tap(inDialog('Accept'));
    await tester.pumpAndSettle();

    expect(
      overtimeController.items.firstWhere((r) => r.id == 'asked').status,
      OvertimeRequestStatus.accepted,
    );
  });

  testWidgets('a pending request whose window started cannot be answered', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      role: UserRole.employee,
      userId: 'user-emp-01',
      seed: [
        overtimeRequest(startAt: testNow.subtract(const Duration(hours: 1))),
      ],
    );

    expect(find.text('Expired'), findsWidgets);
    expect(find.text('Accept'), findsNothing);
    expect(find.text('Decline'), findsNothing);
    expect(find.text('Cancel request'), findsNothing);
  });

  testWidgets('a status filter narrows the list', (tester) async {
    await pumpScreen(
      tester,
      role: UserRole.orgAdmin,
      userId: 'user-oa-01',
      seed: [
        overtimeRequest(id: 'p'),
        overtimeRequest(
          id: 'a',
          status: OvertimeRequestStatus.accepted,
          employeeUid: 'user-emp-02',
          startAt: windowStart.add(const Duration(days: 1)),
        ),
      ],
    );
    expect(overtimeController.items, hasLength(2));

    await tester.tap(find.widgetWithText(FilterChip, 'Accepted'));
    await tester.pumpAndSettle();

    expect(overtimeController.items.map((r) => r.id), ['a']);
  });

  testWidgets('a load failure shows a retryable message, never the raw error', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      role: UserRole.employee,
      userId: 'user-emp-01',
      repository: _FailingRepository(),
    );

    expect(
      find.text('Overtime requests could not be loaded. Please try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('raw backend failure'), findsNothing);
  });

  testWidgets('fits a phone without overflow', (tester) async {
    await pumpScreen(
      tester,
      role: UserRole.employee,
      userId: 'user-emp-01',
      seed: [overtimeRequest()],
      width: 360,
    );

    expect(tester.takeException(), isNull);
    expect(find.text('Accept'), findsOneWidget);
  });
}

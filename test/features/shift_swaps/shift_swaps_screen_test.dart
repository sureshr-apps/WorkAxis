import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/features/access/data/mock_access_data_source.dart';
import 'package:workaxis/features/access/data/mock_access_repository.dart';
import 'package:workaxis/features/access/presentation/controllers/access_controller.dart';
import 'package:workaxis/features/access/presentation/controllers/branch_context_controller.dart';
import 'package:workaxis/features/authentication/domain/models/app_user.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/shift_swaps/data/mock_shift_swap_repository.dart';
import 'package:workaxis/features/shift_swaps/presentation/controllers/shift_swap_controller.dart';
import 'package:workaxis/features/shift_swaps/presentation/screens/shift_swaps_screen.dart';

Future<void> _pumpScreen(
  WidgetTester tester, {
  required bool allowShiftSwaps,
}) async {
  final accessController = AccessController(
    accessRepository: MockAccessRepository(
      dataSource: MockAccessDataSource(),
      delay: Duration.zero,
    ),
  );
  await accessController.resolveAccess(
    const AppUser(
      id: 'user-emp-01',
      name: 'Aarav',
      username: 'aarav',
      role: UserRole.employee,
      organizationId: 'org-acme',
    ),
  );
  final branchController = BranchContextController();
  final swapController = ShiftSwapController(
    repository: MockShiftSwapRepository(allowShiftSwaps: allowShiftSwaps),
  );

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: accessController),
        ChangeNotifierProvider.value(value: branchController),
        ChangeNotifierProvider.value(value: swapController),
      ],
      child: MaterialApp(
        home: ShiftSwapsScreen(now: () => DateTime(2026, 12, 12, 9)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('hides FAB and shows disabled message when swaps are off', (
    tester,
  ) async {
    await _pumpScreen(tester, allowShiftSwaps: false);
    expect(find.text('Shift swaps are disabled'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  testWidgets('creates a shift swap request when swaps are enabled', (
    tester,
  ) async {
    await _pumpScreen(tester, allowShiftSwaps: true);
    expect(find.text('No shift swap requests'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsOneWidget);

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();

    expect(find.text('Request Shift Swap'), findsOneWidget);
    expect(find.textContaining('Asha Rao'), findsOneWidget);

    await tester.enterText(
      find.byType(TextField).last,
      'Need afternoon shift',
    );
    await tester.tap(find.text('Send Request'));
    await tester.pumpAndSettle();

    expect(find.text('Shift swap request sent.'), findsOneWidget);
    expect(find.text('Need afternoon shift'), findsOneWidget);
    expect(find.text('Awaiting Colleague'), findsNWidgets(2));
  });
}

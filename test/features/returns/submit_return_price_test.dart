import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/app/theme/app_theme.dart';
import 'package:workaxis/features/access/domain/models/branch_summary.dart';
import 'package:workaxis/features/returns/domain/models/return_item.dart';
import 'package:workaxis/features/returns/presentation/screens/submit_return_screen.dart';

const _branches = [
  BranchSummary(
    id: 'br-01',
    organizationId: 'org-1',
    name: 'Downtown Flagship',
    code: 'DF-01',
    location: 'Downtown',
  ),
];

void main() {
  Future<CreateReturnBatchInput?> fillAndSubmit(
    WidgetTester tester, {
    String? price,
  }) async {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    CreateReturnBatchInput? submitted;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: SubmitReturnScreen(
          eyebrow: 'Branch Operations',
          backLabel: 'Branch Returns',
          availableBranches: _branches,
          initialBranchId: 'br-01',
          onSubmitBatch: (batch) async {
            submitted = batch;
            return null;
          },
          onClose: () {},
          onSaved: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Price per Unit (Optional)'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(
        TextField,
        'e.g. Kashmiri Apples (Batch #FA-902), Robusta Bananas',
      ),
      'Apples',
    );
    await tester.enterText(find.widgetWithText(TextField, 'e.g. 5.5'), '3');
    await tester.enterText(
      find.widgetWithText(TextField, 'e.g. INV-2026-8812'),
      'INV-1',
    );
    if (price != null) {
      await tester.enterText(
        find.widgetWithText(TextField, 'e.g. 120.50'),
        price,
      );
    }
    await tester.tap(find.text('Submit Return'));
    await tester.pumpAndSettle();
    return submitted;
  }

  testWidgets('the price is optional and defaults to none', (tester) async {
    final batch = await fillAndSubmit(tester);
    expect(batch, isNotNull);
    expect(batch!.items.single.unitPrice, isNull);
  });

  testWidgets('a valid price is submitted with its line', (tester) async {
    final batch = await fillAndSubmit(tester, price: '120.50');
    expect(batch!.items.single.unitPrice, 120.5);
  });

  testWidgets('an invalid price blocks the submit and shows the error', (
    tester,
  ) async {
    final batch = await fillAndSubmit(tester, price: 'abc');
    expect(batch, isNull);
    expect(find.text('Invalid'), findsOneWidget);
  });

  testWidgets('a negative price is rejected', (tester) async {
    final batch = await fillAndSubmit(tester, price: '-5');
    expect(batch, isNull);
    expect(find.text('Cannot be negative'), findsOneWidget);
  });
}

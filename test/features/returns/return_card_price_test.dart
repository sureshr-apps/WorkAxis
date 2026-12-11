import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/returns/domain/models/return_item.dart';
import 'package:workaxis/features/returns/presentation/screens/widgets/return_card_item.dart';

ReturnItem _item(double? price) => ReturnItem(
  id: 'r',
  organizationId: 'o',
  branchId: 'b',
  branchName: 'Main',
  employeeId: 'e',
  employeeName: 'Ravi',
  invoiceNumber: 'INV-1',
  returnDate: DateTime(2026, 12, 1),
  productTitle: 'Apples',
  reason: ReturnReason.damaged,
  quantity: 4,
  unit: 'kg',
  unitPrice: price,
  status: ReturnStatus.pending,
);

void main() {
  Future<void> show(WidgetTester tester, ReturnItem item) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReturnCardItem(item: item, onTap: () {}),
        ),
      ),
    );
  }

  testWidgets('shows the total price on a narrow phone without overflow', (
    tester,
  ) async {
    await show(tester, _item(12.5));
    expect(find.text('₹50.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows no price when none was entered', (tester) async {
    await show(tester, _item(null));
    expect(find.textContaining('₹'), findsNothing);
  });
}

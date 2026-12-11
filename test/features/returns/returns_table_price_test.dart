import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/returns/domain/models/return_item.dart';
import 'package:workaxis/features/returns/presentation/screens/widgets/returns_table.dart';

ReturnItem _item(double? price) => ReturnItem(
  id: 'r',
  organizationId: 'o',
  branchId: 'b',
  branchName: 'Main',
  employeeId: 'e',
  employeeName: 'Ravi',
  invoiceNumber: 'INV',
  returnDate: DateTime(2026, 12, 1),
  productTitle: 'Apples',
  reason: ReturnReason.damaged,
  quantity: 4,
  unit: 'kg',
  unitPrice: price,
  status: ReturnStatus.pending,
);

void main() {
  Future<void> show(WidgetTester tester, ReturnItem item) => tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => ReturnsTableColumn.price().cell(context, item),
      ),
    ),
  );

  testWidgets('shows the total with the unit price beneath', (tester) async {
    await show(tester, _item(12.5));
    expect(find.text('₹50.00'), findsOneWidget);
    expect(find.text('₹12.50 / kg'), findsOneWidget);
  });

  testWidgets('shows a dash when no price was entered', (tester) async {
    await show(tester, _item(null));
    expect(find.text('—'), findsOneWidget);
  });
}

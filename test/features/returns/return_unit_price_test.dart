import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/core/backend/idempotent_creates.dart';
import 'package:workaxis/features/returns/data/data_connect_returns_remote.dart';
import 'package:workaxis/features/returns/domain/models/return_item.dart';
import 'package:workaxis/features/returns/presentation/return_presentation.dart';

import '../../helpers/fake_data_gateway.dart';

ReturnItem _item({double? unitPrice, double quantity = 4}) => ReturnItem(
  id: 'r1',
  organizationId: 'o1',
  branchId: 'b1',
  branchName: 'Main',
  employeeId: 'e1',
  employeeName: 'Ravi',
  invoiceNumber: 'INV-1',
  returnDate: DateTime(2026, 12, 1),
  productTitle: 'Apples',
  reason: ReturnReason.damaged,
  quantity: quantity,
  unit: 'kg',
  unitPrice: unitPrice,
  status: ReturnStatus.pending,
);

void main() {
  group('ReturnItem price', () {
    test('the total is quantity x unit price, and null without a price', () {
      expect(_item(unitPrice: 12.5).totalPrice, 50);
      expect(_item().totalPrice, isNull);
    });

    test('labels show paise and are hidden without a price', () {
      final priced = _item(unitPrice: 12.5);
      expect(priced.priceLabel, '₹12.50 / kg');
      expect(priced.totalPriceLabel, '₹50.00');
      expect(_item().priceLabel, isNull);
      expect(_item().totalPriceLabel, isNull);
    });

    test('copyWith can set and clear the price', () {
      final priced = _item().copyWith(unitPrice: 9);
      expect(priced.unitPrice, 9);
      expect(priced.copyWith(clearUnitPrice: true).unitPrice, isNull);
      expect(priced.copyWith(quantity: 2).unitPrice, 9);
    });

    test('a batch carries each line price into the per-line inputs', () {
      const batch = CreateReturnBatchInput(
        invoiceNumber: 'INV-1',
        items: [
          ReturnLineItemInput(
            productTitle: 'A',
            quantity: 1,
            reason: ReturnReason.damaged,
            unitPrice: 20,
          ),
          ReturnLineItemInput(
            productTitle: 'B',
            quantity: 1,
            reason: ReturnReason.damaged,
          ),
        ],
      );
      final lines = batch.toCreateReturnInputs();
      expect(lines.first.unitPrice, 20);
      expect(lines.last.unitPrice, isNull);
    });
  });

  group('DataConnectReturnsRemote price', () {
    late FakeDataGateway gateway;
    late DataConnectReturnsRemote remote;

    setUp(() {
      gateway = FakeDataGateway();
      var next = 0;
      remote = DataConnectReturnsRemote(
        gateway: gateway,
        creates: IdempotentCreates(newRequestId: () => 'req-${++next}'),
      );
    });

    test('submitBatch sends unitPrice only for lines that have one', () async {
      gateway.respond('SubmitReturnBatch', {
        'returnRecord_inserts': [
          {'id': 'a'},
          {'id': 'b'},
        ],
      });
      await remote.submitBatch(
        branchId: 'b1',
        input: const CreateReturnBatchInput(
          invoiceNumber: 'INV-1',
          items: [
            ReturnLineItemInput(
              productTitle: 'A',
              quantity: 1,
              reason: ReturnReason.damaged,
              unitPrice: 20.5,
            ),
            ReturnLineItemInput(
              productTitle: 'B',
              quantity: 1,
              reason: ReturnReason.damaged,
            ),
          ],
        ),
      );
      final items =
          gateway.singleVarsOf('SubmitReturnBatch')['items'] as List<dynamic>;
      expect((items.first as Map)['unitPrice'], 20.5);
      expect((items.last as Map).containsKey('unitPrice'), isFalse);
    });

    test(
      'update sends unitPrice when given and omits it when cleared',
      () async {
        gateway.respond('UpdateReturnRecord', {
          'returnRecord_update': {'id': 'r1'},
        });
        await remote.update(
          returnId: 'r1',
          input: const CreateReturnInput(
            invoiceNumber: 'INV-1',
            productTitle: 'A',
            quantity: 1,
            reason: ReturnReason.damaged,
            unitPrice: 8,
          ),
        );
        expect(gateway.singleVarsOf('UpdateReturnRecord')['unitPrice'], 8);
      },
    );

    test('rows map unitPrice, treating a missing one as no price', () async {
      gateway.respond('ListMyReturns', {
        'returnRecords': [
          for (final price in [15.25, null])
            {
              'id': 'r$price',
              'branch': {'id': 'b1', 'name': 'Main'},
              'employeeName': 'Ravi',
              'invoiceNumber': 'INV-7',
              'status': 'pending',
              'returnReason': 'expired',
              'productTitle': 'Apples',
              'quantity': 2,
              'unit': 'kg',
              'unitPrice': price,
              'createdAt': '2026-11-07T09:00:00.000Z',
            },
        ],
        'total': [
          {'_count': 2},
        ],
      });
      final page = await remote.listMine(
        organizationId: 'o1',
        employeeUid: 'u1',
        limit: 10,
      );
      expect(page.items.first.unitPrice, 15.25);
      expect(page.items.last.unitPrice, isNull);
    });
  });
}

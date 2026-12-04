import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/app/theme/app_theme.dart';
import 'package:workaxis/features/payroll/data/payroll_export_rows.dart';
import 'package:workaxis/features/payroll/domain/models/monthly_payroll.dart';
import 'package:workaxis/features/payroll/presentation/widgets/payroll_record_card.dart';

// 25,000 a month over 26 days of 8 hours: 24,038.46 by days (25 of 26),
// 23,557.69 by hours (196 of 208), and 2 approved overtime hours at 120.19.
PayrollRecord record({double? basePay, double? grossPay}) => PayrollRecord(
  memberId: 'm-1',
  fullName: 'Ananya Sharma',
  role: 'employee',
  employeeCode: 'EMP-1',
  available: true,
  scheduledHours: 208,
  payableHours: 196,
  actualHours: 199.5,
  scheduledWorkdays: 26,
  payableWorkdays: 25,
  unpaidLeaveDays: 1,
  unpaidLeaveImpact: 961.54,
  overtimeHours: 3.5,
  approvedOvertimeHours: 2,
  overtimePay: 240.38,
  dayBasedPay: 24038.46,
  hourBasedPay: 23557.69,
  basePay: basePay ?? 23557.69,
  grossPay: grossPay ?? 23798.07,
);

Future<void> pumpCard(
  WidgetTester tester, {
  required PayrollRecord payslip,
  required String basis,
  bool overtimeEnabled = true,
  double width = 390,
}) async {
  tester.view.physicalSize = Size(width, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: SingleChildScrollView(
          child: PayrollRecordCard(
            record: payslip,
            month: '2026-11',
            basis: basis,
            overtimeEnabled: overtimeEnabled,
            onExportPdf: (_, _, _, _) async {},
          ),
        ),
      ),
    ),
  );
}

Object? cellValue(CellValue cell) => switch (cell) {
  TextCellValue() => cell.value.toString(),
  IntCellValue(:final value) => value,
  DoubleCellValue(:final value) => value,
  _ => cell.toString(),
};

void main() {
  group('payslip split', () {
    testWidgets('shows day-wise, hour-wise and overtime with the total', (
      tester,
    ) async {
      await pumpCard(tester, payslip: record(), basis: 'hours');

      expect(find.textContaining('25 / 26 days'), findsOneWidget);
      expect(find.textContaining('₹24,038.46'), findsOneWidget);
      expect(find.textContaining('196.00 / 208.00 h'), findsOneWidget);
      expect(find.textContaining('₹23,557.69'), findsWidgets);
      expect(find.textContaining('2.00 of 3.50 h approved'), findsOneWidget);
      expect(find.text('Total'), findsOneWidget);
      expect(find.textContaining('₹23,798.07'), findsWidgets);
      // The total is the applied basis plus overtime.
      expect(
        find.textContaining('Hour-wise ₹23,557.69 + overtime ₹240.38'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('marks the applied basis from the organization setting', (
      tester,
    ) async {
      await pumpCard(tester, payslip: record(), basis: 'hours');
      expect(find.text('Hour-wise pay (applied)'), findsOneWidget);
      expect(find.text('Day-wise pay'), findsOneWidget);

      await pumpCard(
        tester,
        payslip: record(basePay: 24038.46, grossPay: 24278.84),
        basis: 'workdays',
      );
      expect(find.text('Day-wise pay (applied)'), findsOneWidget);
      expect(find.text('Hour-wise pay'), findsOneWidget);
      expect(
        find.textContaining('Day-wise ₹24,038.46 + overtime ₹240.38'),
        findsOneWidget,
      );
    });

    testWidgets('says overtime is not paid when overtime pay is off', (
      tester,
    ) async {
      await pumpCard(
        tester,
        payslip: record(),
        basis: 'hours',
        overtimeEnabled: false,
      );
      expect(find.textContaining('not paid (overtime is off)'), findsOneWidget);
    });

    testWidgets('fits a phone and a tablet without overflow', (tester) async {
      for (final width in [360.0, 820.0]) {
        await pumpCard(
          tester,
          payslip: record(),
          basis: 'workdays',
          width: width,
        );
        expect(tester.takeException(), isNull);
      }
    });

    test('exports carry both pays beside the base pay', () {
      final headers = PayrollExportRows.monthlyHeaders;
      final row = PayrollExportRows.monthlyRow(record());
      expect(row, hasLength(headers.length));
      Object? cell(String header) => cellValue(row[headers.indexOf(header)]);
      expect(cell('Day-wise pay (INR)'), 24038.46);
      expect(cell('Hour-wise pay (INR)'), 23557.69);
      expect(cell('Base pay (INR)'), 23557.69);
      expect(cell('Gross pay (INR)'), 23798.07);

      final lines = Map.fromEntries(
        PayrollExportRows.payslipLines(
          record(),
          payBasis: 'hours',
          overtimeEnabled: true,
        ).map((line) => MapEntry(line.$1, line.$2)),
      );
      expect(lines['Day-wise pay'], 'INR 24038.46');
      expect(lines['Hour-wise pay'], 'INR 23557.69');
    });

    test('summaries carry both pays', () {
      const summary = PayrollSummary(
        employeeCount: 2,
        availableCount: 2,
        scheduledHours: 416,
        payableHours: 392,
        actualHours: 399,
        scheduledWorkdays: 52,
        payableWorkdays: 50,
        unpaidLeaveDays: 2,
        unpaidLeaveImpact: 1923.08,
        overtimeHours: 7,
        approvedOvertimeHours: 4,
        overtimePay: 480.76,
        dayBasedPay: 48076.92,
        hourBasedPay: 47115.38,
        basePay: 47115.38,
        grossPay: 47596.14,
      );
      final headers = PayrollExportRows.summaryHeaders;
      final row = PayrollExportRows.summaryRow('All branches', summary);
      expect(row, hasLength(headers.length));
      Object? cell(String header) => cellValue(row[headers.indexOf(header)]);
      expect(cell('Day-wise pay (INR)'), 48076.92);
      expect(cell('Hour-wise pay (INR)'), 47115.38);
    });

    test('parses both pays from the server response', () {
      final parsed = PayrollRecord.fromJson({
        'memberId': 'm-1',
        'fullName': 'Ananya Sharma',
        'role': 'employee',
        'calculation': {
          'available': true,
          'dayBasedPay': 3600,
          'hourBasedPay': 3000.5,
          'basePay': 3000.5,
          'overtimePay': 300,
          'grossPay': 3300.5,
        },
      });
      expect(parsed.dayBasedPay, 3600);
      expect(parsed.hourBasedPay, 3000.5);
      // Older responses without the fields read as zero.
      final older = PayrollRecord.fromJson({
        'memberId': 'm-1',
        'fullName': 'A',
        'role': 'employee',
        'calculation': {'available': true, 'basePay': 10, 'grossPay': 10},
      });
      expect(older.dayBasedPay, 0);
      expect(older.hourBasedPay, 0);
    });
  });
}

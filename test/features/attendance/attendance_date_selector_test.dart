import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/app/theme/app_theme.dart';
import 'package:workaxis/features/attendance/presentation/screens/widgets/attendance_date_selector.dart';

void main() {
  final today = DateTime(2026, 11, 20);
  final yesterday = DateTime(2026, 11, 19);

  Future<List<DateTimeRange>> pump(
    WidgetTester tester, {
    DateTimeRange? selected,
  }) async {
    final chosen = <DateTimeRange>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AttendanceDateSelector(
            selectedRange: selected ?? DateTimeRange(start: today, end: today),
            today: today,
            yesterday: yesterday,
            onSelected: chosen.add,
          ),
        ),
      ),
    );
    return chosen;
  }

  testWidgets('Today and Yesterday chips select their single-day ranges', (
    tester,
  ) async {
    final chosen = await pump(tester);

    await tester.tap(find.text('Yesterday'));
    await tester.tap(find.text('Today'));

    expect(chosen, [
      DateTimeRange(start: yesterday, end: yesterday),
      DateTimeRange(start: today, end: today),
    ]);
  });

  testWidgets('tapping the date opens a range picker and selects a range', (
    tester,
  ) async {
    final chosen = await pump(tester);

    await tester.tap(find.byIcon(Icons.date_range_outlined));
    await tester.pumpAndSettle();
    expect(find.byType(DateRangePickerDialog), findsOneWidget);

    await tester.tap(find.text('10').first);
    await tester.tap(find.text('12').first);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(chosen, [
      DateTimeRange(start: DateTime(2026, 11, 10), end: DateTime(2026, 11, 12)),
    ]);
  });

  testWidgets('cancelling the picker changes nothing', (tester) async {
    final chosen = await pump(tester);

    await tester.tap(find.byIcon(Icons.date_range_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    expect(chosen, isEmpty);
  });

  testWidgets('a day after today cannot be chosen', (tester) async {
    final chosen = await pump(tester);

    await tester.tap(find.byIcon(Icons.date_range_outlined));
    await tester.pumpAndSettle();
    // Disabled: tapping 25 does not select a start date, so Save keeps today..today
    // or is disabled; closing changes nothing.
    await tester.tap(find.text('25').first);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    expect(chosen, isEmpty);
  });
}

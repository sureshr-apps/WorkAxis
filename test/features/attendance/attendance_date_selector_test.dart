import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/app/theme/app_theme.dart';
import 'package:workaxis/features/attendance/presentation/screens/widgets/attendance_date_selector.dart';

void main() {
  final today = DateTime(2026, 11, 20);
  final yesterday = DateTime(2026, 11, 19);

  Future<List<DateTime>> pump(WidgetTester tester, {DateTime? selected}) async {
    final chosen = <DateTime>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AttendanceDateSelector(
            selectedDate: selected ?? today,
            today: today,
            yesterday: yesterday,
            onSelected: chosen.add,
          ),
        ),
      ),
    );
    return chosen;
  }

  testWidgets('Today and Yesterday chips select their dates', (tester) async {
    final chosen = await pump(tester);

    await tester.tap(find.text('Yesterday'));
    await tester.tap(find.text('Today'));

    expect(chosen, [yesterday, today]);
  });

  testWidgets('tapping the date opens a picker and selects any earlier day', (
    tester,
  ) async {
    final chosen = await pump(tester);

    await tester.tap(find.byIcon(Icons.calendar_today_outlined));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);

    await tester.tap(find.text('10'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(chosen, [DateTime(2026, 11, 10)]);
  });

  testWidgets('cancelling the picker changes nothing', (tester) async {
    final chosen = await pump(tester);

    await tester.tap(find.byIcon(Icons.calendar_today_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(chosen, isEmpty);
  });

  testWidgets('a day after today cannot be chosen', (tester) async {
    final chosen = await pump(tester);

    await tester.tap(find.byIcon(Icons.calendar_today_outlined));
    await tester.pumpAndSettle();
    // Disabled: the selection stays on today, so confirming changes nothing.
    await tester.tap(find.text('25'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(chosen, isEmpty);
  });
}

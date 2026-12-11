import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/attendance/domain/models/attendance_entry.dart';
import 'package:workaxis/features/employee_home/domain/services/monthly_attendance_summary_calculator.dart';
import 'package:workaxis/features/employees/domain/models/employee_workforce_history.dart';

void main() {
  final schedule = ScheduleVersion(
    id: 'schedule-1',
    effectiveFrom: DateTime(2026, 11, 1),
    dailyWorkHours: 8,
    shiftHours: '9:00 AM - 5:00 PM',
    weeklyDaysOff: const [0],
  );

  AttendanceEntry session(
    String id,
    int day, {
    AttendanceReviewStatus review = AttendanceReviewStatus.none,
  }) => AttendanceEntry(
    id: id,
    organizationId: 'org-1',
    branchId: 'branch-1',
    employeeId: 'employee-1',
    employeeName: 'Casey Employee',
    workDate: DateTime(2026, 11, day),
    checkInAt: DateTime(2026, 11, day, 9),
    checkOutAt: DateTime(2026, 11, day, 17),
    status: AttendanceStatus.present,
    reviewStatus: review,
  );

  test('counts the days that still need a manager review', () {
    final metrics = MonthlyAttendanceSummaryCalculator.calculate(
      today: DateTime(2026, 11, 10),
      schedules: [schedule],
      entries: [
        session('a', 2, review: AttendanceReviewStatus.needsReview),
        // Two sessions on one day still count as one day.
        session('b', 3, review: AttendanceReviewStatus.needsReview),
        session('c', 3, review: AttendanceReviewStatus.needsReview),
        session('d', 4, review: AttendanceReviewStatus.verified),
        session('e', 5),
      ],
    );

    expect(metrics.needsReview, 2);
  });

  test('is zero when nothing needs review', () {
    final metrics = MonthlyAttendanceSummaryCalculator.calculate(
      today: DateTime(2026, 11, 10),
      schedules: [schedule],
      entries: [session('a', 2)],
    );

    expect(metrics.needsReview, 0);
  });

  test('is unavailable without a schedule', () {
    final metrics = MonthlyAttendanceSummaryCalculator.calculate(
      today: DateTime(2026, 11, 10),
      schedules: const [],
      entries: [session('a', 2)],
    );

    expect(metrics.needsReview, isNull);
  });
}

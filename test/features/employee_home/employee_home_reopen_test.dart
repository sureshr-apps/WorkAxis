import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/employee_home/data/mock_employee_home_repository.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_attendance_policy.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_attendance_state.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_home_summary.dart';
import 'package:workaxis/features/employee_home/domain/repositories/employee_home_repository.dart';
import 'package:workaxis/features/employee_home/presentation/controllers/employee_home_controller.dart';

import '../../helpers/access_fixtures.dart';

class _CountingRepository implements EmployeeHomeRepository {
  final _delegate = MockEmployeeHomeRepository(delay: Duration.zero);
  int loads = 0;

  @override
  Future<EmployeeHomeSummary> getEmployeeHomeSummary({
    required UserAccessContext access,
    bool requestLocationPermission = false,
  }) {
    loads++;
    return _delegate.getEmployeeHomeSummary(access: access);
  }

  @override
  Future<EmployeeAttendancePolicy> getAttendancePolicy({
    required UserAccessContext access,
  }) => _delegate.getAttendancePolicy(access: access);

  @override
  Future<EmployeeHomeSummary> recordAttendanceAction({
    required UserAccessContext access,
    required AttendanceAction action,
    EmployeeAttendancePolicy? policy,
    String? selfieLocalPath,
  }) => _delegate.recordAttendanceAction(access: access, action: action);
}

void main() {
  late _CountingRepository repository;
  late DateTime now;
  late EmployeeHomeController controller;

  setUp(() {
    repository = _CountingRepository();
    now = DateTime(2026, 11, 20, 9);
    controller = EmployeeHomeController(repository: repository, now: () => now);
  });

  tearDown(() => controller.dispose());

  test('the first visit loads normally', () async {
    await controller.openHome(access: employeeAccess());

    expect(repository.loads, 1);
    expect(controller.summary, isNotNull);
  });

  test('a quick return visit reuses the loaded summary', () async {
    await controller.openHome(access: employeeAccess());
    now = now.add(const Duration(seconds: 10));

    final statuses = <EmployeeHomeStatus>[];
    controller.addListener(() => statuses.add(controller.status));
    await controller.openHome(access: employeeAccess());

    expect(repository.loads, 1);
    expect(statuses, isEmpty);
    expect(controller.status, EmployeeHomeStatus.loaded);
  });

  test('an older summary stays visible while it refreshes quietly', () async {
    await controller.openHome(access: employeeAccess());
    now = now.add(EmployeeHomeController.freshFor);

    final statuses = <EmployeeHomeStatus>[];
    controller.addListener(() => statuses.add(controller.status));
    await controller.openHome(access: employeeAccess());

    expect(repository.loads, 2);
    // Never flips to loading, so the screen does not swap in a spinner.
    expect(statuses, isNot(contains(EmployeeHomeStatus.loading)));
    expect(controller.summary, isNotNull);
  });

  test('a different user does not see the previous summary', () async {
    await controller.openHome(access: employeeAccess());
    controller.reset();

    final statuses = <EmployeeHomeStatus>[];
    controller.addListener(() => statuses.add(controller.status));
    await controller.openHome(access: employeeAccess());

    expect(repository.loads, 2);
    expect(statuses.first, EmployeeHomeStatus.loading);
  });

  test('pull to refresh still reloads regardless of freshness', () async {
    await controller.openHome(access: employeeAccess());

    await controller.loadHomeSummary(access: employeeAccess());

    expect(repository.loads, 2);
  });
}

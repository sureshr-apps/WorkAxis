import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/employee_home/data/mock_employee_home_repository.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_attendance_policy.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_attendance_state.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_home_summary.dart';
import 'package:workaxis/features/employee_home/domain/repositories/employee_home_repository.dart';
import 'package:workaxis/features/employee_home/presentation/controllers/employee_home_controller.dart';

import '../../helpers/access_fixtures.dart';

/// Streams the punch controls, then optionally fails like a broken optional read.
class _ProgressiveRepository
    implements EmployeeHomeRepository, ProgressiveEmployeeHomeRepository {
  _ProgressiveRepository({required this.failBeforeFirst});

  final bool failBeforeFirst;
  final _delegate = MockEmployeeHomeRepository(delay: Duration.zero);

  @override
  Stream<EmployeeHomeSummary> loadHomeSummaries({
    required UserAccessContext access,
    required bool requestLocationPermission,
  }) async* {
    if (failBeforeFirst) throw StateError('critical read failed');
    yield await _delegate.getEmployeeHomeSummary(access: access);
    throw StateError('optional details failed');
  }

  @override
  Future<EmployeeHomeSummary> getEmployeeHomeSummary({
    required UserAccessContext access,
    bool requestLocationPermission = false,
  }) => _delegate.getEmployeeHomeSummary(access: access);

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
  group('Employee Home progressive loading failures', () {
    test(
      'an optional-details failure keeps the loaded punch controls',
      () async {
        final controller = EmployeeHomeController(
          repository: _ProgressiveRepository(failBeforeFirst: false),
        );

        await controller.loadHomeSummary(access: employeeAccess());

        expect(controller.status, EmployeeHomeStatus.loaded);
        expect(controller.summary, isNotNull);
        expect(controller.errorMessage, isNull);
      },
    );

    test('a failure before the first summary shows the error state', () async {
      final controller = EmployeeHomeController(
        repository: _ProgressiveRepository(failBeforeFirst: true),
      );

      await controller.loadHomeSummary(access: employeeAccess());

      expect(controller.status, EmployeeHomeStatus.error);
      expect(controller.summary, isNull);
      expect(controller.errorMessage, isNotNull);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/payroll/domain/services/payslip_audience.dart';

void main() {
  test('Org Admins can open employee and Branch Manager payslips', () {
    expect(
      PayslipAudience.canView(UserRole.orgAdmin, UserRole.employee),
      isTrue,
    );
    expect(
      PayslipAudience.canView(UserRole.orgAdmin, UserRole.branchManager),
      isTrue,
    );
    expect(
      PayslipAudience.canView(UserRole.orgAdmin, UserRole.orgAdmin),
      isFalse,
    );
    expect(PayslipAudience.includesManagers(UserRole.orgAdmin), isTrue);
  });

  test('Branch Managers open employee payslips only', () {
    expect(
      PayslipAudience.canView(UserRole.branchManager, UserRole.employee),
      isTrue,
    );
    expect(
      PayslipAudience.canView(UserRole.branchManager, UserRole.branchManager),
      isFalse,
    );
    expect(PayslipAudience.includesManagers(UserRole.branchManager), isFalse);
    expect(
      PayslipAudience.canView(UserRole.employee, UserRole.employee),
      isFalse,
    );
  });
}

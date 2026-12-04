import 'package:workaxis/features/authentication/domain/models/user_role.dart';

/// Whose payslips a manager may open. The server enforces the same rule.
abstract final class PayslipAudience {
  /// Org Admins see employees and Branch Managers; a Branch Manager sees the
  /// employees of their active branch, never another manager.
  static bool canView(UserRole viewer, UserRole member) => switch (viewer) {
    UserRole.orgAdmin =>
      member == UserRole.employee || member == UserRole.branchManager,
    UserRole.branchManager => member == UserRole.employee,
    _ => false,
  };

  /// Whether [viewer] can pick Branch Managers as well as employees.
  static bool includesManagers(UserRole viewer) => viewer == UserRole.orgAdmin;
}

import 'package:workaxis/core/errors/app_exceptions.dart';
import 'package:workaxis/features/access/domain/models/branch_summary.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/leaves/domain/models/leave_queue.dart';
import 'package:workaxis/features/leaves/domain/models/leave_request.dart';

/// An authorized read of one [LeaveQueue]. [branch] is the active branch for
/// [LeaveQueue.branchEmployees] and null otherwise.
class LeaveReadScope {
  const LeaveReadScope(this.queue, {this.branch});

  final LeaveQueue queue;
  final BranchSummary? branch;
}

/// Shared client-side scope checks for the mock and SQL repositories.
/// The server repeats each authorization check using its SQL-resolved actor.
class LeaveScope {
  const LeaveScope();

  LeaveReadScope forRead(
    UserAccessContext access,
    String? activeBranchId,
    LeaveQueue queue,
  ) {
    _requireOrganization(access);
    final role = access.user.role;
    if (role == UserRole.platformOwner || role == UserRole.platformAdmin) {
      throw const AccessDeniedException(
        'Platform users do not have customer leave scope.',
      );
    }
    if (!queue.isAvailableTo(role)) {
      throw AccessDeniedException(
        'Role ${role.name} cannot read the ${queue.name} leave queue.',
      );
    }
    if (queue != LeaveQueue.branchEmployees) return LeaveReadScope(queue);
    final id = activeBranchId ?? access.activeBranch?.branchId;
    if (id == null) {
      throw const BranchAuthorizationException(
        'Branch Manager has no active branch.',
        userMessage: 'Select a branch to review leave requests.',
      );
    }
    return LeaveReadScope(queue, branch: _assigned(access, id));
  }

  /// Any customer member of the organization (leave types are shared).
  void assertMember(UserAccessContext access) {
    _requireOrganization(access);
    if (access.user.role.isPlatformLevel) {
      throw const AccessDeniedException(
        'Platform users do not have customer leave scope.',
      );
    }
  }

  /// An Employee or Branch Manager acting on their own leave (e.g. a draft
  /// preview, which needs no branch).
  void assertApplicant(UserAccessContext access) {
    _requireOrganization(access);
    final role = access.user.role;
    if (role != UserRole.employee && role != UserRole.branchManager) {
      throw const AccessDeniedException(
        'Only employees and Branch Managers may apply for leave.',
      );
    }
  }

  BranchSummary forSubmit(
    UserAccessContext access, {
    String? branchId,
    String? activeBranchId,
  }) {
    assertApplicant(access);
    final role = access.user.role;
    final contextBranch = activeBranchId ?? access.activeBranch?.branchId;
    final id = role == UserRole.branchManager
        ? contextBranch
        : branchId ??
              contextBranch ??
              (access.activeAssignedBranches.length == 1
                  ? access.activeAssignedBranches.single.id
                  : null);
    if (id == null) {
      throw const BranchAuthorizationException(
        'No branch selected for leave application.',
        userMessage: 'Select a branch before applying for leave.',
      );
    }
    if (role == UserRole.branchManager && branchId != null && branchId != id) {
      throw const BranchAuthorizationException(
        'Leave request must use the active branch.',
      );
    }
    final branch = _assigned(access, id);
    if (!branch.isActive) {
      throw const BranchAuthorizationException('Branch is not active.');
    }
    return branch;
  }

  BranchSummary forReview(
    UserAccessContext access, {
    required String? activeBranchId,
    required LeaveRequest request,
  }) {
    final organizationId = _requireOrganization(access);
    if (request.organizationId != organizationId) {
      throw const AccessDeniedException(
        'Leave request belongs to another organization.',
      );
    }
    switch (access.user.role) {
      case UserRole.orgAdmin:
        return _assigned(access, request.branchId);
      case UserRole.branchManager:
        if (request.applicantRole != UserRole.employee) {
          throw const AccessDeniedException(
            'Only Organization Admins may review a Branch Manager leave request.',
          );
        }
        final active = activeBranchId ?? access.activeBranch?.branchId;
        if (active == null || active != request.branchId) {
          throw const BranchAuthorizationException(
            'Leave request is outside the active branch.',
            userMessage: 'This leave request belongs to a different branch.',
          );
        }
        return _assigned(access, request.branchId);
      case UserRole.employee:
      case UserRole.platformOwner:
      case UserRole.platformAdmin:
        throw const AccessDeniedException(
          'Only managers may review leave requests.',
        );
    }
  }

  void assertCanEditPending(
    UserAccessContext access,
    LeaveRequest request, {
    String? activeBranchId,
  }) {
    if (request.applicantUid != access.user.id ||
        request.status != LeaveStatus.pending) {
      throw const AccessDeniedException(
        'Only the applicant may edit a pending leave request.',
      );
    }
    forSubmit(
      access,
      branchId: request.branchId,
      activeBranchId: activeBranchId,
    );
  }

  String _requireOrganization(UserAccessContext access) {
    final id = access.organization?.id;
    if (id == null || id.isEmpty) {
      throw const AccessDeniedException('No organization context.');
    }
    return id;
  }

  BranchSummary _assigned(UserAccessContext access, String id) {
    final branch = access.assignedBranches.where((b) => b.id == id).firstOrNull;
    if (branch == null) {
      throw const BranchAuthorizationException(
        'Branch is outside the assigned set.',
      );
    }
    return branch;
  }

  DateTime effectiveStartAt(LeaveRequest request) =>
      request.shiftStartAt?.toLocal() ??
      DateTime(
        request.startDate.year,
        request.startDate.month,
        request.startDate.day,
      );

  void assertCanDeleteFuture(
    UserAccessContext access,
    LeaveRequest request, {
    String? activeBranchId,
    required DateTime today,
  }) {
    assertApplicant(access);
    final organizationId = _requireOrganization(access);
    if (request.organizationId != organizationId ||
        request.applicantUid != access.user.id ||
        request.applicantRole != access.user.role) {
      throw const AccessDeniedException(
        'You can only delete your own leave requests.',
      );
    }
    if (access.user.role == UserRole.branchManager &&
        (activeBranchId ?? access.activeBranch?.branchId) != request.branchId) {
      throw const BranchAuthorizationException(
        'Switch to the request branch to delete this leave.',
      );
    }
    if (!today.isBefore(effectiveStartAt(request)) ||
        request.status == LeaveStatus.rejected) {
      throw const AccessDeniedException(
        'Only pending or approved leave before its shift start time can be deleted.',
      );
    }
  }

  void assertCanShortenApproved(
    UserAccessContext access,
    LeaveRequest request, {
    String? activeBranchId,
    required DateTime newEndDate,
    required DateTime today,
  }) {
    assertApplicant(access);
    final organizationId = _requireOrganization(access);
    if (request.organizationId != organizationId ||
        request.applicantUid != access.user.id ||
        request.applicantRole != access.user.role) {
      throw const AccessDeniedException('You can only shorten your own leave.');
    }
    if (access.user.role == UserRole.branchManager &&
        (activeBranchId ?? access.activeBranch?.branchId) != request.branchId) {
      throw const BranchAuthorizationException(
        'Switch to the request branch to shorten this leave.',
      );
    }
    if (request.status != LeaveStatus.approved) {
      throw const AccessDeniedException(
        'Only approved leave requests can be shortened.',
      );
    }
    if (today.isBefore(effectiveStartAt(request))) {
      throw const AccessDeniedException(
        'You can only end a leave early after its shift start time.',
      );
    }
    final start = DateTime(
      request.startDate.year,
      request.startDate.month,
      request.startDate.day,
    );
    final end = DateTime(
      request.endDate.year,
      request.endDate.month,
      request.endDate.day,
    );
    final nextEnd = DateTime(newEndDate.year, newEndDate.month, newEndDate.day);
    final currentDay = DateTime(today.year, today.month, today.day);
    final yesterday = currentDay.subtract(const Duration(days: 1));
    if (end.isBefore(currentDay)) {
      throw const AccessDeniedException('This leave has already ended.');
    }
    if (nextEnd.isBefore(start) || !nextEnd.isBefore(end)) {
      throw const AccessDeniedException(
        'New end date must be on or after start date and before current end date.',
      );
    }
    if (nextEnd.isBefore(yesterday)) {
      throw const AccessDeniedException('Past leave days cannot be removed.');
    }
  }
}

import 'package:workaxis/core/errors/app_exceptions.dart';
import 'package:workaxis/core/errors/validation_exception.dart';
import 'package:workaxis/core/ids/request_ids.dart';
import 'package:workaxis/core/pagination/page_result.dart';
import 'package:workaxis/core/time/clock.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/authentication/domain/models/account_status.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/employees/domain/models/organization_member.dart';
import 'package:workaxis/features/employees/domain/repositories/organization_members_repository.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request_draft.dart';
import 'package:workaxis/features/overtime/domain/repositories/overtime_repository.dart';
import 'package:workaxis/features/overtime/domain/services/overtime_actions.dart';

/// In-memory [OvertimeRepository] for demo mode and tests. It applies the
/// server's rules that matter to the screens: the window must start in the
/// future, windows of one employee cannot overlap, the other side answers,
/// and nothing changes once a window has started.
class MockOvertimeRepository implements OvertimeRepository {
  MockOvertimeRepository({
    required this.members,
    Now? now,
    this.delay = const Duration(milliseconds: 120),
    List<OvertimeRequest>? seed,
  }) : _now = now ?? systemNow {
    _requests = List.of(seed ?? _demoRequests(_now()));
  }

  final OrganizationMembersRepository members;
  final Duration delay;
  final Now _now;
  late List<OvertimeRequest> _requests;

  @override
  Future<PageResult<OvertimeRequest>> getRequestsPage({
    required UserAccessContext access,
    String? activeBranchId,
    OvertimeRequestStatus? status,
    int offset = 0,
    int limit = defaultPageSize,
  }) async {
    await Future<void>.delayed(delay);
    final organizationId = _organizationOf(access);
    final visible =
        _requests
            .map(_withDerivedStatus)
            .where((r) => r.organizationId == organizationId)
            .where((r) => status == null || r.status == status)
            .where((r) => _canSee(access, activeBranchId, r))
            .toList()
          ..sort(_byUrgency);
    final end = (offset + limit).clamp(0, visible.length);
    return PageResult(
      items: visible.sublist(offset.clamp(0, visible.length), end),
      total: visible.length,
      offset: offset,
    );
  }

  @override
  Future<OvertimeRequest> createRequest({
    required UserAccessContext access,
    String? activeBranchId,
    required OvertimeRequestDraft draft,
  }) async {
    await Future<void>.delayed(delay);
    final organizationId = _organizationOf(access);
    final role = access.user.role;
    if (!draft.endAt.isAfter(draft.startAt)) {
      throw ValidationException('The end must be after the start.');
    }
    if (!draft.startAt.isAfter(_now())) {
      throw ValidationException('Overtime has to start in the future.');
    }
    final branch = access.activeAssignedBranches
        .where((b) => b.id == draft.branchId)
        .firstOrNull;
    if (branch == null) {
      throw const AccessDeniedException('Branch not found or access denied.');
    }
    final (employeeUid, employeeName, employeeMemberId) = switch (role) {
      UserRole.employee => (access.user.id, access.user.name, access.user.id),
      _ => await _employee(access, draft, activeBranchId),
    };
    final overlaps = _requests
        .map(_withDerivedStatus)
        .where((r) => r.employeeUid == employeeUid)
        .where(
          (r) =>
              r.status == OvertimeRequestStatus.pending ||
              r.status == OvertimeRequestStatus.accepted,
        )
        .any(
          (r) =>
              r.startAt.isBefore(draft.endAt) && r.endAt.isAfter(draft.startAt),
        );
    if (overlaps) {
      throw ValidationException(
        'This overlaps another overtime request for the employee.',
      );
    }
    final request = OvertimeRequest(
      id: RequestIds.uuidV4(),
      organizationId: organizationId,
      branchId: branch.id,
      branchName: branch.name,
      employeeMemberId: employeeMemberId,
      employeeUid: employeeUid,
      employeeName: employeeName,
      startAt: draft.startAt,
      endAt: draft.endAt,
      reason: draft.reason.trim(),
      status: OvertimeRequestStatus.pending,
      initiatedBy: role == UserRole.employee
          ? OvertimeInitiator.employee
          : OvertimeInitiator.manager,
      requestedByUid: access.user.id,
      requestedByName: access.user.name,
      requestedByRole: role,
      createdAt: _now(),
      updatedAt: _now(),
    );
    _requests = [request, ..._requests];
    return request;
  }

  @override
  Future<OvertimeRequest> respond({
    required UserAccessContext access,
    String? activeBranchId,
    required String requestId,
    required OvertimeResponse response,
    String? note,
  }) async {
    await Future<void>.delayed(delay);
    final request = _find(access, activeBranchId, requestId);
    final allowed = OvertimeActions.canRespond(
      request: request,
      role: access.user.role,
      uid: access.user.id,
      now: _now(),
    );
    if (!allowed) {
      throw ValidationException(
        request.status == OvertimeRequestStatus.expired ||
                !_now().isBefore(request.startAt)
            ? 'This request can no longer be answered: its window has started.'
            : 'This request is not waiting for your answer.',
      );
    }
    final trimmed = note?.trim();
    return _replace(
      request,
      status: response == OvertimeResponse.accept
          ? OvertimeRequestStatus.accepted
          : OvertimeRequestStatus.declined,
      responder: access,
      note: trimmed == null || trimmed.isEmpty ? null : trimmed,
    );
  }

  @override
  Future<OvertimeRequest> cancel({
    required UserAccessContext access,
    String? activeBranchId,
    required String requestId,
  }) async {
    await Future<void>.delayed(delay);
    final request = _find(access, activeBranchId, requestId);
    final allowed = OvertimeActions.canCancel(
      request: request,
      role: access.user.role,
      uid: access.user.id,
      now: _now(),
    );
    if (!allowed) {
      throw ValidationException(
        'This request can no longer be cancelled: it is closed or has started.',
      );
    }
    return _replace(
      request,
      status: OvertimeRequestStatus.cancelled,
      responder: access,
    );
  }

  OvertimeRequest _replace(
    OvertimeRequest request, {
    required OvertimeRequestStatus status,
    required UserAccessContext responder,
    String? note,
  }) {
    final updated = OvertimeRequest(
      id: request.id,
      organizationId: request.organizationId,
      branchId: request.branchId,
      branchName: request.branchName,
      employeeMemberId: request.employeeMemberId,
      employeeUid: request.employeeUid,
      employeeName: request.employeeName,
      startAt: request.startAt,
      endAt: request.endAt,
      reason: request.reason,
      status: status,
      initiatedBy: request.initiatedBy,
      requestedByUid: request.requestedByUid,
      requestedByName: request.requestedByName,
      requestedByRole: request.requestedByRole,
      respondedByUid: responder.user.id,
      respondedByName: responder.user.name,
      respondedAt: _now(),
      responseNote: note,
      createdAt: request.createdAt,
      updatedAt: _now(),
    );
    _requests = [for (final r in _requests) r.id == request.id ? updated : r];
    return updated;
  }

  OvertimeRequest _find(
    UserAccessContext access,
    String? activeBranchId,
    String requestId,
  ) {
    final organizationId = _organizationOf(access);
    final found = _requests
        .where((r) => r.id == requestId && r.organizationId == organizationId)
        .map(_withDerivedStatus)
        .where((r) => _canSee(access, activeBranchId, r))
        .firstOrNull;
    if (found == null) {
      throw const NotFoundException('Overtime request not found.');
    }
    return found;
  }

  /// Like the server, a pending request whose window started has expired.
  OvertimeRequest _withDerivedStatus(OvertimeRequest request) =>
      request.status == OvertimeRequestStatus.pending &&
          !_now().isBefore(request.startAt)
      ? request.copyWith(status: OvertimeRequestStatus.expired)
      : request;

  bool _canSee(
    UserAccessContext access,
    String? activeBranchId,
    OvertimeRequest request,
  ) => switch (access.user.role) {
    UserRole.employee => request.employeeUid == access.user.id,
    UserRole.orgAdmin => true,
    UserRole.branchManager =>
      activeBranchId != null && request.branchId == activeBranchId,
    _ => false,
  };

  /// Pending first (soonest window first), then the rest newest window first.
  static int _byUrgency(OvertimeRequest a, OvertimeRequest b) {
    final aPending = a.status == OvertimeRequestStatus.pending;
    final bPending = b.status == OvertimeRequestStatus.pending;
    if (aPending != bPending) return aPending ? -1 : 1;
    return aPending
        ? a.startAt.compareTo(b.startAt)
        : b.startAt.compareTo(a.startAt);
  }

  String _organizationOf(UserAccessContext access) {
    final id = access.organization?.id ?? access.user.organizationId;
    if (id == null || id.isEmpty || !access.user.role.isCustomerLevel) {
      throw const AccessDeniedException('Organization context is required.');
    }
    return id;
  }

  Future<(String, String, String)> _employee(
    UserAccessContext access,
    OvertimeRequestDraft draft,
    String? activeBranchId,
  ) async {
    final employees = <OrganizationMember>[];
    var offset = 0;
    while (employees.length < 1000) {
      final page = await members.getMembersPage(
        access: access,
        activeBranchId: access.user.role == UserRole.branchManager
            ? activeBranchId
            : null,
        role: UserRole.employee,
        status: AccountStatus.active,
        offset: offset,
        limit: 100,
      );
      employees.addAll(page.items);
      if (!page.hasMore) break;
      offset = page.nextOffset;
    }
    final employee = employees
        .where(
          (m) =>
              m.id == draft.employeeMemberId &&
              m.branchIds.contains(draft.branchId) &&
              m.authUid != null,
        )
        .firstOrNull;
    if (employee == null) {
      throw ValidationException('Choose an active employee at this branch.');
    }
    return (employee.authUid!, employee.fullName, employee.id);
  }

  /// Demo data: an offer waiting for the employee, a request waiting for a
  /// manager, an accepted window and a declined one.
  static List<OvertimeRequest> _demoRequests(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    DateTime at(int days, int hour) =>
        DateTime(today.year, today.month, today.day + days, hour);
    OvertimeRequest request(
      String id,
      OvertimeRequestStatus status,
      OvertimeInitiator by,
      DateTime start,
      String reason,
    ) {
      final fromEmployee = by == OvertimeInitiator.employee;
      return OvertimeRequest(
        id: id,
        organizationId: 'org-acme',
        branchId: 'br-01',
        branchName: 'Downtown Flagship',
        employeeMemberId: 'user-emp-01',
        employeeUid: 'user-emp-01',
        employeeName: 'Sarah Connor',
        startAt: start,
        endAt: start.add(const Duration(hours: 2)),
        reason: reason,
        status: status,
        initiatedBy: by,
        requestedByUid: fromEmployee ? 'user-emp-01' : 'user-bm-01',
        requestedByName: fromEmployee ? 'Sarah Connor' : 'Branch Manager',
        requestedByRole: fromEmployee
            ? UserRole.employee
            : UserRole.branchManager,
        createdAt: now,
        updatedAt: now,
      );
    }

    return [
      request(
        'ot-demo-offered',
        OvertimeRequestStatus.pending,
        OvertimeInitiator.manager,
        at(1, 18),
        'Stock count before the audit.',
      ),
      request(
        'ot-demo-asked',
        OvertimeRequestStatus.pending,
        OvertimeInitiator.employee,
        at(2, 18),
        'Finish the month-end reconciliation.',
      ),
      request(
        'ot-demo-accepted',
        OvertimeRequestStatus.accepted,
        OvertimeInitiator.manager,
        at(3, 19),
        'Cover the evening delivery.',
      ),
      request(
        'ot-demo-declined',
        OvertimeRequestStatus.declined,
        OvertimeInitiator.manager,
        at(-2, 18),
        'Unplanned inventory check.',
      ),
    ];
  }
}

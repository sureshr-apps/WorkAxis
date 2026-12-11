import 'package:flutter/material.dart';
import 'package:workaxis/core/ids/request_ids.dart';
import 'package:workaxis/core/time/business_time.dart';
import 'package:workaxis/core/errors/user_message.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/attendance/domain/models/attendance_entry.dart';
import 'package:workaxis/features/attendance/domain/models/group_attendance_request.dart';
import 'package:workaxis/features/attendance/domain/services/group_attendance_eligibility.dart';
import 'package:workaxis/features/authentication/domain/models/account_status.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/employees/domain/models/organization_member.dart';
import 'package:workaxis/features/employees/domain/repositories/organization_members_repository.dart';

/// UI state and submission logic of the group check-in dialog.
class GroupAttendanceFormController extends ChangeNotifier {
  GroupAttendanceFormController({
    required this.access,
    required this.membersRepository,
    required this.existingEntries,
    required this.onSubmit,
    required DateTime initialDate,
    String? initialBranchId,
    this.failureMessage,
  }) : _selectedDate = initialDate,
       _branchId =
           initialBranchId ??
           (access.assignedBranches.isNotEmpty
               ? access.assignedBranches.first.id
               : null);

  static const shifts = ['Morning Shift', 'Afternoon Shift', 'Night Shift'];
  static const maxAttendees = GroupAttendanceRequest.maxAttendees;
  static const _eligibility = GroupAttendanceEligibility();

  final UserAccessContext access;
  final OrganizationMembersRepository membersRepository;
  final List<AttendanceEntry> existingEntries;
  final Future<bool> Function(GroupAttendanceRequest request) onSubmit;

  /// Reads the failure reason the owner recorded when [onSubmit] returned false.
  final String? Function()? failureMessage;

  final TextEditingController noteController = TextEditingController();

  String? _branchId;
  final DateTime _selectedDate;
  late final Set<String> _recordedIds = {
    for (final entry in existingEntries)
      if (_eligibility.isRecorded(entry, _selectedDate)) entry.employeeId,
  };
  TimeOfDay _time = const TimeOfDay(hour: 8, minute: 30);
  String _shift = shifts.first;
  AttendanceStatus _status = AttendanceStatus.present;
  List<OrganizationMember> _members = const [];
  final Set<String> _selectedIds = {};
  bool _isLoadingMembers = true;
  bool _isLoadingMore = false;
  bool _hasMoreMembers = false;
  int _nextOffset = 0;
  bool _isSubmitting = false;
  String? _errorMessage;
  String _searchQuery = '';
  int _loadToken = 0;
  final String _requestId = RequestIds.uuidV4();
  bool _disposed = false;

  String? get branchId => _branchId;
  TimeOfDay get time => _time;
  String get shift => _shift;
  AttendanceStatus get status => _status;
  bool get isLoadingMembers => _isLoadingMembers;
  bool get isLoadingMore => _isLoadingMore;
  bool get hasMoreMembers => _hasMoreMembers;
  bool get isSubmitting => _isSubmitting;
  String? get errorMessage => _errorMessage;
  int get selectedCount => _selectedIds.length;
  int get memberCount => _members.length;
  bool get isSelectionFull => selectedCount >= maxAttendees;
  bool isSelected(OrganizationMember member) =>
      _selectedIds.contains(member.id);

  /// Whether [member] already has a check-in on the selected day.
  bool isRecorded(OrganizationMember member) =>
      _recordedIds.contains(_eligibility.attendanceId(member));

  /// Roster rows matching the search box.
  List<OrganizationMember> get visibleMembers {
    if (_searchQuery.isEmpty) return _members;
    return _members
        .where(
          (m) =>
              m.fullName.toLowerCase().contains(_searchQuery) ||
              m.username.toLowerCase().contains(_searchQuery),
        )
        .toList(growable: false);
  }

  Future<void> loadMembers() async {
    _members = const [];
    _selectedIds.clear();
    _hasMoreMembers = false;
    _nextOffset = 0;
    _isLoadingMore = false;
    await _loadPage(append: false);
  }

  Future<void> loadMoreMembers() async {
    if (_isLoadingMembers || _isLoadingMore || !_hasMoreMembers) return;
    await _loadPage(append: true);
  }

  Future<void> _loadPage({required bool append}) async {
    final token = ++_loadToken;
    _isLoadingMembers = !append;
    _isLoadingMore = append;
    _errorMessage = null;
    _notify();
    try {
      final page = await membersRepository.staffChoices(
        access: access,
        branchId: _branchId,
        role: UserRole.employee,
        status: AccountStatus.active,
        offset: _nextOffset,
        limit: 100,
      );
      if (_disposed || token != _loadToken) return;
      final loaded = {for (final member in _members) member.id};
      final additions = _eligibility.eligibleMembers(
        page.items,
        branchId: _branchId,
      );
      _members = [
        ..._members,
        ...additions.where((member) => loaded.add(member.id)),
      ];
      _hasMoreMembers = page.hasMore;
      _nextOffset = page.nextOffset;
      if (!append) {
        _selectedIds.addAll(
          _members
              .where((m) => !isRecorded(m))
              .take(maxAttendees)
              .map((m) => m.id),
        );
      }
    } catch (e, st) {
      if (_disposed || token != _loadToken) return;
      _errorMessage = userMessageFor(
        e,
        st,
        fallback: 'Could not load branch employee roster.',
      );
    }
    _isLoadingMembers = false;
    _isLoadingMore = false;
    _notify();
  }

  void selectBranch(String id) {
    _branchId = id;
    loadMembers();
  }

  void setTime(TimeOfDay value) {
    _time = value;
    _notify();
  }

  void setShift(String value) {
    _shift = value;
    _notify();
  }

  void setStatus(AttendanceStatus value) {
    _status = value;
    _notify();
  }

  void setSearch(String query) {
    _searchQuery = query.trim().toLowerCase();
    _notify();
  }

  void toggle(OrganizationMember member, bool selected) {
    if (selected && (isSelectionFull || isRecorded(member))) return;
    selected ? _selectedIds.add(member.id) : _selectedIds.remove(member.id);
    _notify();
  }

  void selectAllUnrecorded() {
    for (final m in _members.where((m) => !isRecorded(m))) {
      if (isSelectionFull) break;
      _selectedIds.add(m.id);
    }
    _notify();
  }

  void clearSelection() {
    _selectedIds.clear();
    _notify();
  }

  /// Submits the batch. Returns true only when it was recorded; otherwise
  /// [errorMessage] explains why.
  Future<bool> submit() async {
    if (_isLoadingMembers || _isSubmitting) return false;
    final branch = _branchId;
    if (branch == null) {
      _errorMessage = 'Please select a branch.';
      _notify();
      return false;
    }
    if (_selectedIds.isEmpty) {
      _errorMessage = 'Select at least one employee.';
      _notify();
      return false;
    }
    final attendees = _members
        .where((m) => _selectedIds.contains(m.id))
        .map(
          (m) => GroupAttendanceAttendee(
            employeeId: _eligibility.attendanceId(m),
            employeeName: m.fullName,
          ),
        )
        .toList();
    final note = noteController.text.trim();
    final request = GroupAttendanceRequest(
      branchId: branch,
      workDate: _selectedDate,
      requestId: _requestId,
      checkInAt: BusinessTime.startOfDay(_selectedDate)
          .add(Duration(hours: _time.hour, minutes: _time.minute)),
      attendees: attendees,
      shiftName: _shift,
      status: _status,
      note: note.isEmpty ? null : note,
    );

    _isSubmitting = true;
    _errorMessage = null;
    _notify();
    var success = false;
    try {
      success = await onSubmit(request);
      if (!success) {
        _errorMessage =
            failureMessage?.call() ??
            'Could not record group attendance. Try again.';
      }
    } catch (e, st) {
      _errorMessage = userMessageFor(
        e,
        st,
        fallback: 'Could not record group attendance. Try again.',
      );
    }
    _isSubmitting = false;
    _notify();
    return success;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    noteController.dispose();
    super.dispose();
  }
}

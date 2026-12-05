import 'package:flutter/material.dart';
import 'package:workaxis/core/errors/user_message.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/authentication/domain/models/account_status.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/employees/domain/models/organization_member.dart';
import 'package:workaxis/features/employees/domain/repositories/organization_members_repository.dart';

/// Lets a manager pick one of the active employees of [branchId] (with
/// sign-in access) to ask for overtime. Reloads when the branch changes.
class OvertimeEmployeePicker extends StatefulWidget {
  const OvertimeEmployeePicker({
    super.key,
    required this.access,
    required this.branchId,
    required this.membersRepository,
    required this.selectedMemberId,
    required this.onChanged,
    this.enabled = true,
    this.errorText,
  });

  final UserAccessContext access;
  final String? branchId;
  final OrganizationMembersRepository membersRepository;
  final String? selectedMemberId;
  final ValueChanged<String?> onChanged;
  final bool enabled;
  final String? errorText;

  @override
  State<OvertimeEmployeePicker> createState() => _OvertimeEmployeePickerState();
}

class _OvertimeEmployeePickerState extends State<OvertimeEmployeePicker> {
  List<OrganizationMember> _employees = const [];
  bool _loading = false;
  String? _loadError;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant OvertimeEmployeePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.branchId != widget.branchId) _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final branchId = widget.branchId;
    if (branchId == null) {
      setState(() {
        _employees = const [];
        _loading = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _loadError = null;
      _employees = const [];
    });
    try {
      final employees = <OrganizationMember>[];
      var offset = 0;
      while (employees.length < 1000) {
        final page = await widget.membersRepository.getMembersPage(
          access: widget.access,
          activeBranchId: widget.access.user.role == UserRole.branchManager
              ? branchId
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
      if (!mounted || generation != _generation) return;
      setState(() {
        _employees =
            employees
                .where(
                  (m) => m.branchIds.contains(branchId) && m.authUid != null,
                )
                .toList()
              ..sort((a, b) => a.fullName.compareTo(b.fullName));
        _loading = false;
      });
    } catch (error, stackTrace) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loadError = userMessageFor(
          error,
          stackTrace,
          fallback: 'The employee list could not be loaded. Try again.',
        );
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = _employees.any((m) => m.id == widget.selectedMemberId)
        ? widget.selectedMemberId
        : null;
    final helper = _loading
        ? 'Loading employees…'
        : _loadError ??
              (_employees.isEmpty
                  ? 'No active employees with sign-in access at this branch.'
                  : null);
    return DropdownButtonFormField<String>(
      // Rebuilt when the branch or list changes: the field keeps its own value.
      key: ValueKey('${widget.branchId}|$selected|${_employees.length}'),
      initialValue: selected,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: 'Employee',
        helperText: helper,
        errorText: widget.errorText,
      ),
      items: [
        for (final employee in _employees)
          DropdownMenuItem(
            value: employee.id,
            child: Text(employee.fullName, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: widget.enabled && !_loading ? widget.onChanged : null,
    );
  }
}

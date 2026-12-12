import 'dart:async';

import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/widgets/app_button.dart';
import 'package:workaxis/core/widgets/app_text_field.dart';
import 'package:workaxis/core/widgets/error_state.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/authentication/domain/models/account_status.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/employees/domain/models/organization_member.dart';
import 'package:workaxis/features/employees/domain/repositories/organization_members_repository.dart';

Future<OrganizationMember?> showStaffPicker(
  BuildContext context, {
  required OrganizationMembersRepository repository,
  required UserAccessContext access,
  required bool includeManagers,
  String? branchId,
  bool activeOnly = true,
  bool requireSignIn = false,
}) => showDialog<OrganizationMember>(
  context: context,
  builder: (_) => _StaffPicker(
    repository: repository,
    access: access,
    roles: [UserRole.employee, if (includeManagers) UserRole.branchManager],
    branchId: branchId,
    activeOnly: activeOnly,
    requireSignIn: requireSignIn,
  ),
);

class StaffPickerField extends StatelessWidget {
  const StaffPickerField({
    super.key,
    required this.label,
    required this.onTap,
    this.value,
    this.error,
  });

  final String label;
  final String? value;
  final String? error;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      onTap: onTap,
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          errorText: error,
          enabled: onTap != null,
          suffixIcon: const Icon(Icons.search),
        ),
        child: Text(
          value ?? 'Select $label',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.bodyMedium.copyWith(
            color: value == null ? AppColors.textMuted : AppColors.onSurface,
          ),
        ),
      ),
    ),
  );
}

class _StaffPicker extends StatefulWidget {
  const _StaffPicker({
    required this.repository,
    required this.access,
    required this.roles,
    required this.branchId,
    required this.activeOnly,
    required this.requireSignIn,
  });

  final OrganizationMembersRepository repository;
  final UserAccessContext access;
  final List<UserRole> roles;
  final String? branchId;
  final bool activeOnly;
  final bool requireSignIn;

  @override
  State<_StaffPicker> createState() => _StaffPickerState();
}

class _StaffPickerState extends State<_StaffPicker> {
  final _search = TextEditingController();
  final _members = <OrganizationMember>[];
  Timer? _debounce;
  int _generation = 0;
  int _roleIndex = 0;
  int _offset = 0;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _searchChanged(String _) {
    _debounce?.cancel();
    setState(() {
      _generation++;
      _roleIndex = 0;
      _offset = 0;
      _failed = false;
      _loading = true;
      _members.clear();
    });
    _debounce = Timer(const Duration(milliseconds: 250), _load);
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      while (_roleIndex < widget.roles.length) {
        final page = await widget.repository.staffChoices(
          access: widget.access,
          branchId: widget.branchId,
          query: _search.text.trim(),
          role: widget.roles[_roleIndex],
          status: widget.activeOnly ? AccountStatus.active : null,
          offset: _offset,
        );
        if (!mounted || generation != _generation) return;
        final eligible = page.items.where(
          (member) =>
              !widget.requireSignIn || member.authUid?.isNotEmpty == true,
        );
        final countBefore = _members.length;
        _members.addAll(eligible);
        final added = _members.length - countBefore;
        if (page.hasMore) {
          _offset = page.nextOffset;
          if (added > 0) break;
        } else {
          _offset = 0;
          _roleIndex++;
          if (_members.length >= 25) break;
        }
      }
    } catch (_) {
      if (mounted && generation == _generation) _failed = true;
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Select a staff member'),
    content: SizedBox(
      width: 440,
      height: 340,
      child: Column(
        children: [
          AppTextField.search(
            controller: _search,
            hintText: 'Search by name',
            onChanged: _searchChanged,
          ),
          const SizedBox(height: AppSpacing.sm),
          Expanded(
            child: _members.isEmpty && _failed
                ? ErrorState(
                    message: 'Staff could not be loaded.',
                    onRetry: _load,
                  )
                : _members.isEmpty && !_loading
                ? const Center(child: Text('No matching staff members.'))
                : ListView.builder(
                    itemCount: _members.length,
                    itemBuilder: (context, index) {
                      final member = _members[index];
                      return ListTile(
                        title: Text(member.fullName),
                        subtitle: Text(member.role.displayName),
                        onTap: () => Navigator.of(context).pop(member),
                      );
                    },
                  ),
          ),
          if (_loading) const LinearProgressIndicator(),
          if (!_loading &&
              _members.isNotEmpty &&
              (_failed || _roleIndex < widget.roles.length))
            AppButton.outlined(
              text: _failed ? 'Retry' : 'Load more',
              onPressed: _load,
            ),
        ],
      ),
    ),
    actions: [
      AppButton.outlined(
        text: 'Cancel',
        isFullWidth: false,
        onPressed: () => Navigator.of(context).pop(),
      ),
    ],
  );
}

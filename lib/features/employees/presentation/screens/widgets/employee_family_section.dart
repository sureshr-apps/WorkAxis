import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/widgets/app_button.dart';
import 'package:workaxis/core/widgets/app_text_field.dart';
import 'package:workaxis/features/employees/domain/models/family_member.dart';

/// Optional section listing an employee's family members.
///
/// Owns the row state and reports the current rows through [onChanged] after
/// every edit. Incomplete rows are reported as typed and rejected by the policy
/// at save time, so nothing the user typed is lost on a validation error.
class EmployeeFamilySection extends StatefulWidget {
  const EmployeeFamilySection({
    super.key,
    required this.initial,
    required this.onChanged,
    this.errorText,
  });

  final List<FamilyMember> initial;
  final ValueChanged<List<FamilyMember>> onChanged;

  /// Inline validation message shown under the section.
  final String? errorText;

  @override
  State<EmployeeFamilySection> createState() => _EmployeeFamilySectionState();
}

class _FamilyRow {
  _FamilyRow({String name = '', this.relationship, String phone = ''})
    : name = TextEditingController(text: name),
      phone = TextEditingController(text: phone);

  final TextEditingController name;
  final TextEditingController phone;
  String? relationship;

  void dispose() {
    name.dispose();
    phone.dispose();
  }
}

class _EmployeeFamilySectionState extends State<EmployeeFamilySection> {
  final List<_FamilyRow> _rows = [];

  @override
  void initState() {
    super.initState();
    for (final member in widget.initial) {
      _rows.add(
        _newRow(
          name: member.name,
          relationship: member.relationship,
          phone: member.phone ?? '',
        ),
      );
    }
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  _FamilyRow _newRow({
    String name = '',
    String? relationship,
    String phone = '',
  }) {
    final row = _FamilyRow(
      name: name,
      relationship: relationship,
      phone: phone,
    );
    row.name.addListener(_emit);
    row.phone.addListener(_emit);
    return row;
  }

  void _emit() => widget.onChanged([
    for (final row in _rows)
      FamilyMember(
        name: row.name.text.trim(),
        relationship: row.relationship ?? '',
        phone: row.phone.text.trim().isEmpty ? null : row.phone.text.trim(),
      ),
  ]);

  void _add() {
    setState(() => _rows.add(_newRow()));
    _emit();
  }

  void _remove(_FamilyRow row) {
    setState(() => _rows.remove(row));
    row.dispose();
    _emit();
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.errorText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Family Details (optional)',
          style: AppTypography.labelLarge.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Spouse, parents, children or anyone else HR should have on record.',
          style: AppTypography.bodySmall.copyWith(
            color: AppColors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        for (final (index, row) in _rows.indexed)
          _FamilyCard(
            key: ObjectKey(row),
            index: index,
            row: row,
            onRelationshipChanged: (value) {
              setState(() => row.relationship = value);
              _emit();
            },
            onRemove: () => _remove(row),
          ),
        if (error != null) ...[
          Text(
            error,
            style: AppTypography.bodySmall.copyWith(color: AppColors.error),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        AppButton.outlined(
          text: 'Add family member',
          iconData: Icons.person_add_alt_1_outlined,
          isFullWidth: false,
          onPressed: _add,
        ),
      ],
    );
  }
}

class _FamilyCard extends StatelessWidget {
  const _FamilyCard({
    super.key,
    required this.index,
    required this.row,
    required this.onRelationshipChanged,
    required this.onRemove,
  });

  final int index;
  final _FamilyRow row;
  final ValueChanged<String?> onRelationshipChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    // A relationship saved by another client may not be in the standard list.
    final current = row.relationship;
    final options = [
      ...familyRelationships,
      if (current != null &&
          current.isNotEmpty &&
          !familyRelationships.contains(current))
        current,
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(
          color: AppColors.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Family member #${index + 1}',
                  style: AppTypography.labelMedium.copyWith(
                    fontWeight: FontWeight.bold,
                    color: AppColors.primary,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(
                  Icons.delete_outline,
                  color: AppColors.statusUrgentText,
                  size: 20,
                ),
                tooltip: 'Remove family member #${index + 1}',
                visualDensity: VisualDensity.compact,
                onPressed: onRemove,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          AppTextField(
            controller: row.name,
            label: 'Name',
            hintText: 'Full name',
            prefixIcon: const Icon(Icons.person_outline, size: 20),
          ),
          const SizedBox(height: AppSpacing.md),
          DropdownButtonFormField<String>(
            initialValue: current != null && current.isNotEmpty
                ? current
                : null,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Relationship',
              prefixIcon: Icon(Icons.diversity_1_outlined, size: 20),
            ),
            items: [
              for (final option in options)
                DropdownMenuItem(value: option, child: Text(option)),
            ],
            onChanged: onRelationshipChanged,
          ),
          const SizedBox(height: AppSpacing.md),
          AppTextField(
            controller: row.phone,
            label: 'Phone (optional)',
            hintText: 'e.g. +91 98765 43210',
            keyboardType: TextInputType.phone,
            prefixIcon: const Icon(Icons.phone_outlined, size: 20),
          ),
        ],
      ),
    );
  }
}

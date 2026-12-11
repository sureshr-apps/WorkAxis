import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/widgets/app_button.dart';
import 'package:workaxis/core/widgets/app_text_field.dart';
import 'package:workaxis/features/employees/domain/models/member_document.dart';
import 'package:workaxis/features/employees/presentation/screens/widgets/employee_photo_picker.dart';

/// Optional section for identity and HR documents besides the Aadhaar card.
///
/// Owns the row state and reports the current rows through [onChanged] after
/// every edit, so the editor only keeps the latest list. A row without a photo
/// is reported with an empty `url` and rejected by the policy at save time.
class EmployeeDocumentsSection extends StatefulWidget {
  const EmployeeDocumentsSection({
    super.key,
    required this.initial,
    required this.onChanged,
    this.errorText,
  });

  final List<MemberDocument> initial;
  final ValueChanged<List<MemberDocument>> onChanged;

  /// Inline validation message shown under the section.
  final String? errorText;

  @override
  State<EmployeeDocumentsSection> createState() =>
      _EmployeeDocumentsSectionState();
}

class _DocumentRow {
  _DocumentRow({required this.type, this.path, String name = ''})
    : name = TextEditingController(text: name);

  MemberDocumentType type;
  String? path;
  final TextEditingController name;
}

class _EmployeeDocumentsSectionState extends State<EmployeeDocumentsSection> {
  final List<_DocumentRow> _rows = [];

  @override
  void initState() {
    super.initState();
    for (final document in widget.initial) {
      _rows.add(_newRow(document.type, document.url, document.name ?? ''));
    }
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.name.dispose();
    }
    super.dispose();
  }

  _DocumentRow _newRow(MemberDocumentType type, String? path, String name) {
    final row = _DocumentRow(type: type, path: path, name: name);
    row.name.addListener(_emit);
    return row;
  }

  void _emit() => widget.onChanged([
    for (final row in _rows)
      MemberDocument(
        type: row.type,
        url: row.path ?? '',
        name: row.name.text.trim().isEmpty ? null : row.name.text.trim(),
      ),
  ]);

  void _add() {
    setState(() => _rows.add(_newRow(MemberDocumentType.pan, null, '')));
    _emit();
  }

  void _remove(_DocumentRow row) {
    setState(() => _rows.remove(row));
    row.name.dispose();
    _emit();
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.errorText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Additional Documents (optional)',
          style: AppTypography.labelLarge.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'PAN, passport, driving licence or any other supporting document. '
          'Add as many as needed.',
          style: AppTypography.bodySmall.copyWith(
            color: AppColors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        for (final (index, row) in _rows.indexed)
          _DocumentCard(
            key: ObjectKey(row),
            index: index,
            row: row,
            onTypeChanged: (type) {
              setState(() => row.type = type);
              _emit();
            },
            onPhotoChanged: (path) {
              setState(() => row.path = path);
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
          text: 'Add document',
          iconData: Icons.add_rounded,
          isFullWidth: false,
          onPressed: _add,
        ),
      ],
    );
  }
}

class _DocumentCard extends StatelessWidget {
  const _DocumentCard({
    super.key,
    required this.index,
    required this.row,
    required this.onTypeChanged,
    required this.onPhotoChanged,
    required this.onRemove,
  });

  final int index;
  final _DocumentRow row;
  final ValueChanged<MemberDocumentType> onTypeChanged;
  final ValueChanged<String?> onPhotoChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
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
                  'Document #${index + 1}',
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
                tooltip: 'Remove document #${index + 1}',
                visualDensity: VisualDensity.compact,
                onPressed: onRemove,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          DropdownButtonFormField<MemberDocumentType>(
            initialValue: row.type,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Document type',
              prefixIcon: Icon(Icons.description_outlined, size: 20),
            ),
            items: [
              for (final type in MemberDocumentType.values)
                DropdownMenuItem(value: type, child: Text(type.label)),
            ],
            onChanged: (type) {
              if (type != null) onTypeChanged(type);
            },
          ),
          const SizedBox(height: AppSpacing.md),
          AppTextField(
            controller: row.name,
            label: 'Label (optional)',
            hintText: 'e.g. Rental agreement',
            prefixIcon: const Icon(Icons.label_outline, size: 20),
          ),
          const SizedBox(height: AppSpacing.md),
          EmployeePhotoPicker.document(
            imagePath: row.path,
            onImageChanged: onPhotoChanged,
            label: '${row.type.label} photo',
          ),
        ],
      ),
    );
  }
}

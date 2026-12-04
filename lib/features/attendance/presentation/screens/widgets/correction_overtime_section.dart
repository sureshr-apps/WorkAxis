import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/widgets/app_text_field.dart';
import 'package:workaxis/features/attendance/domain/models/checkout_correction.dart';
import 'package:workaxis/features/attendance/presentation/attendance_time_format.dart';
import 'package:workaxis/features/attendance/presentation/overtime_hours_input.dart';

/// What to do with the corrected session's overtime when approving.
enum CorrectionOvertimeChoice {
  approve('Approve overtime'),
  reject('Reject overtime'),
  decideLater('Decide later');

  const CorrectionOvertimeChoice(this.label);

  final String label;

  /// The decision sent with the approval; null leaves the overtime pending.
  OvertimeDecision? get decision => switch (this) {
    CorrectionOvertimeChoice.approve => OvertimeDecision.approve,
    CorrectionOvertimeChoice.reject => OvertimeDecision.reject,
    CorrectionOvertimeChoice.decideLater => null,
  };
}

/// Lets a manager decide overtime in the same step as approving a
/// correction. Shown only when [estimatedHours] is positive; the hours field
/// starts at the estimate and the server caps it at the recomputed potential.
class CorrectionOvertimeSection extends StatefulWidget {
  const CorrectionOvertimeSection({
    super.key,
    required this.estimatedHours,
    required this.scheduledHours,
    required this.initialChoice,
    required this.onChoiceChanged,
    required this.onHoursChanged,
  });

  final double estimatedHours;
  final double? scheduledHours;
  final CorrectionOvertimeChoice initialChoice;
  final ValueChanged<CorrectionOvertimeChoice> onChoiceChanged;
  final ValueChanged<String> onHoursChanged;

  @override
  State<CorrectionOvertimeSection> createState() =>
      _CorrectionOvertimeSectionState();
}

class _CorrectionOvertimeSectionState extends State<CorrectionOvertimeSection> {
  late CorrectionOvertimeChoice _choice = widget.initialChoice;
  // Owned here so it outlives the dialog's closing animation.
  late final TextEditingController _hours = TextEditingController(
    text: OvertimeHoursInput.initialText(widget.estimatedHours),
  );
  String? _hoursError;

  @override
  void dispose() {
    _hours.dispose();
    super.dispose();
  }

  void _select(CorrectionOvertimeChoice choice) {
    setState(() => _choice = choice);
    widget.onChoiceChanged(choice);
  }

  @override
  Widget build(BuildContext context) {
    final estimate = AttendanceTimeFormat.hours(widget.estimatedHours);
    final scheduled = widget.scheduledHours;
    final beyond = scheduled == null
        ? 'beyond the schedule'
        : 'beyond the ${AttendanceTimeFormat.hours(scheduled)} schedule';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Overtime',
          style: AppTypography.labelLarge.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: AppSpacing.xxs),
        Text(
          'Estimated about $estimate $beyond. This is an estimate: breaks '
          'and other sessions that day are taken into account when approved.',
          style: AppTypography.bodySmall.copyWith(
            color: AppColors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.xs,
          children: [
            for (final choice in CorrectionOvertimeChoice.values)
              _ChoiceChip(
                label: choice.label,
                selected: _choice == choice,
                onSelected: () => _select(choice),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        ..._choiceDetail(),
      ],
    );
  }

  List<Widget> _choiceDetail() => switch (_choice) {
    CorrectionOvertimeChoice.approve => [
      AppTextField(
        controller: _hours,
        label: 'Overtime hours to approve',
        helperText: 'Up to 2 decimals. Capped at the overtime actually worked.',
        errorText: _hoursError,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
        onChanged: (value) {
          widget.onHoursChanged(value);
          setState(
            () => _hoursError = OvertimeHoursInput.validate(value, null),
          );
        },
      ),
    ],
    CorrectionOvertimeChoice.reject => [
      const _ChoiceNote('No overtime will be paid for this session.'),
    ],
    CorrectionOvertimeChoice.decideLater => [
      const _ChoiceNote(
        'The overtime stays pending under Overtime approvals once the '
        'correction is approved.',
      ),
    ],
  };
}

class _ChoiceNote extends StatelessWidget {
  const _ChoiceNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: AppTypography.bodySmall.copyWith(color: AppColors.onSurfaceVariant),
  );
}

class _ChoiceChip extends StatelessWidget {
  const _ChoiceChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) => ChoiceChip(
    label: Text(label),
    selected: selected,
    selectedColor: AppColors.primaryContainer,
    labelStyle: AppTypography.labelLarge.copyWith(
      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      color: selected ? AppColors.onPrimaryContainer : AppColors.onSurface,
    ),
    shape: RoundedRectangleBorder(
      borderRadius: AppSpacing.roundedSm,
      side: BorderSide(
        color: selected ? AppColors.primary : AppColors.outlineSubtle,
      ),
    ),
    onSelected: (_) => onSelected(),
  );
}

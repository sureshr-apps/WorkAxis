import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/features/off_site_work/domain/models/off_site_work_assignment.dart';

/// Create-form switch for assignments the employee finishes on site.
class FinishOnSiteSwitch extends StatelessWidget {
  const FinishOnSiteSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Employee finishes on site'),
      subtitle: const Text(
        'The employee checks out at the workplace first. Time from starting '
        'to finishing counts as working hours, and no return to the branch '
        'is needed.',
      ),
      value: value,
      onChanged: onChanged,
    );
  }
}

/// Details-screen indicator for an on-site-finish assignment.
class OnSiteFinishIndicator extends StatelessWidget {
  const OnSiteFinishIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Icon(
          Icons.schedule_outlined,
          size: 18,
          color: AppColors.secondary,
        ),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: Text(
            'Finishes on site · counts as working hours',
            style: AppTypography.labelMedium.copyWith(
              color: AppColors.secondary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

/// Status of the hours added to attendance once an on-site-finish assignment
/// has been completed or abandoned. Null when nothing should be shown yet.
String? onSiteFinishHoursMessage(
  OffSiteWorkAssignment assignment, {
  required bool forAssignee,
}) {
  if (!assignment.finishWithoutReturn) return null;
  final finished =
      assignment.status == OffSiteWorkStatus.completed ||
      assignment.status == OffSiteWorkStatus.unableToComplete;
  if (!finished) return null;
  final hours = assignment.countedHours;
  if (hours == null) {
    return forAssignee
        ? 'Adding the hours to your attendance…'
        : 'Adding the hours to attendance…';
  }
  final text = _formatHours(hours);
  return forAssignee
      ? 'Added $text h to your attendance.'
      : 'Added $text h to attendance.';
}

String _formatHours(double hours) {
  final fixed = hours.toStringAsFixed(2);
  return fixed.contains('.')
      ? fixed.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '')
      : fixed;
}

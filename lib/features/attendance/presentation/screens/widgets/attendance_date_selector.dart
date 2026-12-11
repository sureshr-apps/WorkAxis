import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/formatting/date_time_formatters.dart';

/// Today / Yesterday quick filters plus a date picker for any earlier day.
class AttendanceDateSelector extends StatelessWidget {
  const AttendanceDateSelector({
    super.key,
    required this.selectedDate,
    required this.today,
    required this.yesterday,
    required this.onSelected,
  });

  /// How far back the picker lets the user go.
  static const int maxLookbackDays = 366;

  final DateTime selectedDate;
  final DateTime today;
  final DateTime yesterday;
  final ValueChanged<DateTime> onSelected;

  bool _same(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  Future<void> _pickDate(BuildContext context) async {
    final last = DateTime(today.year, today.month, today.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: selectedDate.isAfter(last) ? last : selectedDate,
      firstDate: last.subtract(const Duration(days: maxLookbackDays)),
      lastDate: last,
    );
    if (picked != null && !_same(picked, selectedDate)) {
      onSelected(DateTime(picked.year, picked.month, picked.day));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isToday = _same(selectedDate, today);
    final isYesterday = _same(selectedDate, yesterday);
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _chip('Today', isToday, () => onSelected(today)),
        _chip('Yesterday', isYesterday, () => onSelected(yesterday)),
        Semantics(
          button: true,
          label: 'Choose a date',
          child: Material(
            color: AppColors.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: AppSpacing.roundedSm,
              side: BorderSide(
                color: isToday || isYesterday
                    ? AppColors.kpiBorder
                    : AppColors.primary,
              ),
            ),
            child: InkWell(
              borderRadius: AppSpacing.roundedSm,
              onTap: () => _pickDate(context),
              child: Container(
                constraints: const BoxConstraints(minHeight: 40),
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.sm,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.calendar_today_outlined,
                      size: 13,
                      color: AppColors.onSurfaceVariant,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Text(
                      AppFormatters.formatDate(selectedDate),
                      style: AppTypography.labelMedium.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    const Icon(
                      Icons.arrow_drop_down,
                      size: 18,
                      color: AppColors.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) {
    return ChoiceChip(
      label: Text(
        label,
        style: AppTypography.labelMedium.copyWith(fontWeight: FontWeight.w600),
      ),
      selected: selected,
      selectedColor: AppColors.primary.withValues(alpha: 0.12),
      side: BorderSide(
        color: selected ? AppColors.primary : AppColors.outlineVariant,
      ),
      onSelected: (_) => onTap(),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/formatting/date_time_formatters.dart';

/// Today / Yesterday quick filters plus a date-range picker.
class AttendanceDateSelector extends StatelessWidget {
  const AttendanceDateSelector({
    super.key,
    required this.selectedRange,
    required this.today,
    required this.yesterday,
    required this.onSelected,
  });

  /// How far back the picker lets the user go.
  static const int maxLookbackDays = 366;

  final DateTimeRange selectedRange;
  final DateTime today;
  final DateTime yesterday;
  final ValueChanged<DateTimeRange> onSelected;

  bool _same(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  DateTimeRange _singleDay(DateTime d) {
    final normalized = DateTime(d.year, d.month, d.day);
    return DateTimeRange(start: normalized, end: normalized);
  }

  Future<void> _pickRange(BuildContext context) async {
    final last = DateTime(today.year, today.month, today.day);
    final first = last.subtract(const Duration(days: maxLookbackDays));
    final clampedStart = selectedRange.start.isBefore(first)
        ? first
        : (selectedRange.start.isAfter(last) ? last : selectedRange.start);
    final clampedEnd = selectedRange.end.isBefore(clampedStart)
        ? clampedStart
        : (selectedRange.end.isAfter(last) ? last : selectedRange.end);
    final picked = await showDateRangePicker(
      context: context,
      initialDateRange: DateTimeRange(start: clampedStart, end: clampedEnd),
      firstDate: first,
      lastDate: last,
    );
    if (picked != null) {
      onSelected(
        DateTimeRange(
          start: DateTime(
            picked.start.year,
            picked.start.month,
            picked.start.day,
          ),
          end: DateTime(picked.end.year, picked.end.month, picked.end.day),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isSingleDay = _same(selectedRange.start, selectedRange.end);
    final isToday = isSingleDay && _same(selectedRange.start, today);
    final isYesterday = isSingleDay && _same(selectedRange.start, yesterday);
    final rangeLabel = isSingleDay
        ? AppFormatters.formatDate(selectedRange.start)
        : '${AppFormatters.formatDate(selectedRange.start)} – ${AppFormatters.formatDate(selectedRange.end)}';
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _chip('Today', isToday, () => onSelected(_singleDay(today))),
        _chip(
          'Yesterday',
          isYesterday,
          () => onSelected(_singleDay(yesterday)),
        ),
        Semantics(
          button: true,
          label: 'Choose a date range',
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
              onTap: () => _pickRange(context),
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
                      Icons.date_range_outlined,
                      size: 15,
                      color: AppColors.onSurfaceVariant,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Text(
                      rangeLabel,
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

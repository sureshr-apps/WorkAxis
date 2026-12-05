import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';

/// "All" plus one chip per status.
class OvertimeStatusFilters extends StatelessWidget {
  const OvertimeStatusFilters({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final OvertimeRequestStatus? selected;
  final ValueChanged<OvertimeRequestStatus?> onSelected;

  @override
  Widget build(BuildContext context) {
    final filters = [
      FilterChip(
        label: const Text('All'),
        selected: selected == null,
        onSelected: (_) => onSelected(null),
      ),
      for (final status in OvertimeRequestStatus.values)
        FilterChip(
          label: Text(status.label),
          selected: selected == status,
          onSelected: (_) => onSelected(status),
        ),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var index = 0; index < filters.length; index++) ...[
            if (index > 0) const SizedBox(width: AppSpacing.xs),
            filters[index],
          ],
        ],
      ),
    );
  }
}

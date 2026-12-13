import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_shadows.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/widgets/account_card/account_card_actions.dart';
import 'package:workaxis/core/widgets/status_chip.dart';
import 'package:workaxis/features/attendance/presentation/attendance_time_format.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';
import 'package:workaxis/features/overtime/presentation/overtime_window_label.dart';

/// One overtime request: who it is for, the window, why, where it stands and
/// the actions the signed-in person has on it.
class OvertimeRequestCard extends StatelessWidget {
  const OvertimeRequestCard({
    super.key,
    required this.request,
    required this.showEmployee,
    this.waitingLabel,
    this.onAccept,
    this.onDecline,
    this.onCancel,
  });

  final OvertimeRequest request;

  /// Managers see whose overtime it is; an employee's own list does not.
  final bool showEmployee;

  /// A line such as "Waiting for your answer", for a pending request.
  final String? waitingLabel;
  final VoidCallback? onAccept;
  final VoidCallback? onDecline;
  final VoidCallback? onCancel;

  StatusType get _chipType => switch (request.status) {
    OvertimeRequestStatus.pending => StatusType.pending,
    OvertimeRequestStatus.accepted => StatusType.active,
    OvertimeRequestStatus.declined ||
    OvertimeRequestStatus.cancelled ||
    OvertimeRequestStatus.expired => StatusType.neutral,
  };

  String get _origin => request.initiatedBy == OvertimeInitiator.manager
      ? 'Requested by ${request.requestedByName}'
      : 'Asked by ${request.requestedByName}';

  @override
  Widget build(BuildContext context) {
    final responder = request.respondedByName;
    final note = request.responseNote;
    final actions = [
      if (onAccept != null)
        AccountCardAction(
          label: 'Accept',
          icon: Icons.check_rounded,
          color: AppColors.kpiPositive,
          onPressed: onAccept,
        ),
      if (onDecline != null)
        AccountCardAction(
          label: 'Decline',
          icon: Icons.close_rounded,
          color: AppColors.statusUrgentText,
          onPressed: onDecline,
        ),
      if (onCancel != null)
        AccountCardAction(
          label: 'Cancel',
          icon: Icons.delete_outline,
          color: AppColors.statusUrgentText,
          onPressed: onCancel,
        ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.outlineSubtle),
        boxShadow: AppShadows.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        showEmployee ? request.employeeName : 'Overtime',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.titleMedium.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    StatusChip(
                      label: request.status.label,
                      type: _chipType,
                      width: null,
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                _Line(
                  icon: Icons.schedule_outlined,
                  text:
                      '${OvertimeWindowLabel.range(request.startAt, request.endAt)} '
                      '(${OvertimeWindowLabel.length(request)})',
                ),
                const SizedBox(height: AppSpacing.xs),
                _Line(icon: Icons.store_outlined, text: request.branchName),
                const SizedBox(height: AppSpacing.xs),
                _Line(icon: Icons.person_outline, text: _origin),
                const SizedBox(height: AppSpacing.xs),
                _Line(
                  icon: Icons.notes_outlined,
                  text: request.reason,
                  maxLines: 3,
                ),
                if (waitingLabel != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    waitingLabel!,
                    style: AppTypography.labelMedium.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                if (responder != null &&
                    request.status != OvertimeRequestStatus.pending &&
                    request.respondedAt != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    '${request.status.label} by $responder · '
                    '${AttendanceTimeFormat.dateTime(request.respondedAt)}',
                    style: AppTypography.bodySmall,
                  ),
                ],
                if (note != null && note.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text('Note: $note', style: AppTypography.bodySmall),
                ],
              ],
            ),
          ),
          if (actions.isNotEmpty) ...[
            const Divider(
              height: 1,
              thickness: 1,
              color: AppColors.outlineSubtle,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xs,
              ),
              child: AccountCardActions(actions: actions),
            ),
          ],
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.text, this.maxLines = 2});

  final IconData icon;
  final String text;
  final int maxLines;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(
        icon,
        size: 16,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      const SizedBox(width: AppSpacing.xs),
      Expanded(
        child: Text(
          text,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.bodySmall,
        ),
      ),
    ],
  );
}

import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/widgets/app_button.dart';
import 'package:workaxis/core/widgets/status_chip.dart';
import 'package:workaxis/features/attendance/presentation/attendance_time_format.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';
import 'package:workaxis/features/overtime/presentation/overtime_window_label.dart';
import 'package:workaxis/shared/widgets/dashboard_surface_card.dart';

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
    final hasActions =
        onAccept != null || onDecline != null || onCancel != null;
    return DashboardSurfaceCard(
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
          _Line(icon: Icons.notes_outlined, text: request.reason, maxLines: 3),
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
          if (hasActions) ...[
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              alignment: WrapAlignment.end,
              children: [
                if (onDecline != null)
                  AppButton.outlined(
                    text: 'Decline',
                    onPressed: onDecline,
                    isFullWidth: false,
                  ),
                if (onAccept != null)
                  AppButton.primary(
                    text: 'Accept',
                    iconData: Icons.check,
                    onPressed: onAccept,
                    isFullWidth: false,
                  ),
                if (onCancel != null)
                  AppButton.outlined(
                    text: 'Cancel request',
                    onPressed: onCancel,
                    isFullWidth: false,
                  ),
              ],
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

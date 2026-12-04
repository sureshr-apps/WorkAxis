import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/formatting/date_time_formatters.dart';
import 'package:workaxis/core/widgets/app_button.dart';
import 'package:workaxis/core/widgets/status_chip.dart';
import 'package:workaxis/features/attendance/presentation/attendance_time_format.dart';
import 'package:workaxis/features/attendance/presentation/screens/widgets/exception_review_tile_frame.dart';
import 'package:workaxis/features/location_alerts/domain/models/location_alert.dart';
import 'package:workaxis/features/location_alerts/presentation/location_alert_presentation.dart';

/// One outside period: employee and state on top, the facts in the middle and
/// the manager's actions (or the verdict already given) at the bottom.
class LocationAlertTile extends StatelessWidget {
  const LocationAlertTile({
    super.key,
    required this.alert,
    required this.now,
    required this.onAuthorize,
    required this.onConfirmUnauthorized,
  });

  final LocationAlert alert;

  /// The instant a still-open period's length is measured to.
  final DateTime now;

  /// Null disables the action (e.g. while another decision is saving).
  final VoidCallback? onAuthorize;
  final VoidCallback? onConfirmUnauthorized;

  @override
  Widget build(BuildContext context) {
    final name = alert.isBranchManager
        ? '${alert.employeeName} (Branch Manager)'
        : alert.employeeName;
    final authorized =
        alert.authorization == LocationAlertAuthorization.authorized;
    final note = alert.reviewNote;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        borderRadius: AppSpacing.roundedMd,
        border: Border.all(
          color: alert.isOpen
              ? AppColors.statusUrgentBorder
              : AppColors.outlineSubtle,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodyMedium.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: StatusChip(
                  label: alert.stateLabel,
                  type: alert.stateChipType,
                  width: null,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          ExceptionReviewLine(
            label: 'Shift',
            value: AppFormatters.formatDate(alert.workDate),
          ),
          ExceptionReviewLine(label: 'Reason', value: alert.reasonLabel),
          ExceptionReviewLine(
            label: alert.sinceLabel,
            value: alert.sinceDetail,
          ),
          ExceptionReviewLine(
            label: 'Duration',
            value: alert.durationLabel(now),
          ),
          if (alert.countedNote case final countedNote?)
            ExceptionReviewLine(label: 'Total', value: countedNote),
          if (!alert.isPending) ..._reviewLines(),
          if (note != null && note.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: AppColors.surfaceContainerLow,
                borderRadius: AppSpacing.roundedSm,
              ),
              child: Text(
                '“$note”',
                style: AppTypography.bodySmall.copyWith(
                  color: AppColors.onSurface,
                ),
              ),
            ),
          ],
          if (alert.isPending || authorized) ...[
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              alignment: WrapAlignment.end,
              children: [
                AppButton.outlined(
                  text: authorized
                      ? 'Mark unauthorized'
                      : 'Confirm unauthorized',
                  iconData: Icons.gpp_bad_outlined,
                  isFullWidth: false,
                  onPressed: onConfirmUnauthorized,
                ),
                if (alert.isPending)
                  AppButton.secondary(
                    text: 'Authorize',
                    iconData: Icons.check,
                    isFullWidth: false,
                    onPressed: onAuthorize,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _reviewLines() {
    final reviewer = alert.reviewedBy;
    final at = alert.reviewedAt;
    final who = reviewer == null || reviewer.isEmpty ? 'a manager' : reviewer;
    final when = at == null ? '' : ' · ${AttendanceTimeFormat.dateTime(at)}';
    return [ExceptionReviewLine(label: 'Reviewed by', value: '$who$when')];
  }
}

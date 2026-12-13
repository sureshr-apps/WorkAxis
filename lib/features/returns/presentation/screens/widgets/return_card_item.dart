import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/formatting/date_time_formatters.dart';
import 'package:workaxis/core/widgets/app_button.dart';
import 'package:workaxis/core/widgets/status_chip.dart';
import 'package:workaxis/features/returns/domain/models/return_item.dart';
import 'package:workaxis/features/returns/presentation/return_presentation.dart';

/// Compact card for one return request, used on phone and tablet widths.
class ReturnCardItem extends StatelessWidget {
  final ReturnItem item;
  final VoidCallback onTap;
  final bool showReviewAction;
  final String? reviewerUid;
  final VoidCallback? onReview;

  const ReturnCardItem({
    super.key,
    required this.item,
    required this.onTap,
    this.showReviewAction = false,
    this.reviewerUid,
    this.onReview,
  });

  @override
  Widget build(BuildContext context) {
    final reviewerUid = this.reviewerUid;
    final canReview =
        showReviewAction &&
        item.status == ReturnStatus.pending &&
        (reviewerUid == null || !item.wasSubmittedBy(reviewerUid));
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: AppColors.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: AppSpacing.roundedMd,
        side: const BorderSide(color: AppColors.outlineSubtle),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: AppSpacing.roundedMd,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _TopRow(item: item),
              const SizedBox(height: AppSpacing.md),
              const Divider(
                height: 1,
                thickness: 1,
                color: AppColors.outlineSubtle,
              ),
              const SizedBox(height: AppSpacing.sm),
              _MiddleRow(item: item),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  const Icon(
                    Icons.store_outlined,
                    size: 14,
                    color: AppColors.textMuted,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      '${item.branchName} · ${item.employeeName}',
                      style: AppTypography.bodySmall.copyWith(
                        color: AppColors.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (canReview) ...[
                    const SizedBox(width: AppSpacing.sm),
                    AppButton.outlined(
                      text: 'Review',
                      isFullWidth: false,
                      onPressed: onReview ?? onTap,
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopRow extends StatelessWidget {
  const _TopRow({required this.item});

  final ReturnItem item;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.productTitle,
                style: AppTypography.titleMedium.copyWith(
                  fontWeight: FontWeight.w700,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  Icon(
                    item.reason.icon,
                    size: 14,
                    color: AppColors.onSurfaceVariant,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      item.reason.label,
                      style: AppTypography.bodySmall.copyWith(
                        color: AppColors.onSurfaceVariant,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        StatusChip(label: item.status.label, type: item.status.chipType),
        const SizedBox(width: AppSpacing.xs),
        const Icon(
          Icons.chevron_right_rounded,
          size: 20,
          color: AppColors.onSurfaceVariant,
        ),
      ],
    );
  }
}

class _MiddleRow extends StatelessWidget {
  const _MiddleRow({required this.item});

  final ReturnItem item;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xxs,
          ),
          decoration: BoxDecoration(
            color: AppColors.surfaceContainerLow,
            borderRadius: AppSpacing.roundedXs,
          ),
          child: Text(
            item.quantityLabel,
            style: AppTypography.labelMono.copyWith(
              fontWeight: FontWeight.w700,
              color: AppColors.primary,
            ),
          ),
        ),
        if (item.totalPriceLabel case final total?) ...[
          const SizedBox(width: AppSpacing.xs),
          Tooltip(
            message: item.priceLabel!,
            child: Text(
              total,
              style: AppTypography.labelMono.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: Text(
                  item.referenceLabel,
                  style: AppTypography.labelMono.copyWith(
                    color: AppColors.onSurfaceVariant,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (item.billImageUrl != null &&
                  item.billImageUrl!.isNotEmpty) ...[
                const SizedBox(width: AppSpacing.xs),
                const Icon(
                  Icons.photo_camera_outlined,
                  size: 14,
                  color: AppColors.primary,
                ),
              ],
            ],
          ),
        ),
        Text(
          AppFormatters.formatDate(item.returnDate),
          style: AppTypography.bodySmall.copyWith(color: AppColors.textMuted),
        ),
      ],
    );
  }
}

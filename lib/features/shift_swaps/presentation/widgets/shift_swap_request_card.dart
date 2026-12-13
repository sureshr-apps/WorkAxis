import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_shadows.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/widgets/account_card/account_card_actions.dart';
import 'package:workaxis/core/widgets/status_chip.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/shift_swaps/domain/models/shift_swap_request.dart';

class ShiftSwapRequestCard extends StatelessWidget {
  const ShiftSwapRequestCard({
    super.key,
    required this.request,
    required this.currentUserId,
    required this.currentUserRole,
    required this.isBusy,
    this.onPeerRespond,
    this.onManagerReview,
    this.onCancel,
  });

  final ShiftSwapRequest request;
  final String currentUserId;
  final UserRole currentUserRole;
  final bool isBusy;
  final ValueChanged<bool>? onPeerRespond;
  final ValueChanged<bool>? onManagerReview;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final isRequester = request.requesterUid == currentUserId;
    final isPeer = request.peerUid == currentUserId;
    final canPeerRespond =
        request.status == ShiftSwapStatus.pendingPeer &&
        isPeer &&
        onPeerRespond != null;
    final canCancel =
        request.status.isPending && isRequester && onCancel != null;
    final canManagerReview =
        request.status == ShiftSwapStatus.pendingManager &&
        (currentUserRole == UserRole.orgAdmin ||
            currentUserRole == UserRole.branchManager) &&
        !isRequester &&
        !isPeer &&
        onManagerReview != null;

    final actions = [
      if (canPeerRespond) ...[
        AccountCardAction(
          label: 'Accept',
          icon: Icons.check_rounded,
          color: AppColors.kpiPositive,
          onPressed: isBusy ? null : () => onPeerRespond!(true),
        ),
        AccountCardAction(
          label: 'Decline',
          icon: Icons.close_rounded,
          color: AppColors.statusUrgentText,
          onPressed: isBusy ? null : () => onPeerRespond!(false),
        ),
      ],
      if (canManagerReview) ...[
        AccountCardAction(
          label: 'Approve',
          icon: Icons.check_rounded,
          color: AppColors.kpiPositive,
          onPressed: isBusy ? null : () => onManagerReview!(true),
        ),
        AccountCardAction(
          label: 'Reject',
          icon: Icons.close_rounded,
          color: AppColors.statusUrgentText,
          onPressed: isBusy ? null : () => onManagerReview!(false),
        ),
      ],
      if (canCancel)
        AccountCardAction(
          label: 'Cancel',
          icon: Icons.delete_outline,
          color: AppColors.statusUrgentText,
          onPressed: isBusy ? null : onCancel,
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
                  children: [
                    const Icon(
                      Icons.swap_horiz,
                      size: 20,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Text(
                        request.workDate,
                        style: AppTypography.titleMedium.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    StatusChip(
                      label: request.status.label,
                      type: _statusType(request.status),
                      width: null,
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                _ParticipantRow(
                  name: request.requesterName,
                  branchName: request.requesterBranchName,
                  shiftHours: request.requesterShiftHours,
                  tag: isRequester ? 'You' : 'Requested by',
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: AppSpacing.xxs),
                  child: Icon(
                    Icons.swap_vert,
                    size: 16,
                    color: AppColors.onSurfaceVariant,
                  ),
                ),
                _ParticipantRow(
                  name: request.peerName,
                  branchName: request.peerBranchName,
                  shiftHours: request.peerShiftHours,
                  tag: isPeer ? 'You' : 'Swap with',
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  request.reason,
                  style: AppTypography.bodySmall.copyWith(
                    color: AppColors.onSurfaceVariant,
                  ),
                ),
                if (request.managerName != null &&
                    request.managerResponseNote != null &&
                    request.managerResponseNote!.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Manager note (${request.managerName}): ${request.managerResponseNote}',
                    style: AppTypography.bodySmall.copyWith(
                      color: AppColors.onSurfaceVariant,
                    ),
                  ),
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

  StatusType _statusType(ShiftSwapStatus status) => switch (status) {
    ShiftSwapStatus.approved => StatusType.active,
    ShiftSwapStatus.pendingPeer ||
    ShiftSwapStatus.pendingManager => StatusType.pending,
    ShiftSwapStatus.declinedPeer ||
    ShiftSwapStatus.rejectedManager => StatusType.urgent,
    ShiftSwapStatus.cancelled || ShiftSwapStatus.expired => StatusType.neutral,
  };
}

class _ParticipantRow extends StatelessWidget {
  const _ParticipantRow({
    required this.name,
    required this.branchName,
    required this.shiftHours,
    required this.tag,
  });

  final String name;
  final String branchName;
  final String shiftHours;
  final String tag;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$tag: $name',
              style: AppTypography.bodyMedium.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
            Text(
              branchName,
              style: AppTypography.bodySmall.copyWith(
                color: AppColors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      Text(
        shiftHours,
        style: AppTypography.labelMedium.copyWith(
          color: AppColors.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
    ],
  );
}

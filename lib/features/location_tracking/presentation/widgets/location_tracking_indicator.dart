import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/features/location_tracking/presentation/controllers/location_tracking_controller.dart';

/// "Location tracking is on" line for the hero attendance card. Shows nothing
/// unless tracking is running (or paused for a break or an off-site job).
class LocationTrackingIndicator extends StatelessWidget {
  const LocationTrackingIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = Provider.of<LocationTrackingController?>(context);
    final status = controller?.status ?? LocationTrackingStatus.off;
    if (status == LocationTrackingStatus.off) return const SizedBox.shrink();
    final paused = status == LocationTrackingStatus.paused;
    final fake = !paused && (controller?.isFakeLocationDetected ?? false);
    final label = paused
        ? 'Location tracking is paused'
        : fake
        ? 'Fake location detected'
        : 'Location tracking is on';
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Semantics(
        label: label,
        child: Row(
          children: [
            Icon(
              paused
                  ? Icons.pause_circle_outline
                  : fake
                  ? Icons.wrong_location_outlined
                  : Icons.my_location,
              size: 19,
              color: fake
                  ? AppColors.error
                  : paused
                  ? AppColors.onSurfaceVariant
                  : AppColors.statusActiveText,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                label,
                style: AppTypography.bodySmall.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

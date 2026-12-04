import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/widgets/app_button.dart';

/// Asks the employee to agree to location checks during the shift. Resolves
/// true when they agree, false when they decline or dismiss it.
Future<bool> showLocationConsentDialog(
  BuildContext context, {
  required int alertMinutes,
}) async {
  final agreed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => LocationConsentDialog(alertMinutes: alertMinutes),
  );
  return agreed ?? false;
}

class LocationConsentDialog extends StatelessWidget {
  const LocationConsentDialog({super.key, required this.alertMinutes});

  final int alertMinutes;

  @override
  Widget build(BuildContext context) {
    final body = AppTypography.bodyMedium.copyWith(
      color: AppColors.onSurfaceVariant,
    );
    return AlertDialog(
      title: const Text('Location checks during your shift'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Your organization checks that you stay at your branch while you '
              'are checked in.',
              style: body,
            ),
            const SizedBox(height: AppSpacing.sm),
            _Point(
              'Your location is checked about every 30 seconds, from '
              'check-in to check-out.',
              style: body,
            ),
            _Point(
              'The checks happen on this phone only. No location trail is '
              'stored.',
              style: body,
            ),
            _Point(
              'If you are outside the branch for $alertMinutes minutes, your '
              'manager is alerted. You get a warning first.',
              style: body,
            ),
            _Point(
              'If tracking is interrupted (phone switched off, app closed or '
              'location faked) for $alertMinutes minutes or more, your '
              'manager is told, and that time may count as time outside the '
              'branch unless your manager authorizes it.',
              style: body,
            ),
            _Point(
              'While you are checked in, a notification shows that WorkAxis '
              'is checking your location.',
              style: body,
            ),
          ],
        ),
      ),
      actions: [
        AppButton.outlined(
          text: 'Decline',
          isFullWidth: false,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        AppButton.primary(
          text: 'I agree',
          isFullWidth: false,
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    );
  }
}

class _Point extends StatelessWidget {
  const _Point(this.text, {required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xs),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('•  ', style: style),
        Expanded(child: Text(text, style: style)),
      ],
    ),
  );
}

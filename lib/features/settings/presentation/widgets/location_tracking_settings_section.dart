import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/widgets/app_text_field.dart';
import 'package:workaxis/features/settings/domain/validators/settings_validators.dart';
import 'package:workaxis/features/settings/presentation/widgets/settings_section_card.dart';

/// Location tracking during shifts: the on/off switch and the two outside
/// times. Tracking needs geolocation, so the switch is disabled without it.
/// The screen owns the controllers and the switch state.
class LocationTrackingSettingsSection extends StatelessWidget {
  const LocationTrackingSettingsSection({
    super.key,
    required this.requireGeolocation,
    required this.trackLocation,
    required this.onTrackChanged,
    required this.countTrackingGaps,
    required this.onCountTrackingGapsChanged,
    required this.warningController,
    required this.alertController,
    required this.errors,
    required this.onChanged,
  });

  static const String trackSwitchTitle =
      'Track employee location during shifts';
  static const String countGapsSwitchTitle =
      'Count periods when tracking was interrupted as unauthorized';
  static const String countGapsHelper =
      'If an employee\'s phone is switched off, the app is closed or location '
      'is faked for as long as the alert time, your managers are told. When '
      'this is on, that time counts as time outside the branch unless a '
      'manager authorizes it (for example, a flat battery). When it is off, '
      'managers still see it but it adds nothing to the unauthorized total.';

  final bool requireGeolocation;
  final bool trackLocation;
  final ValueChanged<bool> onTrackChanged;
  final bool countTrackingGaps;
  final ValueChanged<bool> onCountTrackingGapsChanged;
  final TextEditingController warningController;
  final TextEditingController alertController;
  final Map<SettingsField, String> errors;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final active = requireGeolocation && trackLocation;
    return SettingsSectionCard(
      icon: Icons.my_location_outlined,
      title: 'Location tracking',
      subtitle:
          'Alert managers when staff stay outside the branch during a shift',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsSwitchTile(
            value: active,
            onChanged: requireGeolocation ? onTrackChanged : null,
            title: trackSwitchTitle,
            subtitle: requireGeolocation
                ? 'Checks the employee\'s position on their phone from '
                      'check-in to check-out.'
                : 'Turn on "Require Device GPS Fix for Attendance" first. '
                      'Location tracking needs geolocation.',
          ),
          if (active) ...[
            const SizedBox(height: AppSpacing.sm),
            SettingsFieldPair(
              first: _MinutesField(
                controller: warningController,
                label: 'Warn employee after (minutes outside)',
                error: errors[SettingsField.locationWarning],
                helper:
                    'The employee is warned on their phone. '
                    '${SettingsValidators.minLocationWarningMinutes}–'
                    '${SettingsValidators.maxLocationWarningMinutes} min.',
                onChanged: onChanged,
              ),
              second: _MinutesField(
                controller: alertController,
                label: 'Alert manager after (minutes outside)',
                error: errors[SettingsField.locationAlert],
                helper:
                    'Must be greater than the warning time. '
                    '${SettingsValidators.minLocationAlertMinutes}–'
                    '${SettingsValidators.maxLocationAlertMinutes} min.',
                onChanged: onChanged,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            SettingsSwitchTile(
              value: countTrackingGaps,
              onChanged: onCountTrackingGapsChanged,
              title: countGapsSwitchTitle,
              subtitle: countGapsHelper,
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          Text(
            'Tracking runs on the employee\'s Android phone from check-in to '
            'check-out, and also applies to Branch Managers who record their '
            'own attendance. The phone checks its location about every 30 '
            'seconds, on the phone only. The employee is warned first and the '
            'manager is alerted after the alert time. Only periods that reach '
            'the alert time are recorded. Breaks and off-site assignments are '
            'not tracked, and no location trail is stored.',
            style: AppTypography.bodySmall.copyWith(
              color: AppColors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _MinutesField extends StatelessWidget {
  const _MinutesField({
    required this.controller,
    required this.label,
    required this.helper,
    required this.error,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String helper;
  final String? error;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      AppTextField(
        controller: controller,
        label: label,
        errorText: error,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        onChanged: (_) => onChanged(),
      ),
      const SizedBox(height: AppSpacing.xs),
      Text(
        helper,
        style: AppTypography.bodySmall.copyWith(
          color: AppColors.onSurfaceVariant,
        ),
      ),
    ],
  );
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/core/widgets/app_button.dart';
import 'package:workaxis/features/location_tracking/data/background_location_settings.dart';
import 'package:workaxis/features/location_tracking/data/battery_optimization_service.dart';
import 'package:workaxis/features/location_tracking/presentation/controllers/location_tracking_controller.dart';
import 'package:workaxis/features/location_tracking/presentation/widgets/location_consent_dialog.dart';

/// Invisible; shows the location consent dialog when tracking is due to start
/// and tells the employee when they declined. Place it once in a screen that
/// shows the attendance card.
class LocationConsentHost extends StatefulWidget {
  const LocationConsentHost({
    super.key,
    this.batteryOptimization = const AndroidBatteryOptimizationService(),
    this.backgroundLocation = const GeolocatorBackgroundLocationSettings(),
  });

  final BatteryOptimizationService batteryOptimization;
  final BackgroundLocationSettings backgroundLocation;

  @override
  State<LocationConsentHost> createState() => _LocationConsentHostState();
}

class _LocationConsentHostState extends State<LocationConsentHost> {
  bool _askingConsent = false;
  bool _checkedBackgroundLocation = false;
  bool _checkedBatteryOptimization = false;

  @override
  Widget build(BuildContext context) {
    final controller = Provider.of<LocationTrackingController?>(context);
    if (controller != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _react(controller));
    }
    return const SizedBox.shrink();
  }

  Future<void> _react(LocationTrackingController controller) async {
    if (!mounted) return;
    final request = controller.consentRequest;
    if (request != null && !_askingConsent) {
      _askingConsent = true;
      final agreed = await showLocationConsentDialog(
        context,
        alertMinutes: request.alertMinutes,
      );
      _askingConsent = false;
      await controller.answerConsent(accepted: agreed);
      if (agreed && mounted) {
        await _promptBackgroundLocationIfNeeded();
        if (mounted) await _promptBatteryOptimizationIfNeeded();
      }
      return;
    }
    if (controller.status == LocationTrackingStatus.active && !_askingConsent) {
      if (!_checkedBackgroundLocation) {
        await _promptBackgroundLocationIfNeeded();
      }
      if (mounted && !_checkedBatteryOptimization) {
        await _promptBatteryOptimizationIfNeeded();
      }
    }
    final notice = controller.declinedNotice;
    if (notice != null && mounted) {
      controller.clearDeclinedNotice();
      _showNotice(notice);
      return;
    }
    final interruption = controller.interruptionNotice;
    if (interruption != null && mounted) {
      controller.clearInterruptionNotice();
      _showNotice(interruption);
    }
  }

  Future<void> _promptBackgroundLocationIfNeeded() async {
    if (_checkedBackgroundLocation) return;
    _checkedBackgroundLocation = true;
    final alwaysGranted = await widget.backgroundLocation.isAlwaysGranted();
    if (alwaysGranted || !mounted) return;
    final openSettings = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Allow location all the time'),
        content: const Text(
          'To keep shift location checks running reliably—including after '
          'a phone restart—set Location permission to "Allow all the time" '
          'in App Settings.',
        ),
        actions: [
          AppButton.outlined(
            text: 'Not now',
            isFullWidth: false,
            onPressed: () => Navigator.of(dialogContext).pop(false),
          ),
          AppButton.primary(
            text: 'Open Settings',
            isFullWidth: false,
            onPressed: () => Navigator.of(dialogContext).pop(true),
          ),
        ],
      ),
    );
    if (openSettings == true) {
      await widget.backgroundLocation.openAppSettings();
    }
  }

  Future<void> _promptBatteryOptimizationIfNeeded() async {
    if (_checkedBatteryOptimization) return;
    _checkedBatteryOptimization = true;
    final ignoring = await widget.batteryOptimization
        .isIgnoringBatteryOptimizations();
    if (ignoring || !mounted) return;
    final openSettings = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Allow unrestricted battery use'),
        content: const Text(
          'Battery saver can pause location checks during your shift. '
          'Set WorkAxis to "Unrestricted" in battery settings so checks stay '
          'reliable.',
        ),
        actions: [
          AppButton.outlined(
            text: 'Not now',
            isFullWidth: false,
            onPressed: () => Navigator.of(dialogContext).pop(false),
          ),
          AppButton.primary(
            text: 'Open Settings',
            isFullWidth: false,
            onPressed: () => Navigator.of(dialogContext).pop(true),
          ),
        ],
      ),
    );
    if (openSettings == true) {
      await widget.batteryOptimization.openSettings();
    }
  }

  void _showNotice(String text) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 8),
      ),
    );
  }
}

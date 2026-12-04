import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/features/location_tracking/presentation/controllers/location_tracking_controller.dart';
import 'package:workaxis/features/location_tracking/presentation/widgets/location_consent_dialog.dart';

/// Invisible; shows the location consent dialog when tracking is due to start
/// and tells the employee when they declined. Place it once in a screen that
/// shows the attendance card.
class LocationConsentHost extends StatefulWidget {
  const LocationConsentHost({super.key});

  @override
  State<LocationConsentHost> createState() => _LocationConsentHostState();
}

class _LocationConsentHostState extends State<LocationConsentHost> {
  bool _askingConsent = false;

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
      return;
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

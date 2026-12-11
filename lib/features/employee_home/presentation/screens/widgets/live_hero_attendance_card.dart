import 'package:flutter/material.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_home_summary.dart';
import 'package:workaxis/features/employee_home/presentation/controllers/employee_home_controller.dart';
import 'package:workaxis/features/employee_home/presentation/screens/widgets/hero_attendance_card.dart';

/// Keeps the attendance clock and checkout notice live without rebuilding the
/// surrounding dashboard or map.
class LiveHeroAttendanceCard extends StatelessWidget {
  const LiveHeroAttendanceCard({
    super.key,
    required this.controller,
    required this.summary,
    required this.isPreparingAction,
    required this.onPrimaryAction,
    required this.onCheckOut,
  });

  final EmployeeHomeController controller;
  final EmployeeHomeSummary summary;
  final bool isPreparingAction;
  final VoidCallback onPrimaryAction;
  final VoidCallback onCheckOut;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: controller.clockTick,
    builder: (context, _, _) => HeroAttendanceCard(
      summary: controller.summary ?? summary,
      isProcessing: controller.isActionProcessing || isPreparingAction,
      processingAction: controller.processingAction,
      onPrimaryAction: onPrimaryAction,
      onCheckOut: onCheckOut,
      checkoutNotice: controller.checkoutNotice,
    ),
  );
}

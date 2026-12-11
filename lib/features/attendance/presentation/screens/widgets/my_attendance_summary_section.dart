import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/features/access/presentation/controllers/access_controller.dart';
import 'package:workaxis/features/employee_home/presentation/controllers/employee_home_controller.dart';
import 'package:workaxis/features/employee_home/presentation/screens/widgets/attendance_summary_card.dart';

/// The employee's monthly attendance summary at the top of My Attendance.
///
/// The figures come from the same summary Employee Home loads. When the page
/// is opened directly (before Home loaded anything) it asks for the summary
/// once; until then, or if that fails, the section stays hidden.
class MyAttendanceSummarySection extends StatefulWidget {
  const MyAttendanceSummarySection({super.key});

  @override
  State<MyAttendanceSummarySection> createState() =>
      _MyAttendanceSummarySectionState();
}

class _MyAttendanceSummarySectionState
    extends State<MyAttendanceSummarySection> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadIfMissing());
  }

  void _loadIfMissing() {
    if (!mounted) return;
    final home = context.read<EmployeeHomeController>();
    final access = context.read<AccessController>().accessContext;
    if (access == null || home.summary != null || home.isLoading) return;
    home.loadHomeSummary(access: access);
  }

  @override
  Widget build(BuildContext context) {
    final summary = context.watch<EmployeeHomeController>().summary;
    if (summary == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: AttendanceSummaryCard(summary: summary),
    );
  }
}

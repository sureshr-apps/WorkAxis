import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/app/routing/app_routes.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/core/constants/app_breakpoints.dart';
import 'package:workaxis/core/responsive/responsive_layout.dart';
import 'package:workaxis/core/widgets/app_page_header.dart';
import 'package:workaxis/core/widgets/error_state.dart';
import 'package:workaxis/features/access/presentation/controllers/branch_context_controller.dart';
import 'package:workaxis/features/access/presentation/controllers/access_controller.dart';
import 'package:workaxis/features/access/domain/models/branch_summary.dart';
import 'package:workaxis/features/attendance/domain/models/attendance_entry.dart'
    show AttendanceEntry;
import 'package:workaxis/features/attendance/domain/repositories/attendance_exceptions_repository.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_attendance_state.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_home_summary.dart';
import 'package:workaxis/features/employee_home/presentation/controllers/checkout_corrections_controller.dart';
import 'package:workaxis/features/employee_home/presentation/controllers/employee_home_controller.dart';
import 'package:workaxis/features/employee_home/presentation/screens/widgets/active_geofence_card.dart';
import 'package:workaxis/features/employee_home/presentation/screens/widgets/attendance_summary_card.dart';
import 'package:workaxis/features/employee_home/presentation/screens/widgets/checkout_correction_dialog.dart';
import 'package:workaxis/features/employee_home/presentation/screens/widgets/checkout_corrections_card.dart';
import 'package:workaxis/features/employee_home/presentation/screens/widgets/employee_returns_card.dart';
import 'package:workaxis/features/employee_home/presentation/screens/widgets/hero_attendance_card.dart';
import 'package:workaxis/features/employee_home/presentation/screens/widgets/home_header_badges.dart';
import 'package:workaxis/features/employee_home/presentation/screens/widgets/shift_simulator_bar.dart';
import 'package:workaxis/features/employee_home/presentation/screens/widgets/today_assignment_card.dart';
import 'package:workaxis/features/employee_home/presentation/services/self_attendance_action_coordinator.dart';

/// Employee Home screen implementing the approved Stitch design.
class EmployeeHomeScreen extends StatefulWidget {
  const EmployeeHomeScreen({super.key});

  @override
  State<EmployeeHomeScreen> createState() => _EmployeeHomeScreenState();
}

class _EmployeeHomeScreenState extends State<EmployeeHomeScreen> {
  bool _isPreparingAttendanceAction = false;

  /// Screen-owned: the corrections list lives and dies with this screen.
  late final CheckoutCorrectionsController _corrections =
      CheckoutCorrectionsController(
        repository: context.read<AttendanceExceptionsRepository>(),
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Always load on entry: a previous user's data must never be shown.
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _corrections.dispose();
    super.dispose();
  }

  /// [requestLocationPermission] is true only for the explicit location
  /// refresh button; entry and pull-to-refresh never show the OS prompt.
  Future<void> _load({bool requestLocationPermission = false}) async {
    final access = context.read<AccessController>().accessContext;
    if (access == null) return;
    unawaited(_corrections.load(access: access));
    final branchController = context.read<BranchContextController>();
    final homeController = context.read<EmployeeHomeController>();
    final activeBranch = branchController.activeBranch;
    await homeController.loadHomeSummary(
      access: activeBranch == null
          ? access
          : access.copyWith(activeBranch: activeBranch),
      requestLocationPermission: requestLocationPermission,
    );
    if (!mounted) return;

    final summary = homeController.summary;
    final hasOpenSession =
        summary?.currentStatus == AttendanceStatus.checkedIn ||
        summary?.currentStatus == AttendanceStatus.onBreak;
    if (hasOpenSession && summary?.branchId != null) {
      BranchSummary? sessionBranch;
      for (final branch in access.activeAssignedBranches) {
        if (branch.id == summary!.branchId) {
          sessionBranch = branch;
          break;
        }
      }

      if (sessionBranch != null &&
          branchController.activeBranch?.branchId != sessionBranch.id &&
          branchController.selectBranch(sessionBranch)) {
        await homeController.loadHomeSummary(
          access: access.copyWith(activeBranch: branchController.activeBranch),
          requestLocationPermission: requestLocationPermission,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<EmployeeHomeController>();
    final summary = controller.summary;
    return Scaffold(
      backgroundColor: AppColors.surface,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => _load(),
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: ResponsivePageContent(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (summary != null) ...[
                    _header(controller, summary),
                    const SizedBox(height: AppSpacing.lg),
                  ],
                  if (controller.isLoading)
                    const Padding(
                      padding: EdgeInsets.symmetric(
                        vertical: AppSpacing.xxl * 2,
                      ),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (controller.hasError)
                    ErrorState(
                      message:
                          controller.errorMessage ??
                          'An error occurred loading the dashboard.',
                      onRetry: () => _load(),
                    )
                  else if (summary != null)
                    _body(controller, summary),
                  const SizedBox(height: AppSpacing.xxl),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(
    EmployeeHomeController controller,
    EmployeeHomeSummary summary,
  ) {
    // Demo controls exist only for the mock backend in debug builds.
    final simulationBar = controller.simulator == null
        ? null
        : ShiftSimulatorBar(
            currentStatus: summary.currentStatus,
            onStatusChanged: controller.setSimulatedStatus,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppPageHeader(
          title: 'Home',
          subtitle:
              '${summary.employeeName} • ${summary.organizationName} • ${summary.branchName}',
        ),
        const SizedBox(height: AppSpacing.sm),
        HomeHeaderBadges(summary: summary),
        if (simulationBar != null) ...[
          const SizedBox(height: AppSpacing.md),
          simulationBar,
        ],
      ],
    );
  }

  Widget _body(EmployeeHomeController controller, EmployeeHomeSummary summary) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final leftColumn = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ValueListenableBuilder<int>(
              valueListenable: controller.clockTick,
              builder: (context, _, _) => HeroAttendanceCard(
                summary: controller.summary ?? summary,
                isProcessing:
                    controller.isActionProcessing ||
                    _isPreparingAttendanceAction,
                processingAction: controller.processingAction,
                onPrimaryAction: () => _handlePrimaryAction(controller),
                onCheckOut: () =>
                    _handlePrimaryAction(controller, checkOut: true),
                checkoutNotice: controller.checkoutNotice,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            ListenableBuilder(
              listenable: _corrections,
              builder: (context, _) {
                if (!CheckoutCorrectionsCard.isVisible(_corrections)) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                  child: CheckoutCorrectionsCard(
                    controller: _corrections,
                    // Not awaited: the tile button must not spin while
                    // the dialog is open.
                    onRequestCorrection: (entry) =>
                        unawaited(_openCorrection(entry)),
                  ),
                );
              },
            ),
            ActiveGeofenceCard(
              summary: summary,
              onRefreshLocation: summary.requireGeolocation
                  ? () => _load(requestLocationPermission: true)
                  : null,
            ),
          ],
        );
        final rightColumn = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (TodayAssignmentCard.hasContent(summary)) ...[
              TodayAssignmentCard(summary: summary),
              const SizedBox(height: AppSpacing.lg),
            ],
            AttendanceSummaryCard(
              summary: summary,
              onViewHistory: () => context.go(AppRoutes.employeeAttendance),
            ),
            const SizedBox(height: AppSpacing.lg),
            EmployeeReturnsCard(
              summary: summary,
              onSubmitReturn: () => context.go(AppRoutes.employeeReturns),
              onViewReturns: () => context.go(AppRoutes.employeeReturns),
            ),
          ],
        );

        if (constraints.maxWidth >= AppBreakpoints.employeeHomeWide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 7, child: leftColumn),
              const SizedBox(width: AppSpacing.lg),
              Expanded(flex: 5, child: rightColumn),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            leftColumn,
            const SizedBox(height: AppSpacing.lg),
            rightColumn,
          ],
        );
      },
    );
  }

  Future<void> _openCorrection(AttendanceEntry entry) async {
    _corrections.clearSubmitError();
    final sent = await showCheckoutCorrectionDialog(
      context: context,
      entry: entry,
      onSubmit: (checkOutAt, reason) => _corrections.requestCorrection(
        entryId: entry.id,
        checkOutAt: checkOutAt,
        reason: reason,
      ),
      failureMessage: () => _corrections.submitErrorMessage,
    );
    if (!mounted || sent != true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Correction request sent. Your manager will review it.'),
      ),
    );
  }

  /// The open session passed its maximum length: ask when they left, close
  /// it with a correction, then reload so Check In appears.
  Future<void> _openSessionLimit(AttendanceEntry entry) async {
    _corrections.clearSubmitError();
    final sent = await showCheckoutCorrectionDialog(
      context: context,
      entry: entry,
      mode: CheckoutCorrectionMode.closeSession,
      onSubmit: (checkOutAt, reason) => _corrections.closeSessionWithCorrection(
        checkOutAt: checkOutAt,
        reason: reason,
      ),
      failureMessage: () => _corrections.submitErrorMessage,
    );
    if (!mounted || sent != true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Correction sent. You can check in now.')),
    );
    await _load();
  }

  Future<void> _handlePrimaryAction(
    EmployeeHomeController controller, {
    bool checkOut = false,
  }) => SelfAttendanceActionCoordinator.perform(
    context: context,
    controller: controller,
    checkOut: checkOut,
    onPreparingChanged: (value) {
      if (mounted) setState(() => _isPreparingAttendanceAction = value);
    },
    onSessionLimitExceeded: _openSessionLimit,
  );
}

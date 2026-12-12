import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/app/routing/app_routes.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/widgets/app_button.dart';
import 'package:workaxis/core/widgets/app_page_header.dart';
import 'package:workaxis/core/widgets/page_breadcrumb.dart';
import 'package:workaxis/core/responsive/responsive_page_content.dart';
import 'package:workaxis/features/access/presentation/controllers/access_controller.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/access/presentation/controllers/branch_context_controller.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/payroll/domain/services/payslip_audience.dart';
import 'package:workaxis/features/payroll/data/payroll_export_service.dart'
    deferred as payroll_exports;
import 'package:workaxis/features/payroll/domain/models/monthly_payroll.dart';
import 'package:workaxis/features/payroll/presentation/controllers/payslips_controller.dart';
import 'package:workaxis/features/payroll/domain/repositories/payroll_repository.dart';
import 'package:workaxis/features/payroll/presentation/widgets/branch_payroll_summary_card.dart';
import 'package:workaxis/features/payroll/presentation/widgets/payroll_overview_card.dart';
import 'package:workaxis/features/payroll/presentation/widgets/payroll_record_card.dart';
import 'package:workaxis/features/employees/domain/models/organization_member.dart';
import 'package:workaxis/features/employees/presentation/screens/widgets/staff_picker.dart';
import 'package:workaxis/features/employees/domain/repositories/organization_members_repository.dart';

class PayslipsScreen extends StatefulWidget {
  const PayslipsScreen({super.key});

  @override
  State<PayslipsScreen> createState() => _PayslipsScreenState();
}

enum _PayslipTab { mine, employee, summary }

class _PayslipsScreenState extends State<PayslipsScreen> {
  late DateTime _month;
  _PayslipTab _tab = _PayslipTab.mine;
  String? _selectedEmployeeId;
  OrganizationMember? _selectedEmployee;
  String? _lastBranchId;
  bool _initializedBranch = false;

  String get _monthKey => DateFormat('yyyy-MM').format(_month);

  @override
  void initState() {
    super.initState();
    _month = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final role = context.read<AccessController>().accessContext?.user.role;
    if (role == UserRole.orgAdmin) {
      _tab = _PayslipTab.summary;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  _PayslipTab _effectiveTab(UserRole? role) =>
      (role == UserRole.orgAdmin && _tab == _PayslipTab.mine)
      ? _PayslipTab.summary
      : _tab;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final branchId = context
        .watch<BranchContextController>()
        .activeBranch
        ?.branchId;
    if (!_initializedBranch) {
      _initializedBranch = true;
      _lastBranchId = branchId;
      return;
    }
    if (branchId == _lastBranchId) return;
    _lastBranchId = branchId;
    _selectedEmployee = null;
    _selectedEmployeeId = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    final access = context.read<AccessController>().accessContext;
    if (access == null) return;
    final activeBranchId = context
        .read<BranchContextController>()
        .activeBranch
        ?.branchId;
    final activeTab = _effectiveTab(access.user.role);
    if (activeTab == _PayslipTab.employee && _selectedEmployeeId == null) {
      context.read<PayslipsController>().reset();
      return;
    }
    final view = switch (activeTab) {
      _PayslipTab.mine => PayrollView.self,
      _PayslipTab.employee => PayrollView.employee,
      _PayslipTab.summary =>
        access.user.role == UserRole.branchManager
            ? PayrollView.branchSummary
            : PayrollView.organizationSummary,
    };
    await context.read<PayslipsController>().load(
      access: access,
      month: _monthKey,
      activeBranchId: activeBranchId,
      view: view,
      selectedMemberId: _selectedEmployeeId,
    );
  }

  Future<void> _chooseEmployee(
    UserAccessContext access,
    String? activeBranchId,
  ) async {
    final selected = await showStaffPicker(
      context,
      repository: context.read<OrganizationMembersRepository>(),
      access: access,
      includeManagers: _includesManagers,
      branchId: access.user.role == UserRole.branchManager
          ? activeBranchId
          : null,
      activeOnly: false,
    );
    if (!mounted ||
        selected == null ||
        _effectiveTab(access.user.role) != _PayslipTab.employee) {
      return;
    }
    final branch = context
        .read<BranchContextController>()
        .activeBranch
        ?.branchId;
    if (access.user.role == UserRole.branchManager &&
        branch != activeBranchId) {
      return;
    }
    setState(() {
      _selectedEmployee = selected;
      _selectedEmployeeId = selected.id;
    });
    await _load();
  }

  bool get _includesManagers {
    final viewer = context.read<AccessController>().accessContext?.user.role;
    return viewer != null && PayslipAudience.includesManagers(viewer);
  }

  Future<void> _selectTab(_PayslipTab tab) async {
    setState(() {
      _tab = tab;
      _selectedEmployeeId = null;
      _selectedEmployee = null;
    });
    context.read<PayslipsController>().reset();
    if (tab != _PayslipTab.employee) await _load();
  }

  void _moveMonth(int months) {
    setState(() => _month = DateTime(_month.year, _month.month + months, 1));
    _load();
  }

  Future<void> _chooseMonth() async {
    final maxYear = DateTime.now().year + 2;
    var pickerYear = _month.year.clamp(2015, maxYear);
    var pickerMonth = _month.month;
    const monthNames = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final picked = await showDialog<DateTime>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Select Month & Year'),
          content: SizedBox(
            width: 300,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.chevron_left),
                      tooltip: 'Previous year',
                      onPressed: pickerYear > 2015
                          ? () => setDialogState(() => pickerYear--)
                          : null,
                    ),
                    Text(
                      '$pickerYear',
                      style: AppTypography.titleMedium.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.chevron_right),
                      tooltip: 'Next year',
                      onPressed: pickerYear < maxYear
                          ? () => setDialogState(() => pickerYear++)
                          : null,
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                GridView.count(
                  shrinkWrap: true,
                  crossAxisCount: 3,
                  mainAxisSpacing: AppSpacing.xs,
                  crossAxisSpacing: AppSpacing.xs,
                  childAspectRatio: 2.2,
                  children: [
                    for (var m = 1; m <= 12; m++)
                      ChoiceChip(
                        label: Center(child: Text(monthNames[m - 1])),
                        selected: pickerYear == _month.year && m == pickerMonth,
                        onSelected: (_) =>
                            Navigator.of(dialogContext)
                                .pop(DateTime(pickerYear, m, 1)),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _month = picked);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final access = context.watch<AccessController>().accessContext;
    final controller = context.watch<PayslipsController>();
    final payroll = controller.payroll;
    final role = access?.user.role;
    final hasEmployeeViews =
        role == UserRole.branchManager || role == UserRole.orgAdmin;
    final activeTab = _effectiveTab(role);
    final isSummaryView = activeTab == _PayslipTab.summary;
    final summary = payroll?.summary;
    var total = summary?.grossPay ?? 0.0;
    var payslipCount = summary?.availableCount ?? 0;
    var payableHours = summary?.payableHours ?? 0.0;
    var payableWorkdays = summary?.payableWorkdays ?? 0.0;
    var overtimeHours = summary?.overtimeHours ?? 0.0;
    var approvedOvertimeHours = summary?.approvedOvertimeHours ?? 0.0;
    var overtimePay = summary?.overtimePay ?? 0.0;
    if (summary == null && payroll != null) {
      for (final record in payroll.records) {
        if (!record.available) continue;
        payslipCount++;
        total += record.grossPay;
        payableHours += record.payableHours;
        payableWorkdays += record.payableWorkdays;
        overtimeHours += record.overtimeHours;
        approvedOvertimeHours += record.approvedOvertimeHours;
        overtimePay += record.overtimePay;
      }
    }

    return Scaffold(
      backgroundColor: AppColors.surface,
      body: SafeArea(
        child: SingleChildScrollView(
          child: ResponsivePageContent(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PageBreadcrumb(
                  backLabel: 'Home',
                  currentLabel: 'Payslips',
                  onBack: () => context.go(_homeRoute(access?.user.role)),
                ),
                const SizedBox(height: AppSpacing.md),
                const AppPageHeader(
                  eyebrow: 'Payroll',
                  title: 'Payslips',
                  subtitle: 'Review monthly pay and download payslips.',
                ),
                const SizedBox(height: AppSpacing.lg),
                _monthControls(controller),
                if (hasEmployeeViews) ...[
                  const SizedBox(height: AppSpacing.md),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.xs),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceContainerLow,
                      borderRadius: AppSpacing.roundedMd,
                    ),
                    child: SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<_PayslipTab>(
                        showSelectedIcon: false,
                        style: SegmentedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.xs,
                          ),
                        ),
                        segments: [
                          if (role != UserRole.orgAdmin)
                            const ButtonSegment(
                              value: _PayslipTab.mine,
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'My payslips',
                                  maxLines: 1,
                                  softWrap: false,
                                ),
                              ),
                              icon: Icon(Icons.person_outline),
                            ),
                          const ButtonSegment(
                            value: _PayslipTab.employee,
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'Employee payslip',
                                maxLines: 1,
                                softWrap: false,
                              ),
                            ),
                            icon: Icon(Icons.groups_outlined),
                          ),
                          ButtonSegment(
                            value: _PayslipTab.summary,
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                role == UserRole.orgAdmin
                                    ? 'All branches'
                                    : 'Branch summary',
                                maxLines: 1,
                                softWrap: false,
                              ),
                            ),
                            icon: const Icon(Icons.summarize_outlined),
                          ),
                        ],
                        selected: {activeTab},
                        onSelectionChanged: (selection) =>
                            _selectTab(selection.first),
                      ),
                    ),
                  ),
                ],
                if (activeTab == _PayslipTab.employee) ...[
                  const SizedBox(height: AppSpacing.md),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceContainerLowest,
                      border: Border.all(color: AppColors.outlineSubtle),
                      borderRadius: AppSpacing.roundedMd,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.person_search_outlined,
                              color: AppColors.primary,
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Text(
                              _includesManagers
                                  ? 'Choose an employee or Branch Manager'
                                  : 'Choose an employee',
                              style: AppTypography.titleMedium.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        StaffPickerField(
                          label: _includesManagers
                              ? 'Employee or Branch Manager'
                              : 'Employee',
                          value: _selectedEmployee?.fullName,
                          onTap: access == null
                              ? null
                              : () => _chooseEmployee(access, _lastBranchId),
                        ),
                      ],
                    ),
                  ),
                ],
                if (controller.errorMessage != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  _MessagePanel(
                    message: controller.errorMessage!,
                    icon: Icons.error_outline,
                    color: AppColors.statusUrgent,
                    onRetry: _load,
                  ),
                ],
                if (controller.isLoading) ...[
                  const SizedBox(height: AppSpacing.xl),
                  const Center(child: CircularProgressIndicator()),
                ] else if (activeTab == _PayslipTab.employee &&
                    _selectedEmployeeId == null) ...[
                  const SizedBox(height: AppSpacing.lg),
                  const _MessagePanel(
                    message: 'Select an employee to view one monthly payslip.',
                    icon: Icons.person_search_outlined,
                    color: AppColors.onSurfaceVariant,
                  ),
                ] else if (payroll != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  PayrollOverviewCard(
                    totalGross: total,
                    employeeCount: payslipCount,
                    basis: payroll.basis,
                    overtimeEnabled: payroll.overtimeEnabled,
                    monthLabel: DateFormat('MMMM yyyy').format(_month),
                    payableHours: payableHours,
                    payableWorkdays: payableWorkdays,
                    overtimeHours: overtimeHours,
                    approvedOvertimeHours: approvedOvertimeHours,
                    overtimePay: overtimePay,
                  ),
                  if (isSummaryView) ...[
                    const SizedBox(height: AppSpacing.lg),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Branch breakdown',
                                style: AppTypography.titleLarge.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                role == UserRole.orgAdmin
                                    ? '${payroll.branchSummaries.length} branches in this organization'
                                    : 'For your active branch',
                                style: AppTypography.bodySmall.copyWith(
                                  color: AppColors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        AppButton.outlined(
                          text: 'Export XLSX',
                          iconData: Icons.download_outlined,
                          isFullWidth: false,
                          onPressed: () => _exportSummaryXlsx(payroll),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    if (payroll.branchSummaries.isEmpty)
                      const _EmptyPayroll()
                    else
                      for (final branch in payroll.branchSummaries) ...[
                        BranchPayrollSummaryCard(
                          branch: branch,
                          basis: payroll.basis,
                          overtimeEnabled: payroll.overtimeEnabled,
                        ),
                        const SizedBox(height: AppSpacing.sm),
                      ],
                    if (payroll.branchSummaries.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceContainerLow,
                          borderRadius: AppSpacing.roundedMd,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.info_outline,
                              size: 18,
                              color: AppColors.onSurfaceVariant,
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Text(
                                'Employees assigned to multiple branches are allocated evenly across branch summaries.',
                                style: AppTypography.bodySmall.copyWith(
                                  color: AppColors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ] else ...[
                    const SizedBox(height: AppSpacing.lg),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _tab == _PayslipTab.employee
                                ? 'Employee payslip'
                                : 'My payslip',
                            style: AppTypography.titleLarge,
                          ),
                        ),
                        AppButton.outlined(
                          text: 'Export XLSX',
                          iconData: Icons.download_outlined,
                          isFullWidth: false,
                          onPressed: payroll.records.isEmpty
                              ? null
                              : () => _exportXlsx(payroll),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    if (payroll.records.isEmpty)
                      const _EmptyPayroll()
                    else
                      ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: payroll.records.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: AppSpacing.md),
                        itemBuilder: (context, index) => PayrollRecordCard(
                          record: payroll.records[index],
                          month: payroll.month,
                          basis: payroll.basis,
                          overtimeEnabled: payroll.overtimeEnabled,
                          onExportPdf: _exportPdf,
                        ),
                      ),
                  ],
                ],
                const SizedBox(height: AppSpacing.xxl),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _monthControls(PayslipsController controller) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        border: Border.all(color: AppColors.outlineSubtle),
        borderRadius: AppSpacing.roundedMd,
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Previous month',
            onPressed: controller.isLoading ? null : () => _moveMonth(-1),
            icon: const Icon(Icons.chevron_left),
          ),
          Expanded(
            child: TextButton.icon(
              onPressed: controller.isLoading ? null : _chooseMonth,
              icon: const Icon(Icons.calendar_month_outlined),
              label: Text(
                DateFormat('MMMM yyyy').format(_month),
                style: AppTypography.titleMedium.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Next month',
            onPressed: controller.isLoading ? null : () => _moveMonth(1),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
    );
  }

  bool _isExporting = false;

  Future<void> _exportXlsx(MonthlyPayroll payroll) async {
    if (_isExporting) return;
    _isExporting = true;
    try {
      await payroll_exports.loadLibrary();
      await payroll_exports.PayrollExportService().exportMonthlyXlsx(payroll);
      if (mounted) _toast('Monthly XLSX exported.');
    } catch (_) {
      if (mounted) _toast('The XLSX export could not be saved.');
    } finally {
      _isExporting = false;
    }
  }

  Future<void> _exportSummaryXlsx(MonthlyPayroll payroll) async {
    if (_isExporting) return;
    _isExporting = true;
    try {
      await payroll_exports.loadLibrary();
      await payroll_exports.PayrollExportService().exportSummaryXlsx(payroll);
      if (mounted) _toast('Payroll summary exported.');
    } catch (_) {
      if (mounted) _toast('The payroll summary export could not be saved.');
    } finally {
      _isExporting = false;
    }
  }

  Future<void> _exportPdf(
    PayrollRecord record,
    String month,
    String basis,
    bool overtimeEnabled,
  ) async {
    if (_isExporting) return;
    _isExporting = true;
    try {
      await payroll_exports.loadLibrary();
      await payroll_exports.PayrollExportService().exportIndividualPdf(
        record: record,
        month: month,
        payBasis: basis,
        overtimeEnabled: overtimeEnabled,
      );
      if (mounted) _toast('Payslip PDF exported.');
    } catch (_) {
      if (mounted) _toast('The payslip PDF could not be saved.');
    } finally {
      _isExporting = false;
    }
  }

  void _toast(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  String _homeRoute(UserRole? role) => switch (role) {
    UserRole.orgAdmin => AppRoutes.orgAdminWorkspace,
    UserRole.branchManager => AppRoutes.branchManagerWorkspace,
    _ => AppRoutes.employeeWorkspace,
  };
}

class _EmptyPayroll extends StatelessWidget {
  const _EmptyPayroll();
  @override
  Widget build(BuildContext context) => const _MessagePanel(
    message:
        'No payslip records are available for this month and access scope.',
    icon: Icons.receipt_long_outlined,
    color: AppColors.onSurfaceVariant,
  );
}

class _MessagePanel extends StatelessWidget {
  const _MessagePanel({
    required this.message,
    required this.icon,
    required this.color,
    this.onRetry,
  });
  final String message;
  final IconData icon;
  final Color color;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(AppSpacing.md),
    decoration: BoxDecoration(
      color: AppColors.surfaceContainerLowest,
      border: Border.all(color: AppColors.outlineSubtle),
      borderRadius: AppSpacing.roundedMd,
    ),
    child: Wrap(
      spacing: AppSpacing.md,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: color),
              const SizedBox(width: AppSpacing.sm),
              Flexible(child: Text(message, style: AppTypography.bodyMedium)),
            ],
          ),
        ),
        if (onRetry != null)
          TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
      ],
    ),
  );
}

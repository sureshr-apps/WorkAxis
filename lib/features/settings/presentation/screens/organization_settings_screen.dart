import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/widgets/app_text_field.dart';
import 'package:workaxis/features/access/presentation/controllers/access_controller.dart';
import 'package:workaxis/features/leave_policy/presentation/widgets/leave_policy_section.dart';
import 'package:workaxis/features/settings/domain/models/organization_settings.dart';
import 'package:workaxis/features/settings/domain/validators/settings_validators.dart';
import 'package:workaxis/features/settings/presentation/controllers/settings_controller.dart';
import 'package:workaxis/features/settings/presentation/widgets/location_tracking_settings_section.dart';
import 'package:workaxis/features/settings/presentation/widgets/settings_page.dart';
import 'package:workaxis/features/settings/presentation/widgets/settings_section_card.dart';
import 'package:workaxis/features/settings/presentation/widgets/shift_session_settings_section.dart';

class OrganizationSettingsScreen extends StatefulWidget {
  const OrganizationSettingsScreen({super.key});

  @override
  State<OrganizationSettingsScreen> createState() =>
      _OrganizationSettingsScreenState();
}

class _OrganizationSettingsScreenState
    extends State<OrganizationSettingsScreen> {
  final _gracePeriodController = TextEditingController();
  final _earlyCheckInController = TextEditingController();
  final _checkoutReminderController = TextEditingController();
  final _overtimeReviewController = TextEditingController();
  final _maxSessionController = TextEditingController();
  final _locationWarningController = TextEditingController();
  final _locationAlertController = TextEditingController();

  bool _allowBreaks = OrganizationSettings.defaults.allowBreaks;
  bool _requireGeolocation = OrganizationSettings.defaults.requireGeolocation;
  bool _requireEmployeeAssetAcknowledgement =
      OrganizationSettings.defaults.requireEmployeeAssetAcknowledgement;
  bool _requireAttendanceSelfie =
      OrganizationSettings.defaults.requireAttendanceSelfie;
  bool _requireBranchManagerAttendance =
      OrganizationSettings.defaults.requireBranchManagerAttendance;
  PayCalculationBasis _payCalculationBasis =
      OrganizationSettings.defaults.payCalculationBasis;
  bool _overtimeEnabled = OrganizationSettings.defaults.overtimeEnabled;
  bool _allowShiftSwaps = OrganizationSettings.defaults.allowShiftSwaps;
  bool _requireManagerApprovalForShiftSwaps =
      OrganizationSettings.defaults.requireManagerApprovalForShiftSwaps;
  LateCheckInPolicy _lateCheckInPolicy =
      OrganizationSettings.defaults.lateCheckInPolicy;
  bool _trackLocationDuringShift =
      OrganizationSettings.defaults.trackLocationDuringShift;
  bool _countTrackingGaps =
      OrganizationSettings.defaults.countTrackingGapsAsUnauthorized;

  /// The loaded settings the form fields were last populated from.
  OrganizationSettings? _populatedFrom;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final access = context.read<AccessController>().accessContext;
    if (access == null) return;
    await context.read<SettingsController>().loadOrganization(access: access);
  }

  void _populate(OrganizationSettings settings) {
    if (identical(_populatedFrom, settings)) return;
    _populatedFrom = settings;
    _gracePeriodController.text = '${settings.gracePeriodMinutes}';
    _earlyCheckInController.text = '${settings.earlyCheckInMinutes}';
    _checkoutReminderController.text = '${settings.checkoutReminderMinutes}';
    _overtimeReviewController.text = '${settings.overtimeReviewMinutes}';
    _maxSessionController.text = '${settings.maxSessionHours}';
    _locationWarningController.text = '${settings.locationWarningMinutes}';
    _locationAlertController.text = '${settings.locationAlertMinutes}';
    _trackLocationDuringShift = settings.trackLocationDuringShift;
    _countTrackingGaps = settings.countTrackingGapsAsUnauthorized;
    _allowBreaks = settings.allowBreaks;
    _requireGeolocation = settings.requireGeolocation;
    _requireEmployeeAssetAcknowledgement =
        settings.requireEmployeeAssetAcknowledgement;
    _requireAttendanceSelfie = settings.requireAttendanceSelfie;
    _requireBranchManagerAttendance = settings.requireBranchManagerAttendance;
    _payCalculationBasis = settings.payCalculationBasis;
    _overtimeEnabled = settings.overtimeEnabled;
    _allowShiftSwaps = settings.allowShiftSwaps;
    _requireManagerApprovalForShiftSwaps =
        settings.requireManagerApprovalForShiftSwaps;
    _lateCheckInPolicy = settings.lateCheckInPolicy;
  }

  /// Unparseable numbers become -1 so validation reports the allowed range.
  OrganizationSettings _collect() => OrganizationSettings(
    geofenceRadiusMeters: OrganizationSettings.defaults.geofenceRadiusMeters,
    gracePeriodMinutes: int.tryParse(_gracePeriodController.text.trim()) ?? -1,
    earlyCheckInMinutes: _intOrInvalid(_earlyCheckInController),
    checkoutReminderMinutes: _intOrInvalid(_checkoutReminderController),
    overtimeReviewMinutes: _intOrInvalid(_overtimeReviewController),
    maxSessionHours: _intOrInvalid(_maxSessionController),
    trackLocationDuringShift: _trackLocationDuringShift && _requireGeolocation,
    locationWarningMinutes: _intOrInvalid(_locationWarningController),
    locationAlertMinutes: _intOrInvalid(_locationAlertController),
    countTrackingGapsAsUnauthorized: _countTrackingGaps,
    allowBreaks: _allowBreaks,
    requireGeolocation: _requireGeolocation,
    dailyDigest: OrganizationSettings.defaults.dailyDigest,
    returnAlerts: OrganizationSettings.defaults.returnAlerts,
    requireEmployeeAssetAcknowledgement: _requireEmployeeAssetAcknowledgement,
    requireAttendanceSelfie: _requireAttendanceSelfie,
    requireBranchManagerAttendance: _requireBranchManagerAttendance,
    payCalculationBasis: _payCalculationBasis,
    overtimeEnabled: _overtimeEnabled,
    allowShiftSwaps: _allowShiftSwaps,
    requireManagerApprovalForShiftSwaps: _requireManagerApprovalForShiftSwaps,
    lateCheckInPolicy: _lateCheckInPolicy,
  );

  int _intOrInvalid(TextEditingController controller) =>
      int.tryParse(controller.text.trim()) ?? -1;

  @override
  void dispose() {
    _gracePeriodController.dispose();
    _earlyCheckInController.dispose();
    _checkoutReminderController.dispose();
    _overtimeReviewController.dispose();
    _maxSessionController.dispose();
    _locationWarningController.dispose();
    _locationAlertController.dispose();
    super.dispose();
  }

  void _edited() => context.read<SettingsController>().clearSaveState();

  void _toast(String message, {required bool success}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: success
            ? AppColors.statusActive
            : AppColors.statusUrgent,
      ),
    );
  }

  Future<void> _saveSettings() async {
    final access = context.read<AccessController>().accessContext;
    if (access == null) {
      _toast('Sign in again to save settings.', success: false);
      return;
    }
    final controller = context.read<SettingsController>();
    final saved = await controller.saveOrganization(
      access: access,
      settings: _collect(),
    );
    if (!mounted) return;
    _toast(
      saved
          ? 'Organization settings saved.'
          : (controller.saveErrorMessage ??
                controller.validationErrors.values.firstOrNull ??
                'Settings could not be saved.'),
      success: saved,
    );
  }

  @override
  Widget build(BuildContext context) {
    final access = context.watch<AccessController>().accessContext;
    final settings = context.watch<SettingsController>();
    final org = access?.organization;
    final loaded = settings.organizationSettings;
    if (loaded != null) _populate(loaded);
    final errors = settings.validationErrors;

    return SettingsPage(
      eyebrow: 'Enterprise Administration',
      title: 'Organization Settings',
      subtitle: 'Manage the leave policy, asset receipt acknowledgment, attendance selfie verification, and organization contacts.',
      notice: 'Attendance selfie verification applies to employee self-service and to Branch Managers when their attendance workflow is enabled. It covers check-in, check-out, break start, and resume actions. Manager-recorded group attendance is unchanged. Asset acknowledgments already pending remain open if that setting is turned off.',
      controller: settings,
      status: settings.organizationStatus,
      hasLoaded: loaded != null,
      loadFallbackMessage: 'Could not load organization settings.',
      onRetry: _load,
      onSave: _saveSettings,
      pinSaveToBottom: true,
      children: [
        SettingsSectionCard(
          icon: Icons.payments_outlined,
          title: 'Payroll Calculation',
          subtitle: 'Choose the monthly pay basis and overtime policy',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsSwitchTile(
                value: _payCalculationBasis == PayCalculationBasis.workdays,
                onChanged: (value) {
                  setState(
                    () => _payCalculationBasis = value
                        ? PayCalculationBasis.workdays
                        : PayCalculationBasis.hours,
                  );
                  _edited();
                },
                title: 'Calculate by workdays',
                subtitle: 'When off, base pay uses payable hours against scheduled hours.',
              ),
              const Divider(height: 1, color: AppColors.outlineSubtle),
              SettingsSwitchTile(
                value: _overtimeEnabled,
                onChanged: (value) {
                  setState(() => _overtimeEnabled = value);
                  _edited();
                },
                title: 'Pay overtime',
                subtitle: 'Pays manager-approved time beyond scheduled daily hours at the regular hourly rate. Unapproved overtime is not paid.',
              ),
            ],
          ),
        ),
        const LeavePolicySection(),
        SettingsSectionCard(
          icon: Icons.business_outlined,
          title: 'Organization Information',
          subtitle: 'Identity and primary administrative contact coordinates',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsFieldPair(
                first: SettingsReadOnlyValue(
                  label: 'Organization Name',
                  value: org?.name ?? '—',
                ),
                second: SettingsReadOnlyValue(
                  label: 'Identifier Code',
                  value: org?.code ?? '—',
                  mono: true,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              const Divider(
                height: 1,
                thickness: 1,
                color: AppColors.outlineSubtle,
              ),
              const SizedBox(height: AppSpacing.md),
              SettingsFieldPair(
                first: SettingsReadOnlyValue(
                  label: 'Contact Email',
                  value: (org?.contactEmail?.isNotEmpty == true)
                      ? org!.contactEmail!
                      : '—',
                ),
                second: SettingsReadOnlyValue(
                  label: 'Contact Phone',
                  value: (org?.contactPhone?.isNotEmpty == true)
                      ? org!.contactPhone!
                      : '—',
                ),
              ),
            ],
          ),
        ),
        SettingsSectionCard(
          icon: Icons.inventory_2_outlined,
          title: 'Asset Management',
          subtitle: 'Control how employees confirm asset assignments',
          child: SettingsSwitchTile(
            value: _requireEmployeeAssetAcknowledgement,
            onChanged: (value) {
              setState(() => _requireEmployeeAssetAcknowledgement = value);
              _edited();
            },
            title: 'Require employee acknowledgment',
            subtitle: 'Employees confirm receipt of new assignments and transfers. Pending acknowledgments remain open if you turn this off.',
          ),
        ),
        SettingsSectionCard(
          icon: Icons.camera_alt_outlined,
          title: 'Attendance Selfie Verification',
          subtitle: 'Require a selfie for employee attendance actions',
          child: SettingsSwitchTile(
            value: _requireAttendanceSelfie,
            onChanged: (value) {
              setState(() => _requireAttendanceSelfie = value);
              _edited();
            },
            title: 'Require selfie for attendance',
            subtitle: 'Employees must take a selfie when checking in, checking out, starting a break, and resuming work. Organization Admins and Branch Managers can view each selfie in attendance records.',
          ),
        ),
        SettingsSectionCard(
          icon: Icons.badge_outlined,
          title: 'Branch Manager Attendance',
          subtitle: 'Require Branch Managers to record their own attendance',
          child: SettingsSwitchTile(
            value: _requireBranchManagerAttendance,
            onChanged: (value) {
              setState(() => _requireBranchManagerAttendance = value);
              _edited();
            },
            title: 'Require Branch Manager check-in and check-out',
            subtitle: 'When enabled, Branch Managers use the same GPS, selfie, and break rules as employees for their own attendance.',
          ),
        ),
        SettingsSectionCard(
          icon: Icons.pin_drop_outlined,
          title: 'Attendance & Geofencing Policies',
          subtitle: 'Configure late check-in handling, GPS verification, and break rules',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Late Check-In Policy',
                style: AppTypography.labelLarge.copyWith(
                  fontWeight: FontWeight.w500,
                  color: AppColors.onSurface,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                switch (_lateCheckInPolicy) {
                  LateCheckInPolicy.ignore => 'Flexible timings: late check-ins are allowed and not marked late.',
                  LateCheckInPolicy.markLate => 'Check-ins after the grace period are allowed and marked late.',
                  LateCheckInPolicy.block =>
                    'Check-ins after the grace period are blocked.',
                },
                style: AppTypography.bodySmall.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              SegmentedButton<LateCheckInPolicy>(
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                  ),
                ),
                segments: const [
                  ButtonSegment(
                    value: LateCheckInPolicy.ignore,
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Flexible', maxLines: 1, softWrap: false),
                    ),
                  ),
                  ButtonSegment(
                    value: LateCheckInPolicy.markLate,
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Mark late', maxLines: 1, softWrap: false),
                    ),
                  ),
                  ButtonSegment(
                    value: LateCheckInPolicy.block,
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Block check-in',
                        maxLines: 1,
                        softWrap: false,
                      ),
                    ),
                  ),
                ],
                selected: {_lateCheckInPolicy},
                onSelectionChanged: (selection) {
                  setState(() => _lateCheckInPolicy = selection.first);
                  _edited();
                },
              ),
              if (_lateCheckInPolicy != LateCheckInPolicy.ignore) ...[
                const SizedBox(height: AppSpacing.md),
                AppTextField(
                  controller: _gracePeriodController,
                  label: 'Check-in Grace Period (Minutes)',
                  errorText: errors[SettingsField.gracePeriod],
                  keyboardType: TextInputType.number,
                  onChanged: (_) => _edited(),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              SettingsSwitchTile(
                value: _requireGeolocation,
                onChanged: (value) {
                  setState(() => _requireGeolocation = value);
                  _edited();
                },
                title: 'Require Device GPS Fix for Attendance',
                subtitle: 'Requires a current GPS fix and enforces the branch boundary for employee attendance actions.',
              ),
              const Divider(
                height: 1,
                thickness: 1,
                color: AppColors.outlineSubtle,
              ),
              SettingsSwitchTile(
                value: _allowBreaks,
                onChanged: (value) {
                  setState(() => _allowBreaks = value);
                  _edited();
                },
                title: 'Allow Mid-Shift Break Recording',
                subtitle: 'Enables breakfast, tea, and meal break logs in the employee app',
              ),
            ],
          ),
        ),
        ShiftSessionSettingsSection(
          earlyCheckInController: _earlyCheckInController,
          checkoutReminderController: _checkoutReminderController,
          overtimeReviewController: _overtimeReviewController,
          maxSessionController: _maxSessionController,
          errors: errors,
          onChanged: _edited,
        ),
        SettingsSectionCard(
          icon: Icons.swap_horiz_outlined,
          title: 'Shift Swaps',
          subtitle: 'Allow same-role staff across branches to exchange shifts for a day',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsSwitchTile(
                value: _allowShiftSwaps,
                onChanged: (value) {
                  setState(() => _allowShiftSwaps = value);
                  _edited();
                },
                title: 'Allow shift swaps',
                subtitle: 'When enabled, employees and branch managers can request to swap a scheduled shift with a colleague of the same role.',
              ),
              if (_allowShiftSwaps) ...[
                const Divider(
                  height: 1,
                  thickness: 1,
                  color: AppColors.outlineSubtle,
                ),
                SettingsSwitchTile(
                  value: _requireManagerApprovalForShiftSwaps,
                  onChanged: (value) {
                    setState(
                      () => _requireManagerApprovalForShiftSwaps = value,
                    );
                    _edited();
                  },
                  title: 'Require manager approval',
                  subtitle: 'When enabled, a branch manager or admin must approve after both colleagues agree. When off, the swap is approved as soon as the colleague accepts.',
                ),
              ],
            ],
          ),
        ),
        LocationTrackingSettingsSection(
          requireGeolocation: _requireGeolocation,
          trackLocation: _trackLocationDuringShift,
          onTrackChanged: (value) {
            setState(() => _trackLocationDuringShift = value);
            _edited();
          },
          countTrackingGaps: _countTrackingGaps,
          onCountTrackingGapsChanged: (value) {
            setState(() => _countTrackingGaps = value);
            _edited();
          },
          warningController: _locationWarningController,
          alertController: _locationAlertController,
          errors: errors,
          onChanged: _edited,
        ),
      ],
    );
  }
}

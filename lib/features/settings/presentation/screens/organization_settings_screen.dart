import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/core/widgets/app_phone_field.dart';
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
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _geofenceRadiusController = TextEditingController();
  final _gracePeriodController = TextEditingController();
  final _earlyCheckInController = TextEditingController();
  final _checkoutReminderController = TextEditingController();
  final _overtimeReviewController = TextEditingController();
  final _maxSessionController = TextEditingController();
  final _locationWarningController = TextEditingController();
  final _locationAlertController = TextEditingController();

  bool _allowBreaks = OrganizationSettings.defaults.allowBreaks;
  bool _requireGeolocation = OrganizationSettings.defaults.requireGeolocation;
  bool _dailyDigest = OrganizationSettings.defaults.dailyDigest;
  bool _returnAlerts = OrganizationSettings.defaults.returnAlerts;
  bool _requireEmployeeAssetAcknowledgement =
      OrganizationSettings.defaults.requireEmployeeAssetAcknowledgement;
  bool _requireAttendanceSelfie =
      OrganizationSettings.defaults.requireAttendanceSelfie;
  bool _requireBranchManagerAttendance =
      OrganizationSettings.defaults.requireBranchManagerAttendance;
  PayCalculationBasis _payCalculationBasis =
      OrganizationSettings.defaults.payCalculationBasis;
  bool _overtimeEnabled = OrganizationSettings.defaults.overtimeEnabled;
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
    _emailController.text = settings.operationsEmail ?? '';
    _phoneController.text = settings.emergencyPhone ?? '';
    _geofenceRadiusController.text = '${settings.geofenceRadiusMeters}';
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
    _dailyDigest = settings.dailyDigest;
    _returnAlerts = settings.returnAlerts;
    _requireEmployeeAssetAcknowledgement =
        settings.requireEmployeeAssetAcknowledgement;
    _requireAttendanceSelfie = settings.requireAttendanceSelfie;
    _requireBranchManagerAttendance = settings.requireBranchManagerAttendance;
    _payCalculationBasis = settings.payCalculationBasis;
    _overtimeEnabled = settings.overtimeEnabled;
  }

  /// Unparseable numbers become -1 so validation reports the allowed range.
  OrganizationSettings _collect() => OrganizationSettings(
    geofenceRadiusMeters:
        int.tryParse(_geofenceRadiusController.text.trim()) ?? -1,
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
    dailyDigest: _dailyDigest,
    returnAlerts: _returnAlerts,
    requireEmployeeAssetAcknowledgement: _requireEmployeeAssetAcknowledgement,
    requireAttendanceSelfie: _requireAttendanceSelfie,
    requireBranchManagerAttendance: _requireBranchManagerAttendance,
    payCalculationBasis: _payCalculationBasis,
    overtimeEnabled: _overtimeEnabled,
    operationsEmail: _blankToNull(_emailController.text),
    emergencyPhone: _blankToNull(_phoneController.text),
  );

  int _intOrInvalid(TextEditingController controller) =>
      int.tryParse(controller.text.trim()) ?? -1;

  String? _blankToNull(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  @override
  void dispose() {
    _emailController.dispose();
    _phoneController.dispose();
    _geofenceRadiusController.dispose();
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
                first: AppTextField(
                  controller: _emailController,
                  label: 'Operations Contact Email',
                  errorText: errors[SettingsField.operationsEmail],
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.none,
                  onChanged: (_) => _edited(),
                ),
                second: AppPhoneField(
                  controller: _phoneController,
                  label: 'Emergency Support Phone',
                  errorText: errors[SettingsField.emergencyPhone],
                  onChanged: (_) => _edited(),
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
          subtitle:
              'Enforce branch perimeter thresholds and punch grace intervals',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsFieldPair(
                first: AppTextField(
                  controller: _geofenceRadiusController,
                  label: 'Default Geofence Radius (Meters)',
                  errorText: errors[SettingsField.geofenceRadius],
                  keyboardType: TextInputType.number,
                  onChanged: (_) => _edited(),
                ),
                second: AppTextField(
                  controller: _gracePeriodController,
                  label: 'Check-in Grace Period (Minutes)',
                  errorText: errors[SettingsField.gracePeriod],
                  keyboardType: TextInputType.number,
                  onChanged: (_) => _edited(),
                ),
              ),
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
        SettingsSectionCard(
          icon: Icons.notifications_active_outlined,
          title: 'Automated Operational Digests',
          subtitle: 'Select which automated operational alerts are dispatched to branch leadership',
          child: Column(
            children: [
              SettingsSwitchTile(
                value: _dailyDigest,
                onChanged: (value) {
                  setState(() => _dailyDigest = value);
                  _edited();
                },
                title: 'Daily Morning Attendance Digest',
                subtitle: 'Summarizes shift roster, late arrivals, and absent staff at 09:00 AM',
              ),
              const Divider(
                height: 1,
                thickness: 1,
                color: AppColors.outlineSubtle,
              ),
              SettingsSwitchTile(
                value: _returnAlerts,
                onChanged: (value) {
                  setState(() => _returnAlerts = value);
                  _edited();
                },
                title: 'High-Value Product Return Alerts',
                subtitle: 'Immediate alert when a return request exceeds standard batch limits',
              ),
            ],
          ),
        ),
      ],
    );
  }
}

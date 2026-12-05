import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/core/formatting/date_time_formatters.dart';
import 'package:workaxis/core/time/business_time.dart';
import 'package:workaxis/core/time/clock.dart';
import 'package:workaxis/core/widgets/app_button.dart';
import 'package:workaxis/core/widgets/app_text_field.dart';
import 'package:workaxis/features/access/domain/models/branch_summary.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/employees/domain/repositories/organization_members_repository.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request_draft.dart';
import 'package:workaxis/features/overtime/domain/services/overtime_window.dart';
import 'package:workaxis/features/overtime/presentation/overtime_window_label.dart';
import 'package:workaxis/features/overtime/presentation/widgets/overtime_employee_picker.dart';

/// Opens the form to ask for overtime. A manager or admin names an employee;
/// an employee asks for their own. Resolves true once the request is sent.
Future<bool?> showOvertimeRequestDialog({
  required BuildContext context,
  required UserAccessContext access,
  required String? activeBranchId,
  required OrganizationMembersRepository membersRepository,
  required Future<bool> Function(OvertimeRequestDraft draft) onSubmit,
  required String? Function() failureMessage,
  Now now = systemNow,
}) => showDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (_) => OvertimeRequestDialog(
    access: access,
    activeBranchId: activeBranchId,
    membersRepository: membersRepository,
    onSubmit: onSubmit,
    failureMessage: failureMessage,
    now: now,
  ),
);

class OvertimeRequestDialog extends StatefulWidget {
  const OvertimeRequestDialog({
    super.key,
    required this.access,
    required this.activeBranchId,
    required this.membersRepository,
    required this.onSubmit,
    required this.failureMessage,
    this.now = systemNow,
  });

  final UserAccessContext access;
  final String? activeBranchId;
  final OrganizationMembersRepository membersRepository;
  final Future<bool> Function(OvertimeRequestDraft draft) onSubmit;
  final String? Function() failureMessage;
  final Now now;

  @override
  State<OvertimeRequestDialog> createState() => _OvertimeRequestDialogState();
}

class _OvertimeRequestDialogState extends State<OvertimeRequestDialog> {
  final TextEditingController _reason = TextEditingController();
  late final bool _isEmployee;
  late final bool _branchLocked;
  late final List<BranchSummary> _branches;
  late DateTime _date;
  TimeOfDay _start = const TimeOfDay(hour: 18, minute: 0);
  TimeOfDay _end = const TimeOfDay(hour: 20, minute: 0);
  String? _branchId;
  String? _employeeId;
  String? _employeeError;
  String? _reasonError;
  String? _windowError;
  String? _formError;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    final role = widget.access.user.role;
    _isEmployee = role == UserRole.employee;
    _branchLocked = role == UserRole.branchManager;
    _branches = widget.access.activeAssignedBranches;
    _branchId = _branchLocked
        ? widget.activeBranchId
        : widget.access.activeBranch?.branchId ?? _branches.firstOrNull?.id;
    _date = BusinessTime.today(widget.now);
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  ({DateTime start, DateTime end}) get _window => OvertimeWindow.fromPicks(
    date: _date,
    startHour: _start.hour,
    startMinute: _start.minute,
    endHour: _end.hour,
    endMinute: _end.minute,
  );

  Future<void> _pickDate() async {
    final today = BusinessTime.today(widget.now);
    final picked = await showDatePicker(
      context: context,
      initialDate: _date.isBefore(today) ? today : _date,
      firstDate: today,
      lastDate: DateTime(today.year + 1, today.month, today.day),
    );
    if (picked != null && mounted) {
      setState(() {
        _date = picked;
        _windowError = null;
      });
    }
  }

  Future<void> _pickTime({required bool start}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: start ? _start : _end,
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (start) {
        _start = picked;
      } else {
        _end = picked;
      }
      _windowError = null;
    });
  }

  bool _validate() {
    final reason = _reason.text.trim();
    final window = _window;
    setState(() {
      _employeeError = !_isEmployee && _employeeId == null
          ? 'Choose an employee.'
          : null;
      _reasonError = reason.isEmpty
          ? 'Say why the overtime is needed.'
          : reason.length > 500
          ? 'Use 500 characters or fewer.'
          : null;
      _windowError = OvertimeWindow.validate(
        start: window.start,
        end: window.end,
        now: widget.now(),
      );
      _formError = null;
    });
    return _branchId != null &&
        _employeeError == null &&
        _reasonError == null &&
        _windowError == null;
  }

  Future<void> _save() async {
    if (!_validate()) return;
    final window = _window;
    setState(() => _isSaving = true);
    final saved = await widget.onSubmit(
      OvertimeRequestDraft(
        branchId: _branchId!,
        employeeMemberId: _isEmployee ? null : _employeeId,
        startAt: window.start,
        endAt: window.end,
        reason: _reason.text.trim(),
      ),
    );
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _isSaving = false;
        _formError =
            widget.failureMessage() ??
            'The request could not be sent. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final window = _window;
    return AlertDialog(
      title: Text(_isEmployee ? 'Ask for overtime' : 'Request overtime'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 620),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _isEmployee
                    ? 'A manager must accept before the window starts. Only '
                          'time you work inside an accepted window counts as '
                          'overtime.'
                    : 'The employee must accept before the window starts. Only '
                          'time worked inside an accepted window counts as '
                          'overtime.',
              ),
              const SizedBox(height: AppSpacing.lg),
              _branchField(),
              if (!_isEmployee) ...[
                const SizedBox(height: AppSpacing.md),
                OvertimeEmployeePicker(
                  access: widget.access,
                  branchId: _branchId,
                  membersRepository: widget.membersRepository,
                  selectedMemberId: _employeeId,
                  enabled: !_isSaving,
                  errorText: _employeeError,
                  onChanged: (id) => setState(() {
                    _employeeId = id;
                    _employeeError = null;
                  }),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              OutlinedButton.icon(
                onPressed: _isSaving ? null : _pickDate,
                icon: const Icon(Icons.event_outlined),
                label: Text(AppFormatters.formatDate(_date)),
              ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isSaving
                          ? null
                          : () => _pickTime(start: true),
                      icon: const Icon(Icons.schedule_outlined),
                      label: Text('From ${_start.format(context)}'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isSaving
                          ? null
                          : () => _pickTime(start: false),
                      icon: const Icon(Icons.schedule_outlined),
                      label: Text('To ${_end.format(context)}'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                '${OvertimeWindowLabel.range(window.start, window.end)} '
                '(India time)',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (_windowError != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  _windowError!,
                  style: const TextStyle(color: AppColors.error),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              AppTextField(
                controller: _reason,
                label: 'Reason',
                hintText: 'What needs to be done?',
                minLines: 2,
                maxLines: 4,
                maxLength: 500,
                errorText: _reasonError,
                enabled: !_isSaving,
              ),
              if (_formError != null) ...[
                const SizedBox(height: AppSpacing.md),
                Text(
                  _formError!,
                  style: const TextStyle(color: AppColors.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        AppButton.outlined(
          text: 'Cancel',
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
          isFullWidth: false,
        ),
        AppButton.primary(
          text: 'Send request',
          iconData: Icons.send_outlined,
          isLoading: _isSaving,
          onPressed: _isSaving || _branches.isEmpty ? null : _save,
          isFullWidth: false,
        ),
      ],
    );
  }

  Widget _branchField() {
    if (_branchLocked || _branches.length <= 1) {
      final branch = _branches.where((b) => b.id == _branchId).firstOrNull;
      return InputDecorator(
        decoration: const InputDecoration(labelText: 'Branch'),
        child: Text(branch?.name ?? 'Select an active branch first'),
      );
    }
    return DropdownButtonFormField<String>(
      initialValue: _branches.any((b) => b.id == _branchId) ? _branchId : null,
      decoration: const InputDecoration(labelText: 'Branch'),
      items: [
        for (final branch in _branches)
          DropdownMenuItem(
            value: branch.id,
            child: Text('${branch.name} · ${branch.code}'),
          ),
      ],
      onChanged: _isSaving
          ? null
          : (id) => setState(() {
              _branchId = id;
              _employeeId = null;
            }),
    );
  }
}

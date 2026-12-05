import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/formatting/date_time_formatters.dart';
import 'package:workaxis/core/widgets/app_text_field.dart';
import 'package:workaxis/core/widgets/async_confirmation_dialog.dart';
import 'package:workaxis/features/attendance/domain/models/checkout_correction.dart';
import 'package:workaxis/features/attendance/presentation/attendance_time_format.dart';
import 'package:workaxis/features/attendance/presentation/screens/widgets/attendance_dialogs.dart';

/// Confirms a check-out correction decision with an optional note. The
/// request runs inside the dialog; a failure keeps it open with the reason.
/// [onConfirm] receives the note (possibly empty).
Future<bool> confirmCorrectionDecision(
  BuildContext context, {
  required CheckoutCorrection correction,
  required CorrectionDecision decision,
  required Future<bool> Function(String note) onConfirm,
  String? Function()? failureMessage,
}) {
  final approve = decision == CorrectionDecision.approve;
  final title = approve ? 'Approve correction?' : 'Reject correction?';
  final requested = AttendanceTimeFormat.timeOnShift(
    correction.requestedCheckOutAt,
    correction.workDate,
  );
  final shift = AppFormatters.formatDate(correction.workDate);
  var note = '';
  return showAsyncConfirmationDialog(
    context: context,
    title: title,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          approve
              ? 'The check-out for ${correction.employeeName} on the $shift '
                    'shift will be set to $requested. Overtime follows the '
                    'accepted overtime requests.'
              : 'The check-out for ${correction.employeeName} on the $shift '
                    'shift stays as recorded. They can submit a new request.',
          style: AppTypography.bodyMedium,
        ),
        const SizedBox(height: AppSpacing.md),
        _NoteField(onChanged: (value) => note = value),
      ],
    ),
    confirmLabel: approve ? 'Approve' : 'Reject',
    destructive: !approve,
    onConfirm: () => onConfirm(note),
    failureMessage: failureMessage,
    dialogBuilder: (context, content, actions) => AttendanceDialogShell(
      title: title,
      actions: actions,
      children: [content],
    ),
  );
}

/// Owns its controller so it outlives the dialog's closing animation.
class _NoteField extends StatefulWidget {
  const _NoteField({required this.onChanged});

  final ValueChanged<String> onChanged;

  @override
  State<_NoteField> createState() => _NoteFieldState();
}

class _NoteFieldState extends State<_NoteField> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppTextField(
    controller: _controller,
    label: 'Note (optional)',
    hintText: 'Visible to the employee',
    maxLines: 3,
    maxLength: 500,
    onChanged: widget.onChanged,
  );
}

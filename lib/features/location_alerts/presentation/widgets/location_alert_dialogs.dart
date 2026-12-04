import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/formatting/date_time_formatters.dart';
import 'package:workaxis/core/widgets/app_text_field.dart';
import 'package:workaxis/core/widgets/async_confirmation_dialog.dart';
import 'package:workaxis/features/attendance/presentation/screens/widgets/attendance_dialogs.dart';
import 'package:workaxis/features/location_alerts/domain/models/location_alert.dart';

/// Longest note the server accepts for an authorization.
const int locationAlertNoteMaxLength = 500;

/// Excuses an outside period. A note is required; the request runs inside the
/// dialog and a failure keeps it open with the reason.
/// [onConfirm] receives the trimmed note.
Future<bool> confirmAuthorizeLocationAlert(
  BuildContext context, {
  required LocationAlert alert,
  required Future<bool> Function(String note) onConfirm,
  String? Function()? failureMessage,
}) {
  var note = '';
  String? validationError;
  const title = 'Authorize this period?';
  return showAsyncConfirmationDialog(
    context: context,
    title: title,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Authorizing removes this period from ${alert.employeeName}\'s '
          'unauthorized outside time on the '
          '${AppFormatters.formatDate(alert.workDate)} shift.',
          style: AppTypography.bodyMedium,
        ),
        const SizedBox(height: AppSpacing.md),
        _NoteField(onChanged: (value) => note = value),
      ],
    ),
    confirmLabel: 'Authorize',
    onConfirm: () async {
      final trimmed = note.trim();
      validationError = trimmed.isEmpty
          ? 'Add a note explaining why this period is authorized.'
          : null;
      if (validationError != null) return false;
      return onConfirm(trimmed);
    },
    failureMessage: () => validationError ?? failureMessage?.call(),
    dialogBuilder: (context, content, actions) => AttendanceDialogShell(
      title: title,
      actions: actions,
      children: [content],
    ),
  );
}

/// Confirms an outside period as unauthorized (or puts an authorized one back).
Future<bool> confirmUnauthorizeLocationAlert(
  BuildContext context, {
  required LocationAlert alert,
  required Future<bool> Function() onConfirm,
  String? Function()? failureMessage,
}) {
  final wasAuthorized =
      alert.authorization == LocationAlertAuthorization.authorized;
  final title = wasAuthorized
      ? 'Mark as unauthorized?'
      : 'Confirm as unauthorized?';
  return showAsyncConfirmationDialog(
    context: context,
    title: title,
    content: Text(
      wasAuthorized
          ? 'This period counts as unauthorized outside time for '
                '${alert.employeeName} again.'
          : 'This period stays in ${alert.employeeName}\'s unauthorized '
                'outside time on the '
                '${AppFormatters.formatDate(alert.workDate)} shift.',
      style: AppTypography.bodyMedium,
    ),
    confirmLabel: wasAuthorized ? 'Mark unauthorized' : 'Confirm unauthorized',
    destructive: true,
    onConfirm: onConfirm,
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
    label: 'Note (required)',
    hintText: 'Why is this period authorized?',
    maxLines: 3,
    maxLength: locationAlertNoteMaxLength,
    onChanged: widget.onChanged,
  );
}

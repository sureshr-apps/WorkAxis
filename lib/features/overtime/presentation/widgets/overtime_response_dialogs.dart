import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/widgets/app_text_field.dart';
import 'package:workaxis/core/widgets/async_confirmation_dialog.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request_draft.dart';
import 'package:workaxis/features/overtime/presentation/overtime_window_label.dart';

/// Confirms accepting or declining [request]. A decline can carry a note for
/// the other side. The request runs inside the dialog; a failure keeps it open
/// with the reason. [onConfirm] receives the note (possibly empty).
Future<bool> confirmOvertimeResponse(
  BuildContext context, {
  required OvertimeRequest request,
  required OvertimeResponse response,
  required Future<bool> Function(String note) onConfirm,
  String? Function()? failureMessage,
}) {
  final accept = response == OvertimeResponse.accept;
  final window = OvertimeWindowLabel.range(request.startAt, request.endAt);
  var note = '';
  return showAsyncConfirmationDialog(
    context: context,
    title: accept ? 'Accept overtime?' : 'Decline overtime?',
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          accept
              ? 'You agree to work overtime for ${request.employeeName} '
                    '$window. Only time worked inside this window counts as '
                    'overtime.'
              : 'Overtime for ${request.employeeName} $window will not go '
                    'ahead.',
          style: AppTypography.bodyMedium,
        ),
        if (!accept) ...[
          const SizedBox(height: AppSpacing.md),
          _NoteField(onChanged: (value) => note = value),
        ],
      ],
    ),
    confirmLabel: accept ? 'Accept' : 'Decline',
    destructive: !accept,
    onConfirm: () => onConfirm(note),
    failureMessage: failureMessage,
  );
}

/// Confirms withdrawing [request] before its window starts.
Future<bool> confirmOvertimeCancel(
  BuildContext context, {
  required OvertimeRequest request,
  required Future<bool> Function() onConfirm,
  String? Function()? failureMessage,
}) => showAsyncConfirmationDialog(
  context: context,
  title: 'Cancel overtime request?',
  content: Text(
    'The overtime for ${request.employeeName} '
    '${OvertimeWindowLabel.range(request.startAt, request.endAt)} will be '
    'cancelled and no overtime will count for it.',
    style: AppTypography.bodyMedium,
  ),
  confirmLabel: 'Cancel request',
  destructive: true,
  onConfirm: onConfirm,
  failureMessage: failureMessage,
);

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
    hintText: 'Visible to the other person',
    maxLines: 3,
    maxLength: 500,
    onChanged: widget.onChanged,
  );
}

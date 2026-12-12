import 'package:flutter/material.dart';
import 'package:workaxis/app/theme/app_colors.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/widgets/app_button.dart';
import 'package:workaxis/core/widgets/app_text_field.dart';
import 'package:workaxis/features/shift_swaps/domain/models/shift_swap_request.dart';

Future<bool> showShiftSwapRequestDialog({
  required BuildContext context,
  required DateTime initialDate,
  required Future<List<ShiftSwapPeer>> Function(String workDate) loadPeers,
  required Future<ShiftSwapRequest?> Function(
    String workDate,
    String peerMemberId,
    String reason,
  )
  onSubmit,
  required String? Function() failureMessage,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => _ShiftSwapRequestDialog(
      initialDate: initialDate,
      loadPeers: loadPeers,
      onSubmit: onSubmit,
      failureMessage: failureMessage,
    ),
  );
  return result == true;
}

class _ShiftSwapRequestDialog extends StatefulWidget {
  const _ShiftSwapRequestDialog({
    required this.initialDate,
    required this.loadPeers,
    required this.onSubmit,
    required this.failureMessage,
  });

  final DateTime initialDate;
  final Future<List<ShiftSwapPeer>> Function(String workDate) loadPeers;
  final Future<ShiftSwapRequest?> Function(
    String workDate,
    String peerMemberId,
    String reason,
  )
  onSubmit;
  final String? Function() failureMessage;

  @override
  State<_ShiftSwapRequestDialog> createState() =>
      _ShiftSwapRequestDialogState();
}

class _ShiftSwapRequestDialogState extends State<_ShiftSwapRequestDialog> {
  late DateTime _selectedDate;
  final _reasonController = TextEditingController();
  List<ShiftSwapPeer> _peers = const [];
  String? _selectedPeerMemberId;
  bool _loadingPeers = false;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selectedDate = DateTime(
      widget.initialDate.year,
      widget.initialDate.month,
      widget.initialDate.day,
    );
    _fetchPeers();
  }

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  Future<void> _fetchPeers() async {
    setState(() {
      _loadingPeers = true;
      _error = null;
      _selectedPeerMemberId = null;
    });
    try {
      final peers = await widget.loadPeers(_formatDate(_selectedDate));
      if (!mounted) return;
      setState(() {
        _peers = peers;
        _selectedPeerMemberId = peers.isNotEmpty ? peers.first.memberId : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _peers = const [];
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _loadingPeers = false);
    }
  }

  Future<void> _pickDate() async {
    final today = DateTime(
      widget.initialDate.year,
      widget.initialDate.month,
      widget.initialDate.day,
    );
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: today,
      lastDate: today.add(const Duration(days: 60)),
    );
    if (picked == null || !mounted) return;
    setState(() => _selectedDate = picked);
    await _fetchPeers();
  }

  Future<void> _submit() async {
    final peerId = _selectedPeerMemberId;
    final reason = _reasonController.text.trim();
    if (peerId == null) {
      setState(() => _error = 'Select a colleague to swap with.');
      return;
    }
    if (reason.isEmpty) {
      setState(() => _error = 'Please enter a reason for the shift swap.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final created = await widget.onSubmit(
      _formatDate(_selectedDate),
      peerId,
      reason,
    );
    if (!mounted) return;
    if (created != null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _submitting = false;
        _error = widget.failureMessage() ?? 'Could not submit shift swap.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dateText = _formatDate(_selectedDate);
    return AlertDialog(
      title: const Text('Request Shift Swap'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OutlinedButton.icon(
                onPressed: _submitting ? null : _pickDate,
                icon: const Icon(Icons.calendar_today_outlined, size: 18),
                label: Text('Shift Date: $dateText'),
              ),
              const SizedBox(height: AppSpacing.md),
              if (_loadingPeers)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_peers.isEmpty)
                Text(
                  'No eligible same-role colleagues with a different shift on $dateText.',
                  style: AppTypography.bodySmall.copyWith(
                    color: AppColors.onSurfaceVariant,
                  ),
                )
              else
                DropdownButtonFormField<String>(
                  initialValue: _selectedPeerMemberId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Colleague (Same Role)',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final peer in _peers)
                      DropdownMenuItem(
                        value: peer.memberId,
                        child: Text(
                          '${peer.fullName} • ${peer.branchName} (${peer.shiftHours})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _submitting
                      ? null
                      : (value) =>
                            setState(() => _selectedPeerMemberId = value),
                ),
              const SizedBox(height: AppSpacing.md),
              AppTextField(
                controller: _reasonController,
                label: 'Reason',
                hintText: 'Why do you want to swap shifts?',
                maxLines: 3,
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  _error!,
                  style: AppTypography.bodySmall.copyWith(
                    color: AppColors.statusUrgent,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        Row(
          children: [
            Expanded(
              child: AppButton.outlined(
                text: 'Cancel',
                onPressed: _submitting
                    ? null
                    : () => Navigator.of(context).pop(false),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: AppButton.primary(
                text: _submitting ? 'Sending...' : 'Send',
                onPressed: _submitting || _loadingPeers || _peers.isEmpty
                    ? null
                    : _submit,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

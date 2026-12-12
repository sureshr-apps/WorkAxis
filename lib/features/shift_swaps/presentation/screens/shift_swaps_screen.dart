import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/core/responsive/responsive_sliver_page.dart';
import 'package:workaxis/core/time/clock.dart';
import 'package:workaxis/core/widgets/app_button.dart';
import 'package:workaxis/core/widgets/app_page_header.dart';
import 'package:workaxis/core/widgets/empty_state.dart';
import 'package:workaxis/core/widgets/error_state.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/access/presentation/controllers/access_controller.dart';
import 'package:workaxis/features/access/presentation/controllers/branch_context_controller.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/shift_swaps/domain/models/shift_swap_request.dart';
import 'package:workaxis/features/shift_swaps/presentation/controllers/shift_swap_controller.dart';
import 'package:workaxis/features/shift_swaps/presentation/widgets/shift_swap_request_card.dart';
import 'package:workaxis/features/shift_swaps/presentation/widgets/shift_swap_request_dialog.dart';

class ShiftSwapsScreen extends StatefulWidget {
  const ShiftSwapsScreen({super.key, this.now = systemNow});

  final Now now;

  @override
  State<ShiftSwapsScreen> createState() => _ShiftSwapsScreenState();
}

class _ShiftSwapsScreenState extends State<ShiftSwapsScreen> {
  late final BranchContextController _branchController;
  String? _observedBranchId;

  String? get _activeBranchId =>
      _branchController.activeBranch?.branchId ??
      context.read<AccessController>().accessContext?.activeBranch?.branchId;

  @override
  void initState() {
    super.initState();
    _branchController = context.read<BranchContextController>();
    _observedBranchId = _activeBranchId;
    _branchController.addListener(_onBranchChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  @override
  void dispose() {
    _branchController.removeListener(_onBranchChanged);
    super.dispose();
  }

  void _onBranchChanged() {
    final id = _activeBranchId;
    if (id == _observedBranchId) return;
    _observedBranchId = id;
    unawaited(_load());
  }

  Future<void> _load({bool force = false}) async {
    final accessController = context.read<AccessController>();
    await accessController.refreshAccess(force: force);
    if (!mounted) return;
    final access = accessController.accessContext;
    if (access == null) return;
    final swapController = context.read<ShiftSwapController>();
    await swapController.load(
      access: access,
      statusFilter: swapController.statusFilter,
    );
  }

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _create(UserAccessContext access) async {
    final controller = context.read<ShiftSwapController>();
    final saved = await showShiftSwapRequestDialog(
      context: context,
      initialDate: widget.now(),
      loadPeers: (workDate) =>
          controller.loadPeers(access: access, workDate: workDate),
      onSubmit: (workDate, peerMemberId, reason) => controller.create(
        access: access,
        workDate: workDate,
        peerMemberId: peerMemberId,
        reason: reason,
      ),
      failureMessage: () => controller.errorMessage,
    );
    if (saved) _notify('Shift swap request sent.');
  }

  Future<void> _respondByPeer(
    UserAccessContext access,
    ShiftSwapRequest request,
    bool accept,
  ) async {
    final controller = context.read<ShiftSwapController>();
    final updated = await controller.respondByPeer(
      access: access,
      requestId: request.id,
      accept: accept,
    );
    if (!mounted) return;
    if (updated != null) {
      _notify(
        accept
            ? (updated.status == ShiftSwapStatus.approved
                  ? 'Shift swap approved.'
                  : 'Shift swap accepted and sent for manager approval.')
            : 'Shift swap declined.',
      );
    } else if (controller.errorMessage != null) {
      _notify(controller.errorMessage!);
    }
  }

  Future<void> _reviewByManager(
    UserAccessContext access,
    ShiftSwapRequest request,
    bool approve,
  ) async {
    final controller = context.read<ShiftSwapController>();
    final updated = await controller.reviewByManager(
      access: access,
      requestId: request.id,
      approve: approve,
    );
    if (!mounted) return;
    if (updated != null) {
      _notify(approve ? 'Shift swap approved.' : 'Shift swap rejected.');
    } else if (controller.errorMessage != null) {
      _notify(controller.errorMessage!);
    }
  }

  Future<void> _cancel(
    UserAccessContext access,
    ShiftSwapRequest request,
  ) async {
    final updated = await context.read<ShiftSwapController>().cancel(
      access: access,
      requestId: request.id,
    );
    if (updated != null) {
      _notify('Shift swap request cancelled.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<ShiftSwapController>();
    final access = context.watch<AccessController>().accessContext;
    if (access == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final role = access.user.role;
    final canRequest =
        controller.allowShiftSwaps &&
        (role == UserRole.employee || role == UserRole.branchManager);
    final items = controller.requests;

    return Scaffold(
      floatingActionButton: canRequest
          ? FloatingActionButton(
              onPressed: () => unawaited(_create(access)),
              tooltip: 'Request shift swap',
              shape: const CircleBorder(),
              child: const Icon(Icons.add),
            )
          : null,
      body: SafeArea(
        child: ResponsiveSliverPage(
          onRefresh: () => _load(force: true),
          slivers: [
            SliverToBoxAdapter(
              child: AppPageHeader(
                eyebrow: role == UserRole.employee
                    ? 'Self Service'
                    : 'Operations',
                title: 'Shift Swaps',
                subtitle: role == UserRole.orgAdmin
                    ? 'Review shift exchanges between same-role colleagues across branches.'
                    : 'Exchange scheduled shifts with a colleague of the same role.',
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),
            SliverToBoxAdapter(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _FilterChip(
                      label: 'All',
                      selected: controller.statusFilter == null,
                      onSelected: () => unawaited(
                        controller.load(access: access, statusFilter: null),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    for (final status in const [
                      ShiftSwapStatus.pendingPeer,
                      ShiftSwapStatus.pendingManager,
                      ShiftSwapStatus.approved,
                    ]) ...[
                      _FilterChip(
                        label: status.label,
                        selected: controller.statusFilter == status,
                        onSelected: () => unawaited(
                          controller.load(access: access, statusFilter: status),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                    ],
                  ],
                ),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),
            if (controller.isLoading && items.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (controller.errorMessage != null && items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: ErrorState(
                  message: controller.errorMessage!,
                  onRetry: _load,
                ),
              )
            else if (items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.swap_horiz_outlined,
                  title: controller.allowShiftSwaps
                      ? 'No shift swap requests'
                      : 'Shift swaps are disabled',
                  message: controller.allowShiftSwaps
                      ? 'Shift exchange requests and approvals appear here.'
                      : 'An Organization Admin can enable shift swaps in Organization Settings.',
                ),
              )
            else ...[
              SliverList.separated(
                itemCount: items.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(height: AppSpacing.sm),
                itemBuilder: (context, index) {
                  final item = items[index];
                  return ShiftSwapRequestCard(
                    request: item,
                    currentUserId: access.user.id,
                    currentUserRole: role,
                    isBusy: controller.isSubmitting,
                    onPeerRespond: (accept) =>
                        unawaited(_respondByPeer(access, item, accept)),
                    onManagerReview: (approve) =>
                        unawaited(_reviewByManager(access, item, approve)),
                    onCancel: () => unawaited(_cancel(access, item)),
                  );
                },
              ),
              if (controller.hasMore)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.md),
                    child: Center(
                      child: AppButton.outlined(
                        text: controller.isLoadingMore
                            ? 'Loading...'
                            : 'Load more',
                        onPressed: controller.isLoadingMore
                            ? null
                            : () => unawaited(
                                controller.loadMore(access: access),
                              ),
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) => ChoiceChip(
    label: Text(label),
    selected: selected,
    onSelected: (_) => onSelected(),
  );
}

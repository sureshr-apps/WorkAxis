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
import 'package:workaxis/features/employees/domain/repositories/organization_members_repository.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request.dart';
import 'package:workaxis/features/overtime/domain/models/overtime_request_draft.dart';
import 'package:workaxis/features/overtime/domain/services/overtime_actions.dart';
import 'package:workaxis/features/overtime/presentation/controllers/overtime_controller.dart';
import 'package:workaxis/features/overtime/presentation/widgets/overtime_request_card.dart';
import 'package:workaxis/features/overtime/presentation/widgets/overtime_request_dialog.dart';
import 'package:workaxis/features/overtime/presentation/widgets/overtime_response_dialogs.dart';
import 'package:workaxis/features/overtime/presentation/widgets/overtime_status_filters.dart';

/// Overtime requests for every customer role: employees see their own and ask
/// for overtime; Branch Managers and Organization Admins see their scope,
/// request overtime for an employee and answer employees' requests.
class OvertimeScreen extends StatefulWidget {
  const OvertimeScreen({super.key, this.now = systemNow});

  final Now now;

  @override
  State<OvertimeScreen> createState() => _OvertimeScreenState();
}

class _OvertimeScreenState extends State<OvertimeScreen> {
  late final BranchContextController _branchController;
  String? _observedBranchId;

  String? get _activeBranchId =>
      _branchController.activeBranch?.branchId ??
      context.read<AccessController>().accessContext?.activeBranch?.branchId;

  /// Only a Branch Manager works within an active branch.
  String? _branchFor(UserAccessContext access) =>
      access.user.role == UserRole.branchManager ? _activeBranchId : null;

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
    await context.read<OvertimeController>().load(
      access: access,
      activeBranchId: _branchFor(access),
    );
  }

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _create(UserAccessContext access) async {
    final controller = context.read<OvertimeController>()..clearActionError();
    final saved = await showOvertimeRequestDialog(
      context: context,
      access: access,
      activeBranchId: _branchFor(access),
      membersRepository: context.read<OrganizationMembersRepository>(),
      now: widget.now,
      onSubmit: (OvertimeRequestDraft draft) => controller.createRequest(
        access: access,
        activeBranchId: _branchFor(access),
        draft: draft,
      ),
      failureMessage: () => controller.actionErrorMessage,
    );
    if (saved != true) return;
    _notify(
      access.user.role == UserRole.employee
          ? 'Overtime request sent to your managers.'
          : 'Overtime request sent to the employee.',
    );
  }

  Future<void> _respond(
    UserAccessContext access,
    OvertimeRequest request,
    OvertimeResponse response,
  ) async {
    final controller = context.read<OvertimeController>();
    final done = await confirmOvertimeResponse(
      context,
      request: request,
      response: response,
      onConfirm: (note) {
        controller.clearActionError();
        return controller.respond(
          access: access,
          activeBranchId: _branchFor(access),
          request: request,
          response: response,
          note: note,
        );
      },
      failureMessage: () => controller.actionErrorMessage,
    );
    if (!done) return;
    _notify(
      response == OvertimeResponse.accept
          ? 'Overtime accepted.'
          : 'Overtime declined.',
    );
  }

  Future<void> _cancel(
    UserAccessContext access,
    OvertimeRequest request,
  ) async {
    final controller = context.read<OvertimeController>();
    final done = await confirmOvertimeCancel(
      context,
      request: request,
      onConfirm: () {
        controller.clearActionError();
        return controller.cancel(
          access: access,
          activeBranchId: _branchFor(access),
          request: request,
        );
      },
      failureMessage: () => controller.actionErrorMessage,
    );
    if (done) _notify('Overtime request cancelled.');
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<OvertimeController>();
    final access = context.watch<AccessController>().accessContext;
    if (access == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final role = access.user.role;
    final isEmployee = role == UserRole.employee;
    final items = controller.items;
    final now = widget.now();
    final branchName = role == UserRole.branchManager
        ? _branchController.activeBranch?.branchName
        : null;

    return Scaffold(
      body: SafeArea(
        child: ResponsiveSliverPage(
          onRefresh: () => _load(force: true),
          slivers: [
            SliverToBoxAdapter(
              child: AppPageHeader(
                eyebrow: isEmployee ? 'Self Service' : 'Branch Operations',
                title: isEmployee ? 'My Overtime' : 'Overtime',
                subtitle: isEmployee
                    ? 'Answer overtime requests from your manager, or ask '
                          'for overtime yourself.'
                    : role == UserRole.branchManager
                    ? 'Request overtime and answer employees'
                          '${branchName == null ? '' : ' at $branchName'}.'
                    : 'Request overtime and answer employees across your '
                          'organization.',
                action: AppButton.responsive(
                  text: isEmployee ? 'Ask for overtime' : 'Request overtime',
                  iconData: Icons.add,
                  // Not awaited: the dialog shows the request's progress, so the
                  // button must not spin behind it.
                  onPressed: () => unawaited(_create(access)),
                ),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),
            SliverToBoxAdapter(
              child: OvertimeStatusFilters(
                selected: controller.statusFilter,
                onSelected: (status) => unawaited(
                  controller.setStatusFilter(
                    access: access,
                    activeBranchId: _branchFor(access),
                    status: status,
                  ),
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
                  icon: Icons.more_time_outlined,
                  title: 'No overtime requests',
                  message: isEmployee
                      ? 'Requests from your manager, and the ones you send, '
                            'appear here.'
                      : 'Request overtime for an employee, or wait for an '
                            'employee to ask.',
                ),
              )
            else
              SliverLayoutBuilder(
                builder: (context, constraints) {
                  final columns = constraints.crossAxisExtent < 700 ? 1 : 2;
                  return SliverList.separated(
                    itemCount: (items.length / columns).ceil(),
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: AppSpacing.md),
                    itemBuilder: (context, row) => IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var column = 0; column < columns; column++) ...[
                            if (column > 0)
                              const SizedBox(width: AppSpacing.md),
                            Expanded(
                              child: row * columns + column < items.length
                                  ? _card(
                                      access,
                                      items[row * columns + column],
                                      now,
                                      busy: controller.isSaving,
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            if (controller.errorMessage != null && items.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.md),
                  child: ErrorState(message: controller.errorMessage!),
                ),
              ),
            if (controller.hasMore)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.lg),
                  child: Center(
                    child: AppButton.outlined(
                      text: 'Load more',
                      isLoading: controller.isLoadingMore,
                      isFullWidth: false,
                      onPressed: () => controller.loadMore(
                        access: access,
                        activeBranchId: _branchFor(access),
                      ),
                    ),
                  ),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xxl)),
          ],
        ),
      ),
    );
  }

  Widget _card(
    UserAccessContext access,
    OvertimeRequest request,
    DateTime now, {
    required bool busy,
  }) {
    final role = access.user.role;
    final uid = access.user.id;
    final canRespond = OvertimeActions.canRespond(
      request: request,
      role: role,
      uid: uid,
      now: now,
    );
    final canCancel = OvertimeActions.canCancel(
      request: request,
      role: role,
      uid: uid,
      now: now,
    );
    return OvertimeRequestCard(
      key: ValueKey(request.id),
      request: request,
      showEmployee: role != UserRole.employee,
      waitingLabel: OvertimeActions.waitingOn(
        request: request,
        role: role,
        uid: uid,
        now: now,
      ),
      // Not awaited: the dialog shows the request's progress.
      onAccept: canRespond && !busy
          ? () => unawaited(_respond(access, request, OvertimeResponse.accept))
          : null,
      onDecline: canRespond && !busy
          ? () => unawaited(_respond(access, request, OvertimeResponse.decline))
          : null,
      // A request waiting for this person is declined, not cancelled.
      onCancel: canCancel && !canRespond && !busy
          ? () => unawaited(_cancel(access, request))
          : null,
    );
  }
}

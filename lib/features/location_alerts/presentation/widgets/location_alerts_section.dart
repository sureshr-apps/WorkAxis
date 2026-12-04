import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/app/theme/app_spacing.dart';
import 'package:workaxis/app/theme/app_typography.dart';
import 'package:workaxis/core/constants/app_breakpoints.dart';
import 'package:workaxis/core/time/clock.dart';
import 'package:workaxis/core/widgets/error_state.dart';
import 'package:workaxis/features/access/domain/models/user_access_context.dart';
import 'package:workaxis/features/location_alerts/domain/models/location_alert.dart';
import 'package:workaxis/features/location_alerts/domain/repositories/location_alerts_repository.dart';
import 'package:workaxis/features/location_alerts/presentation/controllers/location_alerts_controller.dart';
import 'package:workaxis/features/location_alerts/presentation/widgets/location_alert_dialogs.dart';
import 'package:workaxis/features/location_alerts/presentation/widgets/location_alert_tile.dart';
import 'package:workaxis/shared/widgets/dashboard_surface_card.dart';

/// Outside-the-branch alerts for Org Admins (organization) and Branch Managers
/// ([activeBranchId]). Owns its controller; a change of branch clears the list
/// and reloads it for the new branch. Renders nothing when no
/// [LocationAlertsRepository] is provided.
class LocationAlertsSection extends StatefulWidget {
  const LocationAlertsSection({
    super.key,
    required this.access,
    this.activeBranchId,
    this.onDecided,
    this.now = systemNow,
    this.refreshInterval = const Duration(seconds: 30),
  });

  final UserAccessContext access;

  /// The Branch Manager's active branch; null for Org Admins.
  final String? activeBranchId;

  /// Called after a decision succeeds (e.g. to reload attendance records).
  final VoidCallback? onDecided;

  /// The clock a still-open period's length is measured against.
  final Now now;

  /// How often open periods' lengths are refreshed on screen.
  final Duration refreshInterval;

  @override
  State<LocationAlertsSection> createState() => _LocationAlertsSectionState();
}

class _LocationAlertsSectionState extends State<LocationAlertsSection> {
  LocationAlertsController? _controller;
  Timer? _ticker;
  late DateTime _now = widget.now();

  @override
  void initState() {
    super.initState();
    final repository = context.read<LocationAlertsRepository?>();
    if (repository == null) return;
    _controller = LocationAlertsController(repository: repository);
    _ticker = Timer.periodic(widget.refreshInterval, (_) {
      if (mounted) setState(() => _now = widget.now());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void didUpdateWidget(covariant LocationAlertsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeBranchId != widget.activeBranchId ||
        oldWidget.access.user.id != widget.access.user.id) {
      _controller?.reset();
      _load();
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _now = widget.now();
    await _controller?.load(
      access: widget.access,
      activeBranchId: widget.activeBranchId,
    );
  }

  Future<void> _authorize(LocationAlert alert) async {
    final controller = _controller;
    if (controller == null) return;
    final confirmed = await confirmAuthorizeLocationAlert(
      context,
      alert: alert,
      onConfirm: (note) {
        controller.clearActionError();
        return controller.authorize(
          access: widget.access,
          alertId: alert.id,
          note: note,
          activeBranchId: widget.activeBranchId,
        );
      },
      failureMessage: () => controller.actionErrorMessage,
    );
    if (confirmed) _afterDecision('Period authorized.');
  }

  Future<void> _confirmUnauthorized(LocationAlert alert) async {
    final controller = _controller;
    if (controller == null) return;
    final confirmed = await confirmUnauthorizeLocationAlert(
      context,
      alert: alert,
      onConfirm: () {
        controller.clearActionError();
        return controller.confirmUnauthorized(
          access: widget.access,
          alertId: alert.id,
          activeBranchId: widget.activeBranchId,
        );
      },
      failureMessage: () => controller.actionErrorMessage,
    );
    if (confirmed) _afterDecision('Period confirmed as unauthorized.');
  }

  void _afterDecision(String message) {
    if (!mounted) return;
    widget.onDecided?.call();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => DashboardSurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(controller),
            if (controller.isLoading && controller.hasLoaded)
              const Padding(
                padding: EdgeInsets.only(top: AppSpacing.sm),
                child: LinearProgressIndicator(),
              ),
            const SizedBox(height: AppSpacing.sm),
            _body(controller),
          ],
        ),
      ),
    );
  }

  Widget _header(LocationAlertsController controller) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Location alerts',
              style: AppTypography.titleLarge.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              controller.hasLoaded
                  ? '${controller.pendingCount} to review · time outside the '
                        'branch or with tracking interrupted'
                  : 'Time outside the branch or with tracking interrupted',
              style: AppTypography.bodySmall,
            ),
          ],
        ),
      ),
      IconButton(
        tooltip: 'Refresh location alerts',
        onPressed: controller.isLoading ? null : _load,
        icon: const Icon(Icons.refresh),
      ),
    ],
  );

  Widget _body(LocationAlertsController controller) {
    if (!controller.hasLoaded) {
      final error = controller.errorMessage;
      if (error != null) return ErrorState(message: error, onRetry: _load);
      return const Padding(
        padding: EdgeInsets.all(AppSpacing.lg),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final busy = controller.isSaving || controller.isLoading;
    final attention = controller.needingAttention;
    final reviewed = controller.reviewed;
    // Not awaited: the dialog shows the request's progress, so the tile
    // button must not spin behind it.
    Widget tile(LocationAlert alert) => LocationAlertTile(
      key: ValueKey('location-alert-${alert.id}'),
      alert: alert,
      now: _now,
      onAuthorize: busy ? null : () => unawaited(_authorize(alert)),
      onConfirmUnauthorized: busy
          ? null
          : () => unawaited(_confirmUnauthorized(alert)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (attention.isEmpty)
          const _EmptyLine('No alerts waiting for review.')
        else
          _TileGrid(children: [for (final a in attention) tile(a)]),
        const SizedBox(height: AppSpacing.sm),
        // ListTile paints on the nearest Material; the card's decorated
        // container would otherwise hide its ink.
        Material(
          type: MaterialType.transparency,
          child: SwitchListTile(
            key: const ValueKey('location-alerts-show-reviewed'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: controller.showReviewed,
            onChanged: controller.setShowReviewed,
            title: Text(
              'Show reviewed (${reviewed.length})',
              style: AppTypography.labelLarge,
            ),
          ),
        ),
        if (controller.showReviewed) ...[
          const SizedBox(height: AppSpacing.xs),
          if (reviewed.isEmpty)
            const _EmptyLine('Nothing has been reviewed yet.')
          else
            _TileGrid(children: [for (final a in reviewed) tile(a)]),
        ],
      ],
    );
  }
}

/// One column on narrow cards, two when the card is wide.
class _TileGrid extends StatelessWidget {
  const _TileGrid({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= AppBreakpoints.wideContent;
      if (!wide) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(height: AppSpacing.sm),
              children[i],
            ],
          ],
        );
      }
      final width = (constraints.maxWidth - AppSpacing.md) / 2;
      return Wrap(
        spacing: AppSpacing.md,
        runSpacing: AppSpacing.md,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class _EmptyLine extends StatelessWidget {
  const _EmptyLine(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Icon(Icons.check_circle_outline, size: 18),
      const SizedBox(width: AppSpacing.xs),
      Expanded(child: Text(message, style: AppTypography.bodySmall)),
    ],
  );
}

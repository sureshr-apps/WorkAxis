import 'package:workaxis/features/location_tracking/presentation/controllers/location_tracking_controller.dart';
import 'package:workaxis/features/off_site_work/domain/models/off_site_work_assignment.dart';
import 'package:workaxis/features/off_site_work/domain/services/off_site_progress_listener.dart';

/// Pauses shift location tracking while an off-site assignment is in progress
/// and resumes it when the assignment finishes. No server call is involved.
class LocationTrackingOffSiteListener implements OffSiteProgressListener {
  const LocationTrackingOffSiteListener(this._controller);

  final LocationTrackingController _controller;

  @override
  void onAssignmentChanged(OffSiteWorkAssignment assignment) {
    final inProgress = switch (assignment.status) {
      OffSiteWorkStatus.inProgress || OffSiteWorkStatus.arrived => true,
      OffSiteWorkStatus.completed ||
      OffSiteWorkStatus.unableToComplete ||
      OffSiteWorkStatus.returned => false,
      OffSiteWorkStatus.assigned => null,
    };
    if (inProgress == null) return;
    _controller.setOffSiteInProgress(
      employeeId: assignment.employeeUid,
      inProgress: inProgress,
    );
  }
}

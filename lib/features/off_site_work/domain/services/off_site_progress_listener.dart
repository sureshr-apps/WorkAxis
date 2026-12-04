import 'package:workaxis/features/off_site_work/domain/models/off_site_work_assignment.dart';

/// Told when a milestone was recorded for an off-site assignment, so side
/// features (shift location tracking pauses while the employee is away on
/// assignment) can follow it without the controller knowing them.
abstract interface class OffSiteProgressListener {
  /// [assignment] is the assignment as updated by the recorded milestone.
  void onAssignmentChanged(OffSiteWorkAssignment assignment);
}

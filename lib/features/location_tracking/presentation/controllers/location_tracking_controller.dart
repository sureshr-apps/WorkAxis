import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:workaxis/core/time/clock.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_attendance_state.dart';
import 'package:workaxis/features/employee_home/domain/models/employee_home_summary.dart';
import 'package:workaxis/features/employee_home/domain/services/attendance_session_observer.dart';
import 'package:workaxis/features/location_tracking/domain/models/consent_request.dart';
import 'package:workaxis/features/location_tracking/domain/models/geofence.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_request.dart';
import 'package:workaxis/features/location_tracking/domain/models/tracking_state.dart';
import 'package:workaxis/features/location_tracking/domain/ports/shift_notifier.dart';
import 'package:workaxis/features/location_tracking/domain/ports/tracking_storage.dart';
import 'package:workaxis/features/location_tracking/domain/services/shift_location_tracker.dart';

/// What the "location tracking" indicator shows.
enum LocationTrackingStatus { off, active, paused }

/// Decides when shift location tracking runs, from the employee's attendance
/// summary: it starts for an open session when the organization turned it on
/// and the employee agreed, pauses on a break and stops when the session ends.
/// Does nothing on platforms that do not support it.
class LocationTrackingController extends ChangeNotifier
    implements AttendanceSessionObserver {
  LocationTrackingController({
    required this._tracker,
    required this._storage,
    required this._notifier,
    required this._now,
    required this._isSupported,
  }) {
    _tracker.addListener(notifyListeners);
  }

  final ShiftLocationTracker _tracker;
  final TrackingStorage _storage;
  final ShiftNotifier _notifier;
  final Now _now;
  final bool _isSupported;

  Future<void> _work = Future.value();
  ConsentRequest? _consentRequest;
  String? _declinedNotice;
  String? _userId;

  /// The tracker, for the off-site pause hook.
  ShiftLocationTracker get tracker => _tracker;

  /// Set while the consent prompt must be shown.
  ConsentRequest? get consentRequest => _consentRequest;

  /// Message to show once after the employee declined consent.
  String? get declinedNotice => _declinedNotice;

  /// Message to show once after tracking resumed from a long interruption.
  String? get interruptionNotice => _tracker.interruptionNotice;

  /// Marks the interruption notice as shown.
  void clearInterruptionNotice() => _tracker.clearInterruptionNotice();

  /// The latest position check came from a mock-location app.
  bool get isFakeLocationDetected => _tracker.isFakeLocationDetected;

  LocationTrackingStatus get status => !_tracker.isTracking
      ? LocationTrackingStatus.off
      : _tracker.isPaused
      ? LocationTrackingStatus.paused
      : LocationTrackingStatus.active;

  /// Completes when everything requested so far is done. For tests.
  Future<void> get idle async {
    await _work;
    await _tracker.idle;
  }

  @override
  void onSummaryChanged(EmployeeHomeSummary? summary) {
    if (!_isSupported) return;
    _chain(() => _sync(summary));
  }

  /// Runs [job] after the earlier ones, logging (never throwing) failures.
  void _chain(Future<void> Function() job) {
    _work = _work.then((_) => job()).catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      developer.log(
        'Could not update location tracking.',
        name: 'workaxis.location_tracking',
        error: error,
        stackTrace: stackTrace,
      );
    });
  }

  Future<void> _sync(EmployeeHomeSummary? summary) async {
    final request = summary == null ? null : _requestFor(summary);
    if (summary == null || request == null) {
      _clearConsentRequest();
      await _tracker.stop();
      return;
    }
    _userId = request.userId;
    final onBreak = summary.currentStatus == AttendanceStatus.onBreak;
    if (!_tracker.isTracking || _tracker.trackedEntryId != request.entryId) {
      if (!await _hasConsent(request.userId)) {
        await _askConsent(request, onBreak);
        return;
      }
    }
    _clearConsentRequest();
    await _startAndSyncBreak(request, onBreak);
  }

  /// The session to follow, or null when tracking must not run: no open
  /// session, not enabled by the organization, or no branch position.
  TrackingRequest? _requestFor(EmployeeHomeSummary summary) {
    final entry = summary.attendanceEntry;
    final status = summary.currentStatus;
    final isOpen =
        entry != null &&
        entry.isOpen &&
        (status == AttendanceStatus.checkedIn ||
            status == AttendanceStatus.onBreak);
    final latitude = summary.latitude;
    final longitude = summary.longitude;
    final radius = summary.geofenceRadiusMeters;
    if (!isOpen ||
        !summary.trackLocationDuringShift ||
        latitude == null ||
        longitude == null ||
        radius == null ||
        radius <= 0) {
      return null;
    }
    return TrackingRequest(
      userId: summary.employeeId,
      entryId: entry.id,
      geofence: Geofence(
        latitude: latitude,
        longitude: longitude,
        radiusMeters: radius.toDouble(),
      ),
      warningMinutes: summary.locationWarningMinutes,
      alertMinutes: summary.locationAlertMinutes,
      heartbeatMinutes: summary.trackingHeartbeatMinutes,
    );
  }

  Future<void> _startAndSyncBreak(TrackingRequest request, bool onBreak) async {
    await _tracker.start(
      request,
      pausedFor: onBreak ? PauseReason.breakTime : null,
    );
    if (onBreak) {
      await _tracker.pause(PauseReason.breakTime);
    } else {
      await _tracker.resume(PauseReason.breakTime);
    }
  }

  Future<bool> _hasConsent(String userId) async =>
      await _storage.read(TrackingStorageKeys.consent(userId)) != null;

  Future<void> _askConsent(TrackingRequest request, bool onBreak) async {
    final declined = await _storage.read(
      TrackingStorageKeys.declined(request.userId),
    );
    if (declined == request.entryId) return;
    _consentRequest = ConsentRequest(tracking: request, onBreak: onBreak);
    notifyListeners();
  }

  /// The employee answered the consent prompt.
  Future<void> answerConsent({required bool accepted}) async {
    final request = _consentRequest;
    if (request == null) return;
    _consentRequest = null;
    final userId = request.tracking.userId;
    if (accepted) {
      await _storage.write(
        TrackingStorageKeys.consent(userId),
        _now().toUtc().toIso8601String(),
      );
      await _requestNotificationPermission();
      _chain(() => _startAndSyncBreak(request.tracking, request.onBreak));
    } else {
      await _storage.write(
        TrackingStorageKeys.declined(userId),
        request.tracking.entryId,
      );
      _declinedNotice =
          'Your organization requires location checks during your shift, so '
          'they will not run while you decline. Your attendance is not '
          'affected.';
    }
    notifyListeners();
  }

  Future<void> _requestNotificationPermission() async {
    try {
      await _notifier.requestPermission();
    } catch (error, stackTrace) {
      developer.log(
        'Notification permission request failed.',
        name: 'workaxis.location_tracking',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Marks the declined notice as shown.
  void clearDeclinedNotice() {
    if (_declinedNotice == null) return;
    _declinedNotice = null;
    notifyListeners();
  }

  /// The employee started or finished an off-site assignment: counting stops
  /// during it and resumes after.
  void setOffSiteInProgress({
    required String employeeId,
    required bool inProgress,
  }) {
    if (!_isSupported || employeeId != _userId) return;
    _chain(
      () => inProgress
          ? _tracker.pause(PauseReason.offSite)
          : _tracker.resume(PauseReason.offSite),
    );
  }

  /// The app returned to the foreground: retry waiting reports.
  void onAppResumed() {
    if (_isSupported) unawaited(_tracker.onAppResumed());
  }

  void _clearConsentRequest() {
    if (_consentRequest == null) return;
    _consentRequest = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _tracker.removeListener(notifyListeners);
    _tracker.dispose();
    super.dispose();
  }
}

import 'package:workaxis/features/location_tracking/domain/models/outside_reason.dart';

/// What one position check says about the employee.
enum ObservationKind {
  /// A reliable fix inside the geofence.
  inside,

  /// A reliable fix outside the geofence.
  outside,

  /// No position: location services or permission are off. Counts as outside.
  unavailable,

  /// A fix too inaccurate to tell. Neither inside nor outside; ignored.
  unreliable,

  /// The fix came from a mock-location app. Never inside, whatever it says.
  mocked,
}

/// A reliable position kept as the "last known" one for an alert.
class KnownFix {
  const KnownFix({
    required this.latitude,
    required this.longitude,
    this.accuracyMeters,
  });

  factory KnownFix.fromJson(Map<String, dynamic> json) => KnownFix(
    latitude: (json['latitude'] as num).toDouble(),
    longitude: (json['longitude'] as num).toDouble(),
    accuracyMeters: (json['accuracyMeters'] as num?)?.toDouble(),
  );

  final double latitude;
  final double longitude;
  final double? accuracyMeters;

  Map<String, dynamic> toJson() => {
    'latitude': latitude,
    'longitude': longitude,
    if (accuracyMeters != null) 'accuracyMeters': accuracyMeters,
  };
}

/// One timestamped position check, already judged against the geofence.
class LocationObservation {
  const LocationObservation({required this.at, required this.kind, this.fix});

  final DateTime at;
  final ObservationKind kind;

  /// The position, when there was a reliable one.
  final KnownFix? fix;

  bool get isOutside =>
      kind == ObservationKind.outside ||
      kind == ObservationKind.unavailable ||
      kind == ObservationKind.mocked;

  OutsideReason get reason => switch (kind) {
    ObservationKind.unavailable => OutsideReason.locationOff,
    ObservationKind.mocked => OutsideReason.mockedLocation,
    _ => OutsideReason.outside,
  };
}

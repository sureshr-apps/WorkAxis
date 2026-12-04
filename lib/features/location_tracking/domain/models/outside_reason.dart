/// Why a period outside the branch was reported.
enum OutsideReason {
  /// A reliable position fix was outside the geofence.
  outside('outside'),

  /// Location services or permission were switched off.
  locationOff('locationOff'),

  /// A mock-location app is feeding the phone a fake position.
  mockedLocation('mockedLocation');

  const OutsideReason(this.wireValue);

  /// The value the server's `ReportLocationAlert` expects.
  final String wireValue;

  static OutsideReason fromWire(String? value) => values.firstWhere(
    (reason) => reason.wireValue == value,
    orElse: () => OutsideReason.outside,
  );
}

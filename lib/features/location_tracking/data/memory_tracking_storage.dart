import 'package:workaxis/features/location_tracking/domain/ports/tracking_storage.dart';

/// [TrackingStorage] kept in memory: demo mode and tests.
class MemoryTrackingStorage implements TrackingStorage {
  MemoryTrackingStorage([Map<String, String>? initial])
    : values = {...?initial};

  /// The stored values, readable by tests.
  final Map<String, String> values;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> remove(String key) async => values.remove(key);
}

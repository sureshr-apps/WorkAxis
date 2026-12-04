import 'package:shared_preferences/shared_preferences.dart';
import 'package:workaxis/features/location_tracking/domain/ports/tracking_storage.dart';

/// [TrackingStorage] backed by `shared_preferences`. Holds no secrets: only
/// the tracking state, the report queue and the consent record.
class SharedPreferencesTrackingStorage implements TrackingStorage {
  const SharedPreferencesTrackingStorage();

  @override
  Future<String?> read(String key) async =>
      (await SharedPreferences.getInstance()).getString(key);

  @override
  Future<void> write(String key, String value) async {
    await (await SharedPreferences.getInstance()).setString(key, value);
  }

  @override
  Future<void> remove(String key) async {
    await (await SharedPreferences.getInstance()).remove(key);
  }
}

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

/// Checks whether background ("Allow all the time") location permission is
/// granted and opens the app's system settings page when needed.
abstract interface class BackgroundLocationSettings {
  Future<bool> isAlwaysGranted();

  Future<void> openAppSettings();
}

class GeolocatorBackgroundLocationSettings
    implements BackgroundLocationSettings {
  const GeolocatorBackgroundLocationSettings();

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<bool> isAlwaysGranted() async {
    if (!_isAndroid) return true;
    try {
      final permission = await Geolocator.checkPermission();
      return permission == LocationPermission.always;
    } on MissingPluginException {
      return true;
    } on UnimplementedError {
      return true;
    } on PlatformException {
      return true;
    }
  }

  @override
  Future<void> openAppSettings() async {
    if (!_isAndroid) return;
    try {
      await Geolocator.openAppSettings();
    } on MissingPluginException {
      // No-op in tests or environments without the platform plugin.
    } on PlatformException {
      // No-op if settings cannot be opened.
    }
  }
}

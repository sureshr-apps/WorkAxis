import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Checks and opens Android battery optimization settings so background shift
/// location checks are not paused by device power savers.
abstract interface class BatteryOptimizationService {
  Future<bool> isIgnoringBatteryOptimizations();

  Future<void> openSettings();
}

class AndroidBatteryOptimizationService implements BatteryOptimizationService {
  const AndroidBatteryOptimizationService();

  static const MethodChannel _channel = MethodChannel(
    'com.sureshrapps.workaxis/device_settings',
  );

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<bool> isIgnoringBatteryOptimizations() async {
    if (!_isAndroid) return true;
    try {
      final result = await _channel.invokeMethod<bool>(
        'isIgnoringBatteryOptimizations',
      );
      return result ?? true;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return true;
    }
  }

  @override
  Future<void> openSettings() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('openBatteryOptimizationSettings');
    } on MissingPluginException {
      // No-op in tests or environments without the Android host channel.
    } on PlatformException {
      // No-op if the device settings activity cannot be launched.
    }
  }
}

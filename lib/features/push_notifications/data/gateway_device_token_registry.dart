import 'package:workaxis/core/backend/data_gateway.dart';
import 'package:workaxis/features/push_notifications/domain/ports/device_token_registry.dart';

/// [DeviceTokenRegistry] calling the `RegisterDeviceToken` and
/// `UnregisterDeviceToken` data operations.
class GatewayDeviceTokenRegistry implements DeviceTokenRegistry {
  const GatewayDeviceTokenRegistry(this._gateway);

  final DataGateway _gateway;

  @override
  Future<void> register(String token) async {
    await _gateway.call('RegisterDeviceToken', {
      'token': token,
      'platform': 'android',
    });
  }

  @override
  Future<void> unregister(String token) async {
    await _gateway.call('UnregisterDeviceToken', {'token': token});
  }
}

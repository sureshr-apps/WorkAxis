/// Tells the server which push token belongs to the signed-in user.
abstract interface class DeviceTokenRegistry {
  Future<void> register(String token);

  Future<void> unregister(String token);
}

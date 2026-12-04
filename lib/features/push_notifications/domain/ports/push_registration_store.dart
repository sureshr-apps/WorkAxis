import 'package:workaxis/features/push_notifications/domain/models/push_registration.dart';

/// Remembers the last registration so unchanged state is not re-sent.
abstract interface class PushRegistrationStore {
  Future<PushRegistration?> read();

  Future<void> write(PushRegistration registration);

  Future<void> clear();
}

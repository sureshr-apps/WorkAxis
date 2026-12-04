/// What this phone last told the server: which token, for which user, when.
class PushRegistration {
  const PushRegistration({
    required this.token,
    required this.userId,
    required this.registeredAt,
  });

  final String token;
  final String userId;
  final DateTime registeredAt;
}

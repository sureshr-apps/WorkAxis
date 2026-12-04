/// A push notification as the app sees it, independent of Firebase.
class PushMessage {
  const PushMessage({
    required this.title,
    required this.body,
    this.type,
    this.route,
  });

  final String title;
  final String body;

  /// Server-side event kind (informational only).
  final String? type;

  /// App route the notification points at. Untrusted: validate with
  /// [PushRouteValidator] before navigating.
  final String? route;
}

/// Local (on-device) notifications to the employee.
abstract interface class ShiftNotifier {
  /// Asks for the notification permission where the OS requires it
  /// (Android 13+). Returns whether notifications may be shown.
  Future<bool> requestPermission();

  /// Shows the "you are outside the branch" warning.
  Future<void> showWarning({required String title, required String body});

  /// Tells the employee tracking was interrupted and their manager can see it.
  Future<void> showInterruption({required String title, required String body});
}

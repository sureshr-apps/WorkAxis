import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/features/location_tracking/data/location_connection_policy.dart';

ConnectionAction decide({
  bool subscribed = true,
  bool errored = false,
  bool permissionGranted = true,
  bool servicesEnabled = true,
  bool foreground = true,
}) => LocationConnectionPolicy.decide(
  subscribed: subscribed,
  errored: errored,
  permissionGranted: permissionGranted,
  servicesEnabled: servicesEnabled,
  foreground: foreground,
);

void main() {
  group('LocationConnectionPolicy', () {
    test('leaves a healthy stream alone, on screen or not', () {
      expect(decide(), ConnectionAction.keep);
      expect(decide(foreground: false), ConnectionAction.keep);
    });

    test('opens the stream only while the app is on screen', () {
      expect(decide(subscribed: false), ConnectionAction.subscribe);
      expect(
        decide(subscribed: false, foreground: false),
        ConnectionAction.keep,
      );
    });

    test('never cancels a stream that reported an error in the background', () {
      // Cancelling would stop the foreground service, which cannot be started
      // again from the background.
      expect(decide(errored: true, foreground: false), ConnectionAction.keep);
      expect(decide(errored: true), ConnectionAction.resubscribe);
    });

    test('reports unavailable without touching the stream', () {
      expect(
        decide(permissionGranted: false),
        ConnectionAction.reportUnavailable,
      );
      expect(
        decide(servicesEnabled: false, foreground: false),
        ConnectionAction.reportUnavailable,
      );
      expect(
        decide(subscribed: false, servicesEnabled: false),
        ConnectionAction.reportUnavailable,
      );
    });
  });
}

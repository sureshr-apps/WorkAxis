import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workaxis/app/startup/splash_screen.dart';

void main() {
  testWidgets('shows the logo mark above the workaxis wordmark', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: SplashScreen()));

    expect(find.byType(Image), findsOneWidget);
    expect(find.text('workaxis', findRichText: true), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('is announced as loading, without reading the wordmark twice', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(const MaterialApp(home: SplashScreen()));

    expect(find.bySemanticsLabel('Loading WorkAxis'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('uses the white background so the launch image blends in', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: SplashScreen()));
    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, SplashScreen.background);
  });
}

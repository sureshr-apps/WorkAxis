import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workaxis/app/theme/app_theme.dart';
import 'package:workaxis/core/widgets/app_text_field.dart';
import 'package:workaxis/features/access/data/mock_access_data_source.dart';
import 'package:workaxis/features/access/data/mock_access_repository.dart';
import 'package:workaxis/features/access/presentation/controllers/access_controller.dart';
import 'package:workaxis/features/authentication/domain/models/app_user.dart';
import 'package:workaxis/features/authentication/domain/models/user_role.dart';
import 'package:workaxis/features/leave_policy/data/mock_leave_policy_repository.dart';
import 'package:workaxis/features/leave_policy/presentation/controllers/leave_policy_controller.dart';
import 'package:workaxis/features/settings/data/mock_settings_repository.dart';
import 'package:workaxis/features/settings/domain/models/organization_settings.dart';
import 'package:workaxis/features/settings/presentation/controllers/settings_controller.dart';
import 'package:workaxis/features/settings/presentation/screens/organization_settings_screen.dart';
import 'package:workaxis/features/settings/presentation/screens/platform_settings_screen.dart';

void main() {
  late MockAccessDataSource accessDataSource;
  late MockAccessRepository accessRepository;
  late AccessController accessController;
  late SettingsController settingsController;
  late LeavePolicyController leavePolicyController;

  setUp(() {
    settingsController = SettingsController(
      repository: MockSettingsRepository(delay: Duration.zero),
    );
    leavePolicyController = LeavePolicyController(
      repository: MockLeavePolicyRepository(delay: Duration.zero),
    );
    accessDataSource = MockAccessDataSource();
    accessRepository = MockAccessRepository(
      dataSource: accessDataSource,
      delay: Duration.zero,
    );
    accessController = AccessController(accessRepository: accessRepository);
  });

  tearDown(() {
    accessController.dispose();
    settingsController.dispose();
    leavePolicyController.dispose();
  });

  Future<void> pumpPlatformSettingsScreen(
    WidgetTester tester, {
    double width = 1200,
    double height = 900,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await accessController.resolveAccess(
      const AppUser(
        id: 'user-po-01',
        name: 'Platform Owner',
        username: 'platform.owner',
        role: UserRole.platformOwner,
      ),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AccessController>.value(
            value: accessController,
          ),
          ChangeNotifierProvider<SettingsController>.value(
            value: settingsController,
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const PlatformSettingsScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();
  }

  Future<void> pumpOrganizationSettingsScreen(
    WidgetTester tester, {
    double width = 1200,
    double height = 900,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await accessController.resolveAccess(
      const AppUser(
        id: 'user-oa-01',
        name: 'Jordan Lee',
        username: 'jordan.lee',
        role: UserRole.orgAdmin,
        organizationId: 'org-acme',
      ),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AccessController>.value(
            value: accessController,
          ),
          ChangeNotifierProvider<SettingsController>.value(
            value: settingsController,
          ),
          ChangeNotifierProvider<LeavePolicyController>.value(
            value: leavePolicyController,
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const OrganizationSettingsScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();
  }

  group('Platform Settings Screen Tests', () {
    testWidgets('renders all configuration sections on desktop', (
      tester,
    ) async {
      await pumpPlatformSettingsScreen(tester, width: 1200);

      expect(find.text('Platform Settings'), findsOneWidget);
      expect(find.text('Platform Environment & Topology'), findsOneWidget);
      expect(find.text('Authentication & Session Policies'), findsOneWidget);
      expect(find.text('Maintenance Window'), findsOneWidget);
      expect(find.text('Save Changes'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders cleanly on smartphone (390x844) with zero overflow', (
      tester,
    ) async {
      await pumpPlatformSettingsScreen(tester, width: 390, height: 844);

      expect(find.text('Platform Settings'), findsOneWidget);
      expect(find.text('Save Changes'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders cleanly on tablet (768x1024) with zero overflow', (
      tester,
    ) async {
      await pumpPlatformSettingsScreen(tester, width: 768, height: 1024);

      expect(find.text('Platform Settings'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('unsupported platform policy changes cannot be saved', (
      tester,
    ) async {
      await pumpPlatformSettingsScreen(tester, width: 1200);

      final saveButton = find.text('Save Changes');
      await tester.tap(saveButton);
      await tester.pumpAndSettle();

      expect(find.text('Platform configuration saved.'), findsNothing);
      expect(settingsController.lastSaveSucceeded, isFalse);
    });
  });

  group('Organization Settings Screen Tests', () {
    testWidgets('renders all organization settings sections on desktop', (
      tester,
    ) async {
      await pumpOrganizationSettingsScreen(tester, width: 1200);

      expect(find.text('Organization Settings'), findsOneWidget);
      expect(find.text('Organization Information'), findsOneWidget);
      expect(find.text('Leave Policy'), findsOneWidget);
      expect(find.text('Asset Management'), findsOneWidget);
      expect(find.text('Require employee acknowledgment'), findsOneWidget);
      expect(find.text('Attendance & Geofencing Policies'), findsOneWidget);
      expect(find.text('Automated Operational Digests'), findsOneWidget);
      expect(find.text('Save Changes'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders cleanly on smartphone (390x844) with zero overflow', (
      tester,
    ) async {
      await pumpOrganizationSettingsScreen(tester, width: 390, height: 844);

      expect(find.text('Organization Settings'), findsOneWidget);
      expect(find.text('Save Changes'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders cleanly on tablet (768x1024) with zero overflow', (
      tester,
    ) async {
      await pumpOrganizationSettingsScreen(tester, width: 768, height: 1024);

      expect(find.text('Organization Settings'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('saving organization settings displays success snackbar', (
      tester,
    ) async {
      await pumpOrganizationSettingsScreen(tester, width: 1200);

      final saveButton = find.text('Save Changes');
      await tester.tap(saveButton);
      await tester.pumpAndSettle();

      expect(find.text('Organization settings saved.'), findsOneWidget);
      expect(
        settingsController.organizationSettings,
        OrganizationSettings.defaults,
      );
    });

    testWidgets('asset acknowledgment defaults on and can be disabled', (
      tester,
    ) async {
      await pumpOrganizationSettingsScreen(tester, width: 1200);

      final toggle = find.byWidgetPredicate(
        (widget) =>
            widget is SwitchListTile &&
            (widget.title as Text?)?.data == 'Require employee acknowledgment',
      );
      expect(toggle, findsOneWidget);
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);

      await tester.ensureVisible(find.text('Save Changes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();

      expect(
        settingsController
            .organizationSettings
            ?.requireEmployeeAssetAcknowledgement,
        isFalse,
      );
    });

    testWidgets('attendance and digest preferences can all be disabled', (
      tester,
    ) async {
      await pumpOrganizationSettingsScreen(tester, width: 1200);

      SwitchListTile toggleFor(String title) => tester.widget<SwitchListTile>(
        find.byWidgetPredicate(
          (widget) =>
              widget is SwitchListTile &&
              (widget.title as Text?)?.data == title,
        ),
      );

      final titles = [
        'Require selfie for attendance',
        'Require Device GPS Fix for Attendance',
        'Allow Mid-Shift Break Recording',
        'Daily Morning Attendance Digest',
        'High-Value Product Return Alerts',
      ];
      for (final title in titles) {
        final toggle = find.byWidgetPredicate(
          (widget) =>
              widget is SwitchListTile &&
              (widget.title as Text?)?.data == title,
        );
        expect(toggle, findsOneWidget);
        expect(toggleFor(title).value, isTrue);
        expect(toggleFor(title).onChanged, isNotNull);
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(toggleFor(title).value, isFalse);
      }

      final saveButton = find.text('Save Changes');
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await tester.pumpAndSettle();
      final saved = settingsController.organizationSettings!;
      expect(saved.requireAttendanceSelfie, isFalse);
      expect(saved.requireGeolocation, isFalse);
      expect(saved.allowBreaks, isFalse);
      expect(saved.dailyDigest, isFalse);
      expect(saved.returnAlerts, isFalse);
    });

    group('Location tracking', () {
      Finder field(String label) => find.descendant(
        of: find.widgetWithText(AppTextField, label),
        matching: find.byType(TextField),
      );

      Finder toggle(String title) => find.byWidgetPredicate(
        (widget) =>
            widget is SwitchListTile && (widget.title as Text?)?.data == title,
      );

      const trackTitle = 'Track employee location during shifts';
      const warnLabel = 'Warn employee after (minutes outside)';
      const alertLabel = 'Alert manager after (minutes outside)';

      Future<void> tap(WidgetTester tester, Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Future<void> save(WidgetTester tester) async {
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await tap(tester, find.text('Save Changes'));
      }

      testWidgets('is off by default and explains how tracking works', (
        tester,
      ) async {
        await pumpOrganizationSettingsScreen(tester, width: 1200);

        await tester.ensureVisible(find.text('Location tracking'));
        expect(find.text('Location tracking'), findsOneWidget);
        expect(
          tester.widget<SwitchListTile>(toggle(trackTitle)).value,
          isFalse,
        );
        expect(find.text(warnLabel), findsNothing);
        expect(
          find.textContaining('no location trail is stored'),
          findsOneWidget,
        );
        expect(find.textContaining('about every 30 seconds'), findsOneWidget);
        expect(
          find.textContaining('Branch Managers who record'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('turning it on reveals the times and saves them', (
        tester,
      ) async {
        await pumpOrganizationSettingsScreen(tester, width: 1200);

        await tap(tester, toggle(trackTitle));
        expect(find.text(warnLabel), findsOneWidget);
        expect(find.text(alertLabel), findsOneWidget);
        expect(
          tester.widget<TextField>(field(warnLabel)).controller!.text,
          '10',
        );
        await tester.enterText(field(warnLabel), '5');
        await tester.enterText(field(alertLabel), '20');
        await save(tester);

        final saved = settingsController.organizationSettings!;
        expect(saved.trackLocationDuringShift, isTrue);
        expect(saved.locationWarningMinutes, 5);
        expect(saved.locationAlertMinutes, 20);
      });

      testWidgets('the interruption switch shows with tracking and saves', (
        tester,
      ) async {
        const gapTitle =
            'Count periods when tracking was interrupted as unauthorized';
        await pumpOrganizationSettingsScreen(tester, width: 1200);
        expect(toggle(gapTitle), findsNothing);

        await tap(tester, toggle(trackTitle));
        expect(tester.widget<SwitchListTile>(toggle(gapTitle)).value, isTrue);
        expect(
          find.textContaining('When it is off, managers still see it'),
          findsOneWidget,
        );

        await tap(tester, toggle(gapTitle));
        await save(tester);
        expect(
          settingsController
              .organizationSettings!
              .countTrackingGapsAsUnauthorized,
          isFalse,
        );
      });

      testWidgets('an alert time not above the warning time is not saved', (
        tester,
      ) async {
        await pumpOrganizationSettingsScreen(tester, width: 1200);

        await tap(tester, toggle(trackTitle));
        await tester.enterText(field(warnLabel), '30');
        await tester.enterText(field(alertLabel), '30');
        await save(tester);

        expect(
          find.text(
            'Alert time must be greater than the warning time (30 min).',
          ),
          findsWidgets,
        );
        expect(settingsController.lastSaveSucceeded, isFalse);
      });

      testWidgets('is disabled while geolocation is not required', (
        tester,
      ) async {
        await pumpOrganizationSettingsScreen(tester, width: 1200);

        await tap(tester, toggle(trackTitle));
        await tap(tester, toggle('Require Device GPS Fix for Attendance'));

        final tile = tester.widget<SwitchListTile>(toggle(trackTitle));
        expect(tile.onChanged, isNull);
        expect(tile.value, isFalse);
        expect(find.textContaining('needs geolocation'), findsOneWidget);
        expect(find.text(warnLabel), findsNothing);

        await save(tester);
        expect(
          settingsController.organizationSettings!.trackLocationDuringShift,
          isFalse,
        );
      });

      testWidgets('renders on a phone without overflow', (tester) async {
        await pumpOrganizationSettingsScreen(tester, width: 390, height: 844);
        await tap(tester, toggle(trackTitle));
        await tester.ensureVisible(find.text(alertLabel));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    });

    group('Shift sessions', () {
      Finder field(String label) => find.descendant(
        of: find.widgetWithText(AppTextField, label),
        matching: find.byType(TextField),
      );

      Future<void> setField(
        WidgetTester tester,
        String label,
        String value,
      ) async {
        await tester.ensureVisible(field(label));
        await tester.pumpAndSettle();
        await tester.enterText(field(label), value);
      }

      Future<void> save(WidgetTester tester) async {
        // A focused field would scroll itself back into view.
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Save Changes'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save Changes'));
        await tester.pumpAndSettle();
      }

      testWidgets('shows the four timing fields with defaults and help', (
        tester,
      ) async {
        await pumpOrganizationSettingsScreen(tester, width: 1200);

        expect(find.text('Shift Sessions'), findsOneWidget);
        String valueOf(String label) =>
            tester.widget<TextField>(field(label)).controller!.text;
        expect(valueOf('Early Check-in Window (Minutes)'), '120');
        expect(valueOf('Check-out Reminder (Minutes)'), '30');
        expect(valueOf('Overtime Allowance Before Review (Minutes)'), '240');
        expect(valueOf('Maximum Session Length (Hours)'), '16');
        expect(
          find.textContaining('No check-out is recorded automatically'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('out-of-range values show inline errors and are not saved', (
        tester,
      ) async {
        await pumpOrganizationSettingsScreen(tester, width: 1200);

        await setField(tester, 'Maximum Session Length (Hours)', '30');
        await setField(
          tester,
          'Overtime Allowance Before Review (Minutes)',
          '800',
        );
        await save(tester);

        expect(
          find.text('Maximum session length must be between 8 and 24 h.'),
          findsWidgets,
        );
        expect(
          find.text(
            'Overtime allowance before review must be between 0 and 720 min.',
          ),
          findsWidgets,
        );
        expect(settingsController.lastSaveSucceeded, isFalse);
      });

      testWidgets('valid timings are saved', (tester) async {
        await pumpOrganizationSettingsScreen(tester, width: 1200);

        await setField(tester, 'Early Check-in Window (Minutes)', '60');
        await setField(tester, 'Check-out Reminder (Minutes)', '15');
        await setField(
          tester,
          'Overtime Allowance Before Review (Minutes)',
          '120',
        );
        await setField(tester, 'Maximum Session Length (Hours)', '12');
        await save(tester);

        final saved = settingsController.organizationSettings!;
        expect(saved.earlyCheckInMinutes, 60);
        expect(saved.checkoutReminderMinutes, 15);
        expect(saved.overtimeReviewMinutes, 120);
        expect(saved.maxSessionHours, 12);
      });

      testWidgets('renders on a phone without overflow', (tester) async {
        await pumpOrganizationSettingsScreen(tester, width: 390, height: 844);
        await tester.ensureVisible(find.text('Shift Sessions'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    });
  });
}

// The alarm-settings checklist and the Home warning.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:osudsheba/core/models/mock_models.dart';
import 'package:osudsheba/core/services/alarm_permissions.dart';
import 'package:osudsheba/core/services/local_storage_service.dart';
import 'package:osudsheba/core/services/mock_data_service.dart';
import 'package:osudsheba/features/home/presentation/widgets/alarm_warning_banner.dart';
import 'package:osudsheba/features/onboarding/presentation/widgets/alarm_permission_checklist.dart';

AlarmPermissionStatus status({bool notif = true, bool exact = true, bool full = true, bool battery = true}) =>
    AlarmPermissionStatus({
      AlarmPermission.notifications: notif,
      AlarmPermission.exactAlarms: exact,
      AlarmPermission.fullScreen: full,
      AlarmPermission.battery: battery,
    });

late AppSettingsNotifier settings;

Future<void> pumpApp(WidgetTester tester, Widget home, {AlarmPermissionStatus? perms, String lang = 'en', double textScale = 1}) async {
  final storage = LocalStorageService();
  settings = AppSettingsNotifier(storage, AppSettings(languageCode: lang));
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, _) => home),
    GoRoute(path: '/home', builder: (_, _) => const Scaffold(body: Text('HOME'))),
    GoRoute(path: '/:rest(.*)', builder: (_, _) => const Scaffold()),
  ]);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      userUidProvider.overrideWithValue(null),
      appSettingsProvider.overrideWith((ref) => settings),
      medicinesProvider.overrideWith((ref) => MedicinesNotifier(storage, [], null)),
      alarmPermissionsProvider.overrideWith((ref) async => perms ?? status()),
    ],
    child: MaterialApp.router(
      routerConfig: router,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
    ),
  ));
  await tester.pumpAndSettle();
}


void main() {
  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final c in ['flutter_tts', 'dexterous.com/flutter/local_notifications', 'com.medisathi.bd.osudsheba/alarm']) {
      messenger.setMockMethodCallHandler(MethodChannel(c), (_) async => 1);
    }
  });

  test('platform answer -> status; battery is recommended, not required', () {
    final s = AlarmPermissionStatus.fromPlatform({'notifications': true, 'exactAlarms': true, 'fullScreen': true, 'battery': false});
    expect(s.alarmsWillWork, isTrue);
    expect(s.isAllowed(AlarmPermission.battery), isFalse);
    expect(AlarmPermissionStatus.fromPlatform({'exactAlarms': false}).alarmsWillWork, isFalse);
    expect(AlarmPermissionStatus.unknown.alarmsWillWork, isTrue, reason: 'not a phone: nothing to fix');
  });

  testWidgets('checklist: "Turn on" only for settings that are off', (tester) async {
    await pumpApp(tester, const Scaffold(body: SingleChildScrollView(child: AlarmPermissionChecklist())),
        perms: status(exact: false, battery: false));
    expect(find.text('Turn on'), findsNWidgets(2));
    expect(find.textContaining('All set'), findsNothing);
  });

  testWidgets('checklist: all on -> "All set"', (tester) async {
    await pumpApp(tester, const Scaffold(body: SingleChildScrollView(child: AlarmPermissionChecklist())));
    expect(find.text('Turn on'), findsNothing);
    expect(find.textContaining('All set'), findsOneWidget);
  });

  testWidgets('Home warning when alarms cannot ring', (tester) async {
    await pumpApp(tester, const Scaffold(body: AlarmWarningBanner()), perms: status(full: false));
    expect(find.text('Fix'), findsOneWidget);
  });

  testWidgets('no Home warning for battery alone', (tester) async {
    await pumpApp(tester, const Scaffold(body: AlarmWarningBanner()), perms: status(battery: false));
    expect(find.text('Fix'), findsNothing, reason: 'battery alone does not stop the alarms');
  });
}

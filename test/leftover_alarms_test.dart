// Alarms must not outlive the person they belong to: leftovers from an earlier install are
// cleared when nobody is signed in, Android's backup does not carry them to a new install,
// and unsubscribing asks whether the reminders should keep ringing.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:osudsheba/core/models/mock_models.dart';
import 'package:osudsheba/core/services/local_storage_service.dart';
import 'package:osudsheba/core/services/mock_data_service.dart';
import 'package:osudsheba/core/services/notification_service.dart';
import 'package:osudsheba/features/settings/presentation/keep_reminders_dialog.dart';
import 'package:timezone/data/latest_all.dart' as tz;

final med = Medicine(
  id: 'm',
  name: 'Napa',
  strength: '',
  form: MedicineForm.tablet,
  dose: '1 Tablet',
  times: const ['11:59 PM'],
  mealRelation: 'After Meal',
  instruction: '',
  createdAt: DateTime(2026, 1, 1),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <String>[];

  setUpAll(() async {
    tz.initializeTimeZones();
    // In memory: real file writes never finish inside a widget test.
    await Hive.openBox<Map>('app_settings', bytes: Uint8List(0));
  });
  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dexterous.com/flutter/local_notifications'),
      (call) async {
        calls.add(call.method);
        return call.method == 'pendingNotificationRequests' ? <Map<String, Object?>>[] : null;
      },
    );
  });

  group('nobody signed in', () {
    test('every alarm is cleared, and a late dismiss does not bring them back', () async {
      await NotificationService.instance.rescheduleAll([med]);
      expect(calls, contains('zonedSchedule'));
      calls.clear();
      await NotificationService.instance.clearWhenSignedOut(() => true);
      expect(calls, contains('cancelAll'));
      await NotificationService.instance.dismissTimeSlot('11:59 PM');
      expect(calls, isNot(contains('zonedSchedule')));
    });

    test('someone signed in meanwhile: their alarms are left alone', () async {
      await NotificationService.instance.clearWhenSignedOut(() => false);
      expect(calls, isNot(contains('cancelAll')));
    });
  });

  test('Android backup leaves out both lists of set alarms', () {
    const res = 'android/app/src/main/res/xml';
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android:fullBackupContent="@xml/backup_rules"'));
    expect(manifest, contains('android:dataExtractionRules="@xml/data_extraction_rules"'));
    for (final name in ['scheduled_notifications.xml', 'alarm_launches.xml']) {
      final line = '<exclude domain="sharedpref" path="$name" />';
      expect(line.allMatches(File('$res/backup_rules.xml').readAsStringSync()), hasLength(1));
      expect(line.allMatches(File('$res/data_extraction_rules.xml').readAsStringSync()), hasLength(2),
          reason: 'cloud backup and phone-to-phone transfer');
    }
  });

  group('unsubscribing', () {
    Future<ProviderContainer> ask(WidgetTester tester, {required List<Medicine> medicines, String lang = 'en'}) async {
      final c = ProviderContainer(overrides: [
        appSettingsProvider.overrideWith((ref) => AppSettingsNotifier(LocalStorageService(), AppSettings(languageCode: lang))),
        medicinesProvider.overrideWith((ref) => MedicinesNotifier(LocalStorageService(), medicines, null)),
        doseLogsProvider.overrideWith((ref) => DoseLogsNotifier(LocalStorageService(), [], null)),
      ]);
      addTearDown(c.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) =>
                TextButton(onPressed: () => askToKeepReminders(context, ref), child: const Text('go')),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      return c;
    }

    testWidgets('Stop turns the reminders off', (tester) async {
      final c = await ask(tester, medicines: [med]);
      expect(find.text('Keep my medicine reminders?'), findsOneWidget);
      await tester.tap(find.text('Stop'));
      await tester.pumpAndSettle();
      expect(c.read(appSettingsProvider).appNotificationsEnabled, isFalse);
    });

    testWidgets('Keep, or closing the question, leaves them on', (tester) async {
      final c = await ask(tester, medicines: [med]);
      await tester.tap(find.text('Keep'));
      await tester.pumpAndSettle();
      expect(c.read(appSettingsProvider).appNotificationsEnabled, isTrue);
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.text('Stop'), findsNothing);
      expect(c.read(appSettingsProvider).appNotificationsEnabled, isTrue);
    });

    testWidgets('nothing is asked without medicines', (tester) async {
      await ask(tester, medicines: []);
      expect(find.text('Stop'), findsNothing);
    });

    testWidgets('the question fits a small phone in Bangla with large text', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await ask(tester, medicines: [med], lang: 'bn');
      expect(tester.takeException(), isNull);
      expect(find.text('বন্ধ করুন').hitTestable(), findsOneWidget);
    });
  });
}

// Opening the app with nobody signed in clears alarms an earlier install left behind, but
// only once the sign-in check has answered. (Kept in its own file with one test: the alarm
// queue lives as long as the app, so it must be created inside this test.)
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:osudsheba/app/app.dart';
import 'package:osudsheba/core/models/auth_user.dart';
import 'package:osudsheba/core/services/auth_service.dart';
import 'package:osudsheba/core/services/notification_service.dart';

void main() {
  setUpAll(() async {
    for (final box in ['app_settings', 'medicines', 'dose_logs', 'caregiver_alerts', 'user_profile']) {
      await Hive.openBox<Map>(box, bytes: Uint8List(0));
    }
  });

  testWidgets('signed out: alarms are cleared once the sign-in check answers', (tester) async {
    final calls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('dexterous.com/flutter/local_notifications'), (call) async {
      calls.add(call.method);
      return null;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('com.medisathi.bd.osudsheba/alarm'), (call) async {
      calls.add(call.method);
      return null;
    });
    final auth = StreamController<AuthUser?>();
    await tester.pumpWidget(ProviderScope(
      overrides: [authStateProvider.overrideWith((ref) => auth.stream)],
      child: const OsudShebaApp(),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(calls, isNot(contains('cancelAll')), reason: 'still checking: this may be a signed-in patient');

    auth.add(null);
    await tester.pump();
    await tester.pump();
    expect(calls, containsAllInOrder(['clearAlarmLaunches', 'cancelAll']));

    NotificationService.instance.stopForegroundAlarmMonitoring();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    unawaited(auth.close());
  });
}

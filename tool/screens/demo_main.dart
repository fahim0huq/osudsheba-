// Website screenshots: shows real OsudSheba screens with demo data (no real user's details),
// one after another, and prints "SHOT <name>" when each is ready to capture.
//   flutter run -t tool/screens/demo_main.dart -d <emulator>
// Not part of the app (lib/main.dart is): nothing here ships.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:osudsheba/app/theme.dart';
import 'package:osudsheba/core/models/mock_models.dart';
import 'package:osudsheba/core/providers/clock_provider.dart';
import 'package:osudsheba/core/services/local_storage_service.dart';
import 'package:osudsheba/core/services/mock_data_service.dart';
import 'package:osudsheba/features/adherence/presentation/adherence_dashboard_screen.dart';
import 'package:osudsheba/features/home/presentation/main_navigation_screen.dart';
import 'package:osudsheba/features/reminders/presentation/meal_times_screen.dart';
import 'package:osudsheba/features/reminders/presentation/reminder_alert_screen.dart';
import 'demo_data.dart';

final _screens = <String, Widget Function()>{
  'home': () => const MainNavigationScreen(initialTab: 0),
  'alarm': () => const ReminderAlertScreen(medicineId: 'm1', scheduledTime: '08:30 AM'),
  'add': () => const MainNavigationScreen(initialTab: 1),
  'medicines': () => const MainNavigationScreen(initialTab: 3),
  'report': () => const AdherenceDashboardScreen(),
  'mealtimes': () => const MealTimesScreen(),
};

void main() => runApp(const _ShotReel());

class _ShotReel extends StatefulWidget {
  const _ShotReel();
  @override
  State<_ShotReel> createState() => _ShotReelState();
}

class _ShotReelState extends State<_ShotReel> {
  final _shots = [for (final lang in ['bn', 'en']) for (final s in _screens.keys) (lang, s)];
  int _i = 0;

  @override
  void initState() {
    super.initState();
    _next();
  }

  void _next() {
    // Time for fonts and animations to settle, then announce; the capture script takes it.
    Timer(const Duration(seconds: 7), () {
      final (lang, name) = _shots[_i];
      debugPrint('SHOT ${name}_$lang');
      Timer(const Duration(seconds: 4), () {
        if (_i + 1 < _shots.length) {
          setState(() => _i++);
          _next();
        } else {
          debugPrint('SHOT done');
        }
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final (lang, name) = _shots[_i];
    final bn = lang == 'bn';
    final storage = LocalStorageService();
    final screen = _screens[name]!();
    return ProviderScope(
      key: ValueKey('$lang-$name'),
      overrides: [
        userUidProvider.overrideWithValue(null),
        appSettingsProvider.overrideWith((ref) => AppSettingsNotifier(storage, AppSettings(languageCode: lang))),
        userProfileProvider.overrideWith((ref) => UserProfileNotifier(storage,
            UserProfile(id: '1', name: bn ? 'রহিমা' : 'Rahima', role: 'Patient', profileCompleted: true), null)),
        medicinesProvider.overrideWith((ref) => MedicinesNotifier(storage, demoMedicines(bn), null)),
        doseLogsProvider.overrideWith((ref) => DoseLogsNotifier(storage, demoLogs(), null)),
        minuteClockProvider.overrideWith((ref) => Stream.value(demoNow)),
      ],
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        routerConfig: GoRouter(routes: [
          GoRoute(path: '/', builder: (_, _) => screen),
          GoRoute(path: '/:rest(.*)', builder: (_, _) => const Scaffold()),
        ]),
      ),
    );
  }
}

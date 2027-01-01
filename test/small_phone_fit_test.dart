// Every screen and sheet on small phones, in Bangla and English, at the app's text sizes: no
// text may be cut off, squeezed, covered by something else, or impossible to scroll to.
//
// To look at the screens too: flutter test --dart-define=SHOTS=/some/folder test/small_phone_fit_test.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive/hive.dart';
import 'package:osudsheba/app/theme.dart';
import 'package:osudsheba/core/models/auth_user.dart';
import 'package:osudsheba/core/models/mock_models.dart';
import 'package:osudsheba/core/models/subscription.dart';
import 'package:osudsheba/core/providers/family_providers.dart';
import 'package:osudsheba/core/providers/subscription_provider.dart';
import 'package:osudsheba/core/services/alarm_permissions.dart';
import 'package:osudsheba/core/services/auth_service.dart';
import 'package:osudsheba/core/services/family_service.dart';
import 'package:osudsheba/core/services/local_storage_service.dart';
import 'package:osudsheba/core/services/mock_data_service.dart';
import 'package:osudsheba/core/services/scan/prescription_text_parser.dart';
import 'package:osudsheba/core/services/update_check_service.dart';
import 'package:osudsheba/features/adherence/presentation/adherence_dashboard_screen.dart';
import 'package:osudsheba/features/adherence/presentation/adherence_history_screen.dart';
import 'package:osudsheba/features/adherence/presentation/adherence_insights_screen.dart';
import 'package:osudsheba/features/auth/presentation/forgot_password_screen.dart';
import 'package:osudsheba/features/auth/presentation/login_screen.dart';
import 'package:osudsheba/features/auth/presentation/phone_verification_screen.dart';
import 'package:osudsheba/features/caregiver/presentation/caregiver_alerts_screen.dart';
import 'package:osudsheba/features/caregiver/presentation/caregiver_invite_screen.dart';
import 'package:osudsheba/features/caregiver/presentation/caregiver_patient_detail_screen.dart';
import 'package:osudsheba/features/family/presentation/care_person_screen.dart';
import 'package:osudsheba/features/family/presentation/join_care_screen.dart';
import 'package:osudsheba/features/family/presentation/reminder_sheet.dart';
import 'package:osudsheba/features/home/presentation/main_navigation_screen.dart';
import 'package:osudsheba/features/medicines/presentation/buy_guide_screen.dart';
import 'package:osudsheba/features/medicines/presentation/dose_action_screen.dart';
import 'package:osudsheba/features/medicines/presentation/edit_medicine_screen.dart';
import 'package:osudsheba/features/medicines/presentation/medicine_detail_screen.dart';
import 'package:osudsheba/features/medicines/presentation/todays_medicines_screen.dart';
import 'package:osudsheba/features/medicines/presentation/widgets/dates_notes_sheet.dart';
import 'package:osudsheba/features/medicines/presentation/widgets/medicine_actions_sheet.dart';
import 'package:osudsheba/features/medicines/presentation/widgets/stock_sheet.dart';
import 'package:osudsheba/features/onboarding/presentation/alarm_setup_screen.dart';
import 'package:osudsheba/features/onboarding/presentation/language_selection_screen.dart';
import 'package:osudsheba/features/onboarding/presentation/onboarding_screen.dart';
import 'package:osudsheba/features/prescription/presentation/ai_prescription_review_screen.dart';
import 'package:osudsheba/features/prescription/presentation/photo_entry_screen.dart';
import 'package:osudsheba/features/prescription/presentation/widgets/scan_draft_editor.dart';
import 'package:osudsheba/features/profile/presentation/patient_profile_setup_screen.dart';
import 'package:osudsheba/features/reminders/presentation/meal_times_screen.dart';
import 'package:osudsheba/features/reminders/presentation/reminder_alert_screen.dart';
import 'package:osudsheba/features/reminders/presentation/reminder_settings_screen.dart';
import 'package:osudsheba/features/settings/presentation/language_settings_screen.dart';
import 'package:osudsheba/features/settings/presentation/privacy_screen.dart';
import 'package:osudsheba/features/settings/presentation/settings_screen.dart';
import 'package:osudsheba/features/subscription/presentation/subscription_screen.dart';
import 'package:osudsheba/features/subscription/presentation/widgets/verify_number_sheet.dart';
import 'package:osudsheba/shared/widgets/confirm_dialog.dart';
import 'support/fit_audit.dart';

const _shots = String.fromEnvironment('SHOTS');

/// The smallest phones in use, and the most common small size.
const _phones = [Size(320, 568), Size(360, 640)];

/// Normal (the app's default), Extra large (the app's biggest), and Extra large on top of a
/// phone that is itself set to large text (the most the app allows).
const _textScales = [1.1, 1.4, 2.0];
const _keyboard = 260.0;

class _Auth implements AuthService {
  _Auth(this.currentUser);
  @override
  final AuthUser? currentUser;
  @override
  Stream<AuthUser?> get authStateChanges => Stream.value(currentUser);
  @override
  Future<String?> getIdToken() async => null;
  @override
  String? get signInMethod => 'password';
  @override
  bool get hasRecentSignIn => true;
  @override
  dynamic noSuchMethod(Invocation invocation) async {}
}

class _Subscriptions extends StateNotifier<AsyncValue<Subscription>> implements SubscriptionNotifier {
  _Subscriptions(Subscription s) : super(AsyncValue.data(s));
  @override
  Future<void> refreshStatus() async {}
  @override
  Future<String> requestOtp(String phone) async => 'ref';
  @override
  dynamic noSuchMethod(Invocation invocation) async {}
}

final _now = DateTime.now();

List<Medicine> _medicines(bool bn) {
  Medicine med(String id, String name, String strength, MedicineForm form, String dose, List<String> times,
          String meal, String note, {double? stock}) =>
      Medicine(
        id: id,
        name: name,
        strength: strength,
        form: form,
        dose: dose,
        times: times,
        mealRelation: meal,
        instruction: note,
        startDate: _now.subtract(const Duration(days: 9)),
        createdAt: _now.subtract(const Duration(days: 9)),
        stockCount: stock,
        stockSetAt: stock == null ? null : _now.subtract(const Duration(days: 1)),
      );
  return [
    med('m1', bn ? 'নাপা এক্সটেন্ড' : 'Napa Extend', '665mg', MedicineForm.tablet, '1 Tablet',
        ['06:00 AM', '02:00 PM', '11:30 PM'], 'After Meal',
        bn ? 'এক গ্লাস হালকা গরম পানির সাথে খাবেন' : 'Take with a full glass of warm water', stock: 4),
    med('m2', bn ? 'অ্যামলোডিপিন ও লোসার্টান পটাশিয়াম' : 'Amlodipine + Losartan Potassium', '5/50mg',
        MedicineForm.capsule, '1 Capsule', ['06:00 AM', '11:30 PM'], 'Before Meal', '', stock: 60),
    med('m3', bn ? 'সেকলো' : 'Seclo', '20mg', MedicineForm.syrup, '2 spoon', ['11:30 PM'], 'With Meal', ''),
  ];
}

List<DoseLog> _logs() => [
      for (final (i, status) in ['taken', 'missed', 'skipped', 'late', 'snoozed', 'taken', 'taken'].indexed)
        DoseLog(
          id: 'l$i',
          medicineId: i.isEven ? 'm1' : 'm2',
          medicineName: i.isEven ? 'Napa Extend 665mg' : 'Amlodipine + Losartan Potassium 5/50mg',
          scheduledTime: '06:00 AM',
          actualTime: DateTime(_now.year, _now.month, _now.day - i, 0, 1),
          status: status,
        ),
    ];

List<ScanDraft> _drafts(bool bn) => [
      for (final m in _medicines(bn))
        ScanDraft(
          medicine: m,
          sourceText: 'Tab. Napa Extend 665 mg 1+1+1 after meal 7 days',
          generic: 'Paracetamol',
          readAs: 'Nape Extond',
          issues: ScanIssue.values.toSet(),
        ),
    ];

const _person = CaredPerson(uid: 'p1', name: 'মোহাম্মদ আব্দুর রহমান', phone: '01812345678');

/// One screen or sheet to check.
class _Case {
  const _Case(this.name, this.build,
      {this.open, this.act, this.keyboard = false, this.signedIn = true, this.subscribed = true, this.empty = false});
  final String name;
  final Widget Function(bool bn) build;

  /// Opens a sheet or dialog over a blank page.
  final void Function(BuildContext context, WidgetRef ref, bool bn)? open;

  /// Taps to do first.
  final Future<void> Function(WidgetTester tester, bool bn)? act;

  /// The on-screen keyboard is open.
  final bool keyboard;
  final bool signedIn, subscribed;
  final bool empty;
}

Widget _blank(bool bn) => const Scaffold();

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f.first);
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tap(f.first, warnIfMissed: false);
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

final _cases = <_Case>[
  _Case('language-selection', (_) => const LanguageSelectionScreen(), signedIn: false),
  _Case('onboarding', (_) => const OnboardingScreen(), signedIn: false),
  _Case('login', (_) => const LoginScreen(), signedIn: false),
  _Case('login-keyboard', (_) => const LoginScreen(), signedIn: false, keyboard: true),
  _Case('sign-up', (_) => const LoginScreen(isSignUp: true), signedIn: false),
  _Case('phone-sign-in', (_) => const PhoneVerificationScreen(), signedIn: false),
  _Case('forgot-password', (_) => const ForgotPasswordScreen(), signedIn: false),
  _Case('subscription', (_) => const SubscriptionScreen(), subscribed: false),
  _Case('profile-setup', (_) => const PatientProfileSetupScreen()),
  _Case('alarm-setup', (_) => const AlarmSetupScreen()),
  _Case('home', (_) => const MainNavigationScreen()),
  _Case('home-empty', (_) => const MainNavigationScreen(), empty: true),
  _Case('home-lapsed', (_) => const MainNavigationScreen(), subscribed: false),
  _Case('add-medicine', (_) => const MainNavigationScreen(initialTab: 1)),
  _Case('scan', (_) => const MainNavigationScreen(initialTab: 2)),
  _Case('medicines', (_) => const MainNavigationScreen(initialTab: 3)),
  _Case('medicines-empty', (_) => const MainNavigationScreen(initialTab: 3), empty: true),
  _Case('family', (_) => const MainNavigationScreen(initialTab: 4)),
  _Case('today', (_) => const TodaysMedicinesScreen()),
  _Case('today-all', (_) => const TodaysMedicinesScreen(initialTab: 1)),
  _Case('medicine-detail', (bn) => MedicineDetailScreen(medicine: _medicines(bn).first)),
  _Case('edit-medicine', (bn) => EditMedicineScreen(medicine: _medicines(bn).first)),
  _Case('dose-action', (_) => const DoseActionScreen(scheduledTime: '11:30 PM')),
  _Case('buy-guide', (_) => const BuyGuideScreen(medicineId: 'm1')),
  _Case('scan-review', (bn) => AiPrescriptionReviewScreen(drafts: _drafts(bn))),
  _Case('photo-entry', (_) => const PhotoEntryScreen(imagePath: '/none.jpg')),
  _Case('alarm', (_) => const ReminderAlertScreen(medicineId: 'm1', scheduledTime: '11:30 PM')),
  _Case('reminder-settings', (_) => const ReminderSettingsScreen()),
  _Case('meal-times', (_) => const MealTimesScreen()),
  _Case('report', (_) => const AdherenceDashboardScreen()),
  _Case('report-history', (_) => const AdherenceHistoryScreen()),
  _Case('report-tips', (_) => const AdherenceInsightsScreen()),
  _Case('family-contact', (_) => const CaregiverInviteScreen()),
  _Case('family-my-details', (_) => const CaregiverPatientDetailScreen()),
  _Case('family-alerts', (_) => const CaregiverAlertsScreen()),
  _Case('family-person', (_) => const CarePersonScreen(person: _person)),
  _Case('family-join', (_) => const JoinCareScreen()),
  _Case('settings', (_) => const SettingsScreen()),
  _Case('settings-plan-sheet', (_) => const SettingsScreen(),
      act: (tester, bn) => _tap(tester, find.text(bn ? 'সাবস্ক্রিপশন ও প্রিমিয়াম' : 'Subscription & Premium'))),
  _Case('privacy', (_) => const PrivacyScreen()),
  _Case('language-settings', (_) => const LanguageSettingsScreen()),
  _Case('confirm-dialog', _blank,
      open: (context, ref, bn) => showConfirmDialog(
            context,
            title: bn ? 'অ্যাকাউন্ট মুছে ফেলবেন?' : 'Delete your account?',
            message: bn
                ? 'এই ডোজটি "বাদ দেওয়া হয়েছে" হিসেবে রেকর্ড হবে এবং আজ এই সময়ের জন্য আর অ্যালার্ম বাজবে না। ডাক্তারের পরামর্শ ছাড়া ওষুধ বাদ দেবেন না।'
                : 'This dose will be recorded as skipped and the alarm will not ring again for this time today. Do not skip medicines unless your doctor told you to.',
            confirmLabel: bn ? 'হ্যাঁ, আমার অ্যাকাউন্ট মুছুন' : 'Yes, delete my account',
            cancelLabel: bn ? 'না, ফিরে যান' : 'No, go back',
          )),
  _Case('verify-number-sheet', _blank,
      open: (context, ref, bn) => showVerifyNumberSheet(context, initialPhone: '01812345678')),
  _Case('verify-number-sheet-keyboard', _blank,
      keyboard: true, open: (context, ref, bn) => showVerifyNumberSheet(context, initialPhone: '01812345678')),
  _Case('reminder-method-sheet', _blank,
      open: (context, ref, bn) => showReminderMethodSheet(context, bn: bn, phone: '01812345678')),
  _Case('medicine-actions-sheet', _blank,
      open: (context, ref, bn) => showMedicineActions(context, ref, _medicines(bn).first)),
  _Case('stock-sheet', _blank,
      open: (context, ref, bn) => showStockSheet(context,
          medicine: _medicines(bn).first, lang: bn ? 'bn' : 'en', adding: true, current: 4)),
  _Case('stock-sheet-keyboard', _blank,
      keyboard: true,
      open: (context, ref, bn) => showStockSheet(context,
          medicine: _medicines(bn).first, lang: bn ? 'bn' : 'en', adding: true, current: 4)),
  _Case('dates-sheet', _blank,
      open: (context, ref, bn) => showDatesNotesSheet(
          context, DatesNotes(start: _now, end: _now, stock: 30), bn ? 'bn' : 'en', MedicineForm.tablet)),
  _Case('dates-sheet-keyboard', _blank,
      keyboard: true,
      open: (context, ref, bn) => showDatesNotesSheet(
          context, DatesNotes(start: _now, end: _now, stock: 30), bn ? 'bn' : 'en', MedicineForm.tablet)),
  _Case('scan-edit-sheet', _blank, open: (context, ref, bn) => editScanDraft(context, _drafts(bn).first, bn)),
];

class _Opener extends ConsumerStatefulWidget {
  const _Opener(this.open, this.bn);
  final void Function(BuildContext, WidgetRef, bool) open;
  final bool bn;
  @override
  ConsumerState<_Opener> createState() => _OpenerState();
}

class _OpenerState extends ConsumerState<_Opener> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.open(context, ref, widget.bn));
  }

  @override
  Widget build(BuildContext context) => const Scaffold();
}

Widget _app(_Case c, bool bn, double textScale) {
  final storage = LocalStorageService();
  final lang = bn ? 'bn' : 'en';
  final page = c.open == null ? c.build(bn) : _Opener(c.open!, bn);
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, _) => page),
    GoRoute(path: '/:rest(.*)', builder: (_, _) => const Scaffold()),
  ]);
  final user = c.signedIn ? const AuthUser(uid: 'u1', email: 'abdur.rahman@example.com', phoneNumber: '+8801812345678') : null;
  return ProviderScope(
    overrides: [
      userUidProvider.overrideWithValue(null),
      userStorageInitProvider.overrideWith((ref, _) async => true),
      authServiceProvider.overrideWithValue(_Auth(user)),
      subscriptionProvider.overrideWith((ref) => _Subscriptions(c.subscribed
          ? Subscription(
              status: 'active', entitlementActive: true, phoneMasked: '018****5678', frequency: 'daily', subscribedAt: _now)
          : Subscription.unsubscribed())),
      appPricingInfoProvider.overrideWith((ref) async => AppPricingInfo.fallback),
      appSettingsProvider.overrideWith((ref) => AppSettingsNotifier(
          storage, AppSettings(languageCode: lang, userRole: 'Patient', onboardingCompleted: true, textScale: 1.4))),
      userProfileProvider.overrideWith((ref) => UserProfileNotifier(
          storage,
          UserProfile(
              name: bn ? 'মোহাম্মদ আব্দুর রহমান' : 'Mohammad Abdur Rahman',
              age: '67',
              role: 'Patient',
              chronicConditions: bn ? 'উচ্চ রক্তচাপ, ডায়াবেটিস' : 'High blood pressure, diabetes',
              emergencyContact: '01812345678'),
          null)),
      medicinesProvider.overrideWith((ref) => MedicinesNotifier(storage, c.empty ? [] : _medicines(bn), null)),
      doseLogsProvider.overrideWith((ref) => DoseLogsNotifier(storage, c.empty ? [] : _logs(), null)),
      alarmPermissionsProvider.overrideWith(
          (ref) async => AlarmPermissionStatus({for (final p in AlarmPermission.values) p: false})),
      appUpdateProvider.overrideWith((ref) async => const AppUpdate(
            latestVersion: '1.0.9',
            latestBuild: 99,
            required: false,
            downloadUrl: 'https://example.com',
            notesEn: 'Alarms now open while you use the phone.',
            notesBn: 'ফোন ব্যবহারের সময়ও এখন অ্যালার্ম খোলে।',
          )),
      nudgesProvider.overrideWith((ref) => Stream.value(
          [Nudge(id: 'n', fromName: 'Rahima', message: bn ? 'বাবা, ওষুধ খেয়েছেন?' : 'Did you take your medicine?', sentAt: _now)])),
      myFamilyProvider.overrideWith((ref) => Stream.value(const [
            FamilyMember(uid: 'f1', name: 'Rahima Khatun', active: true),
            FamilyMember(uid: 'f2', name: 'করিম উদ্দিন', active: false),
          ])),
      caringProvider.overrideWith((ref) => Stream.value(const [_person])),
      careAccessProvider.overrideWith((ref, _) => Stream.value('active')),
      careMedicinesProvider.overrideWith((ref, _) => Stream.value(_medicines(bn))),
      careLogsProvider.overrideWith((ref, _) => Stream.value(_logs())),
      caregiverAlertsProvider.overrideWith((ref) => CaregiverAlertsNotifier(
          storage,
          [
            CaregiverAlert(
                id: 'a1',
                title: 'Missed dose',
                message: 'Napa Extend 665mg (6:00 AM) was not taken.',
                severity: 'High',
                time: '6:30 AM',
                kind: 'missed_dose',
                medicineName: 'Napa Extend 665mg',
                scheduledTime: '06:00 AM',
                occurredAt: _now),
          ],
          null)),
    ],
    child: MaterialApp.router(
      debugShowCheckedModeBanner: false,
      theme: withPhoneFonts(AppTheme.lightTheme),
      routerConfig: router,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
    ),
  );
}

Future<List<String>> _check(WidgetTester tester, _Case c, Size phone, bool bn, double scale) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = phone;
  tester.view.padding = const FakeViewPadding(top: 24);
  if (c.keyboard) tester.view.viewInsets = const FakeViewPadding(bottom: _keyboard);
  final problems = <String>{}, covered = <String>{}, clear = <String>{};
  final previous = FlutterError.onError;
  FlutterError.onError = (d) {
    final text = d.exceptionAsString();
    // Fonts are not downloaded in tests, and one layout error makes its parents complain too.
    if (text.contains('Failed to load font') || text.contains('was not laid out')) return;
    if (text.contains('ListTile background color')) return; // a hint about tap colours, not about fit
    final at = RegExp(r'/(lib/[^\s:]+\.dart:\d+)').firstMatch(d.toString())?.group(1);
    problems.add('${text.split('\n').first} ${at ?? ''}');
  };
  try {
    await tester.pumpWidget(_app(c, bn, scale));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    await c.act?.call(tester, bn);
    final shot = '$_shots/${c.name}-${phone.width.toInt()}-${bn ? 'bn' : 'en'}-$scale';
    // The whole page, one screen at a time.
    for (var step = 0; step < 12; step++) {
      // At the very largest size a long word may not fit one line on a 320-wide phone.
      final seen = readScreen(tester, brokenWords: scale < 2);
      problems.addAll(seen.problems);
      covered.addAll(seen.covered);
      clear.addAll(seen.clear);
      if (_shots.isNotEmpty) await saveScreenshot(tester, '$shot-$step.png');
      final position = _mainScroll(tester);
      if (position == null || position.pixels >= position.maxScrollExtent - 1) break;
      position.jumpTo((position.pixels + position.viewportDimension * 0.8).clamp(0, position.maxScrollExtent));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 600));
    }
  } finally {
    FlutterError.onError = previous;
    await tester.pumpWidget(const SizedBox());
    tester.view.reset();
  }
  return [...problems, for (final t in covered.difference(clear)) 'covered by something: $t'];
}

/// The topmost up-and-down scroll area that can move.
ScrollPosition? _mainScroll(WidgetTester tester) {
  for (final s in tester.stateList<ScrollableState>(find.byType(Scrollable)).toList().reversed) {
    if (s.widget.axis != Axis.vertical || s.widget.physics is NeverScrollableScrollPhysics) continue;
    if (find.ancestor(of: find.byWidget(s.widget), matching: find.byType(EditableText)).evaluate().isNotEmpty) continue;
    if (ModalRoute.of(s.context)?.isCurrent == false) continue;
    if (s.position.maxScrollExtent > 0) return s.position;
  }
  return null;
}

void main() {
  setUpAll(() async {
    await loadPhoneFonts();
    // In memory: real file writes never finish inside a widget test.
    for (final box in ['app_settings', 'medicines', 'dose_logs', 'caregiver_alerts', 'user_profile']) {
      await Hive.openBox<Map>(box, bytes: Uint8List(0));
    }
  });

  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final channel in ['flutter_tts', 'dexterous.com/flutter/local_notifications']) {
      messenger.setMockMethodCallHandler(MethodChannel(channel), (_) async => 1);
    }
  });

  for (final c in _cases) {
    testWidgets('${c.name}: all text can be read on small phones', (tester) async {
      final found = <String, List<String>>{};
      for (final phone in _phones) {
        for (final bn in [true, false]) {
          for (final scale in _textScales) {
            for (final p in await _check(tester, c, phone, bn, scale)) {
              (found[p] ??= []).add('${phone.width.toInt()}/$scale');
            }
          }
        }
      }
      expect(found, isEmpty,
          reason: found.entries.map((e) => '  ${e.key}   [${e.value.join(', ')}]').join('\n'));
    });
  }
}

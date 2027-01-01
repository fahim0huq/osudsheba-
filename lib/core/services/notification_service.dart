import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import '../models/mock_models.dart';
import '../utils/schedule_utils.dart';
import '../utils/stock.dart';
import '../utils/time_utils.dart';
import '../utils/dose_slots.dart';
import '../utils/dose_text.dart';
import 'local_storage_service.dart';

class NotificationService {
  static final NotificationService instance = NotificationService._();
  NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();

  /// Payload stored during cold start launch from notification
  String? launchPayload;

  /// True while a medicine alarm screen is open (set when it is being opened). The start-up
  /// screen must not navigate away then: doing so replaced the alarm a moment after it
  /// appeared over the lock screen, and it only came back after the phone was unlocked.
  final ValueNotifier<bool> alarmScreenOpen = ValueNotifier(false);

  /// How many alarm screens are actually built (alarmScreenOpen is set slightly earlier).
  int alarmScreensMounted = 0;

  /// Stream controller to expose tap payload responses to the app
  static final StreamController<String?> selectNotificationPayload = StreamController<String?>.broadcast();

  /// Channel ID for high-importance medication alarms
  static const String channelId = 'medication_alarms_channel_v2';
  static const String channelName = 'Medication Alarms';
  static const String channelDesc = 'High-priority medication reminders and alarms.';

  /// Channel for reminders sent by family (must match the server's push channelId).
  static const String familyChannelId = 'family_reminders';

  /// Channel for "time to buy more" reminders: an ordinary notification, never an alarm.
  static const String refillChannelId = 'refill_reminders';

  /// Initialize timezones, platform initialization settings, and channels
  Future<void> init() async {
    if (kIsWeb) return;
    // 1. Timezone initialization
    tz.initializeTimeZones();
    try {
      final String timeZoneName = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(timeZoneName));
      dev.log('NotificationService: Local timezone initialized to $timeZoneName');
    } catch (e) {
      // Falling back to UTC would make every alarm ring hours early/late (Bangladesh is
      // UTC+6). Pick a zone that matches the phone's current UTC offset instead.
      dev.log('NotificationService: timezone lookup failed ($e); matching by UTC offset.');
      tz.setLocalLocation(_locationForCurrentOffset());
    }

    // 2. Initialization Settings
    const AndroidInitializationSettings androidInit = AndroidInitializationSettings('@mipmap/launcher_icon');
    const DarwinInitializationSettings iosInit = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    const InitializationSettings initSettings = InitializationSettings(
      android: androidInit,
      iOS: iosInit,
    );

    await _plugin.initialize(
      initSettings,
      onDidReceiveNotificationResponse: (NotificationResponse response) {
        final String? payload = response.payload;
        dev.log('NotificationService: Tap detected with payload: $payload');
        selectNotificationPayload.add(payload);
      },
    );

    // 2.5. Cold start app launch details
    final launchDetails = await _plugin.getNotificationAppLaunchDetails();
    if (launchDetails?.didNotificationLaunchApp ?? false) {
      launchPayload = launchDetails?.notificationResponse?.payload;
      dev.log('NotificationService: App launched from notification with payload: $launchPayload');
    }

    // 3. Android High-Importance Channel Creation with Full Alarm Attributes
    final androidPlugin = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin != null) {
      const AndroidNotificationChannel channel = AndroidNotificationChannel(
        channelId,
        channelName,
        description: channelDesc,
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
        showBadge: true,
        audioAttributesUsage: AudioAttributesUsage.alarm,
      );
      await androidPlugin.createNotificationChannel(channel);
      // Reminders a family member sends (push). Separate from medicine alarms, so they never
      // ring like an alarm and can be silenced on their own in Android settings.
      await androidPlugin.createNotificationChannel(const AndroidNotificationChannel(
        familyChannelId,
        'Family reminders',
        description: 'Reminders sent by family members who help you with your medicines.',
        importance: Importance.high,
      ));
      await androidPlugin.createNotificationChannel(const AndroidNotificationChannel(
        refillChannelId,
        'Medicine stock',
        description: 'Reminders to buy a medicine before it runs out.',
        importance: Importance.high,
      ));
    }
  }

  tz.Location _locationForCurrentOffset() {
    final offset = DateTime.now().timeZoneOffset;
    if (offset == const Duration(hours: 6)) return tz.getLocation('Asia/Dhaka');
    final nowUtc = DateTime.now().toUtc().millisecondsSinceEpoch;
    for (final loc in tz.timeZoneDatabase.locations.values) {
      if (loc.timeZone(nowUtc).offset == offset.inMilliseconds) return loc;
    }
    return tz.UTC;
  }

  bool _permissionsRequested = false;

  /// Requests notification/alarm permissions at most once per app session.
  Future<void> ensurePermissionsRequested() async {
    if (_permissionsRequested || kIsWeb) return;
    _permissionsRequested = true;
    try {
      await requestPermissions();
    } catch (e) {
      dev.log('NotificationService: permission request failed: $e');
    }
  }

  /// Request runtime permissions for notifications and exact alarms
  Future<bool> requestPermissions() async {
    if (kIsWeb) return false;
    bool notificationsGranted = false;

    // iOS Request
    final iosPlugin = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
    if (iosPlugin != null) {
      final bool? granted = await iosPlugin.requestPermissions(
        alert: true,
        badge: true,
        sound: true,
      );
      notificationsGranted = granted ?? false;
    }

    // Android Request
    final androidPlugin = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin != null) {
      final bool? granted = await androidPlugin.requestNotificationsPermission();
      notificationsGranted = granted ?? false;

      // Request exact alarm permission if compileSdk/targetSdk target Android 12+ (API 31+)
      try {
        await androidPlugin.requestExactAlarmsPermission();
      } catch (e) {
        dev.log('NotificationService: Exact alarm permission request error: $e');
      }
    }

    return notificationsGranted;
  }

  static const _alarmChannel = MethodChannel('com.medisathi.bd.osudsheba/alarm');

  /// Whether this phone will open the alarm full screen (Android 14+ asks the user).
  Future<bool> canUseFullScreen() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _alarmChannel.invokeMethod<bool>('canUseFullScreen') ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Android 14+ lets the user switch off full-screen alarms per app. Asks for it (opens the
  /// system page when needed) and returns whether full-screen alarms can be shown.
  Future<bool> requestFullScreenPermission() async {
    if (kIsWeb) return false;
    final androidPlugin = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin == null) return true;
    try {
      return await androidPlugin.requestFullScreenIntentPermission() ?? false;
    } catch (e) {
      dev.log('NotificationService: full-screen permission request failed: $e');
      return false;
    }
  }

  /// Get standard alarm notification details for Android and iOS
  NotificationDetails _buildAlarmNotificationDetails({
    required String ticker,
    List<String> lines = const [],
    String? summary,
  }) {
    // Full-screen alarm (the user's choice in Reminder settings): Android opens the alarm
    // screen over the lock screen and wakes the phone. Otherwise a notification only.
    final fullScreen = (LocalStorageService().getSettings() ?? AppSettings()).fullScreenAlarms;
    final AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
      channelId,
      channelName,
      channelDescription: channelDesc,
      importance: Importance.max,
      priority: Priority.max,
      playSound: true,
      enableVibration: true,
      category: AndroidNotificationCategory.alarm,
      fullScreenIntent: fullScreen,
      visibility: NotificationVisibility.public,
      audioAttributesUsage: AudioAttributesUsage.alarm,
      ongoing: true,
      autoCancel: true,
      ticker: ticker,
      // Expanded notification (phones without the full-screen alarm): every medicine of the
      // time on its own line with its dose. (Previously an empty big-text style.)
      styleInformation: lines.isEmpty
          ? null
          : InboxStyleInformation(lines, contentTitle: ticker, summaryText: summary),
    );

    const DarwinNotificationDetails iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      interruptionLevel: InterruptionLevel.timeSensitive,
    );

    return NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );
  }


  // ---------------------------------------------------------------------------
  // Notification IDs
  //
  // Three separate ID spaces so they can never overwrite each other:
  //  * repeating daily alarm for a time slot        -> 'slot|08:00 AM'
  //  * one-off alarm for a slot on a specific date   -> 'day|08:00 AM|20261118'
  //  * snooze for a slot                             -> 'snooze|08:00 AM'
  // (Previously a snooze reused the daily slot ID, which silently replaced the
  // repeating alarm with a one-shot one, and TAKEN cancelled the repeating alarm.)
  // ---------------------------------------------------------------------------

  static int _stableId(String key) {
    // FNV-1a 32-bit: stable across app restarts and Dart versions (String.hashCode is not
    // guaranteed to be), so IDs written by an earlier run can still be cancelled.
    var hash = 0x811c9dc5;
    for (final unit in key.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash & 0x7FFFFFFF;
  }

  static String _slotKey(String timeStr) => normalizeTimeString(timeStr) ?? timeStr.trim().toUpperCase();

  /// ID of the repeating daily alarm for a time slot.
  int getTimeSlotNotificationId(String timeStr) => _stableId('slot|${_slotKey(timeStr)}');

  int _dayNotificationId(String timeStr, DateTime day) =>
      _stableId('day|${_slotKey(timeStr)}|${day.year}${day.month.toString().padLeft(2, '0')}${day.day.toString().padLeft(2, '0')}');

  int _snoozeNotificationId(String timeStr) => _stableId('snooze|${_slotKey(timeStr)}');

  /// Legacy per-medicine ID (kept so alarms created by older app versions can be cancelled).
  int getNotificationId(String medicineId, String timeStr) {
    return (medicineId.hashCode ^ timeStr.trim().toUpperCase().hashCode) & 0x7FFFFFFF;
  }

  int _legacySlotId(String timeStr) => timeStr.trim().toUpperCase().hashCode & 0x7FFFFFFF;

  /// How far ahead one-off alarms are created for medicines that have an end date (alarms
  /// are rebuilt whenever the app is opened, so the window keeps moving forward). Someone
  /// who only dismisses the notifications and never opens the app still gets a month.
  /// iOS keeps only the 64 nearest notifications, so it stays short there.
  static int get scheduleHorizonDays => defaultTargetPlatform == TargetPlatform.iOS ? 10 : 30;

  /// Android refuses more than 500 alarms per app (Samsung); stay well under it.
  static const int alarmBudget = 300;

  /// The days ahead to schedule for [slotCount] time slots: fewer when there are many slots.
  static int horizonFor(int slotCount) =>
      slotCount == 0 ? scheduleHorizonDays : (alarmBudget ~/ slotCount - 1).clamp(7, scheduleHorizonDays);

  // ---------------------------------------------------------------------------
  // Grouping
  // ---------------------------------------------------------------------------

  /// Groups medicines due on [day] (default: today) by canonical time slot.
  /// Only active medicines whose start/end dates include [day] are included,
  /// and times are normalised ("8:00 am" and "08:00 AM" share one slot).
  Map<String, List<Medicine>> groupMedicinesByTime(List<Medicine> medicines, {DateTime? day}) {
    final onDay = day ?? DateTime.now();
    final Map<String, List<Medicine>> grouped = {};
    for (final med in medicines) {
      if (!med.isScheduledOn(onDay)) continue;
      for (final timeStr in med.times) {
        final slot = normalizeTimeString(timeStr);
        if (slot == null) {
          dev.log('NotificationService: Unparseable time "$timeStr" for ${med.name}; no alarm can be set for it.');
          continue;
        }
        final list = grouped.putIfAbsent(slot, () => []);
        if (!list.any((m) => m.id == med.id)) list.add(med);
      }
    }
    return grouped;
  }

  // ---------------------------------------------------------------------------
  // Scheduling
  // ---------------------------------------------------------------------------

  Future<void> _serial = Future.value();
  List<Medicine>? _lastMeds;
  List<DoseLog>? _lastLogs;
  List<Medicine>? _queuedMeds;
  List<DoseLog>? _queuedLogs;
  bool _rescheduleQueued = false;

  /// Rebuilds every medication alarm from the current medicines and today's dose logs.
  ///
  /// Calls are serialised and coalesced: rapid changes (e.g. saving three medicines from a
  /// prescription) result in one consistent rebuild instead of interleaved cancel/schedule
  /// races. Pending snoozes are preserved.
  Future<void> rescheduleAll(List<Medicine> medicines, {List<DoseLog> logs = const []}) {
    if (kIsWeb) return Future.value();
    _queuedMeds = List.of(medicines);
    _queuedLogs = List.of(logs);
    _lastMeds = _queuedMeds;
    _lastLogs = _queuedLogs;
    if (_rescheduleQueued) return _serial;
    _rescheduleQueued = true;
    _serial = _serial.then((_) async {
      _rescheduleQueued = false;
      final meds = _queuedMeds ?? const <Medicine>[];
      final lg = _queuedLogs ?? const <DoseLog>[];
      try {
        await _rescheduleNow(meds, lg);
      } catch (e) {
        dev.log('NotificationService Error: reschedule failed: $e');
      }
    });
    return _serial;
  }

  Future<void> _rescheduleNow(List<Medicine> medicines, List<DoseLog> logs) async {
    await _cancelScheduledExceptSnoozes();
    _launches.clear();

    final AppSettings settings = LocalStorageService().getSettings() ?? AppSettings();
    if (!settings.appNotificationsEnabled) {
      await cancelAll(); // includes pending snoozes
      await _native('clearAlarmLaunches');
      dev.log('NotificationService: Reminders are turned off in settings; no alarms scheduled.');
      return;
    }

    final now = tz.TZDateTime.now(tz.local);
    final today = DateTime(now.year, now.month, now.day);

    // Who is due at each slot on each day of the window.
    var horizon = scheduleHorizonDays;
    var days = _groupsByDay(medicines, today, horizon);
    final slots = <String>{for (final g in days) ...g.keys};
    final fitted = horizonFor(slots.length);
    if (fitted < horizon) {
      horizon = fitted;
      days = days.sublist(0, horizon + 1);
    }

    var scheduled = 0;
    for (final slot in slots) {
      final t = parseTimeOfDay(slot)!;
      List<Medicine> groupOn(int d) => days[d][slot] ?? const <Medicine>[];
      final repeatFrom = _repeatFrom(slot, days, today, horizon);

      int? repeatingFromDay;
      for (var d = 0; d <= horizon; d++) {
        final day = today.add(Duration(days: d));
        final group = groupOn(d);
        if (group.isEmpty) continue;

        final fireAt = tz.TZDateTime(tz.local, day.year, day.month, day.day, t.hour, t.minute);
        if (!fireAt.isAfter(now)) continue; // already passed
        if (d == 0 && group.every((m) => hasDoseLog(logs, m.id, slot, day))) {
          continue; // every dose in this slot was already taken/skipped today
        }

        if (d >= repeatFrom) {
          // From here the same medicines are due every day with no end in sight: one daily
          // repeating alarm covers this slot (its text lists exactly these medicines).
          repeatingFromDay = d;
          await _scheduleSlot(
            id: getTimeSlotNotificationId(slot),
            slot: slot,
            medicines: group,
            fireAt: fireAt,
            repeatDaily: true,
            lang: settings.language,
          );
          scheduled++;
          break;
        }

        // The medicines due here change before the end of the window (a course starts or
        // ends): a one-off alarm for this day, naming that day's medicines, so alarms stop
        // on a course's end date even if the app is never reopened.
        await _scheduleSlot(
          id: _dayNotificationId(slot, day),
          slot: slot,
          medicines: group,
          fireAt: fireAt,
          repeatDaily: false,
          lang: settings.language,
        );
        scheduled++;
      }
      if (repeatingFromDay == null) {
        dev.log('NotificationService: Slot $slot uses one-off alarms (fixed-course medicines).');
      }
    }
    dev.log('NotificationService: Rescheduled $scheduled alarms across ${slots.length} time slots ($horizon days ahead)');
    // "Notification only" chosen: the alarm screen never opens by itself.
    await _native('syncAlarmLaunches', settings.fullScreenAlarms ? List.of(_launches) : const []);
    await _scheduleRefillReminders(medicines, logs, settings);
  }

  List<Map<String, List<Medicine>>> _groupsByDay(List<Medicine> medicines, DateTime today, int horizon) => [
        for (var d = 0; d <= horizon; d++) groupMedicinesByTime(medicines, day: today.add(Duration(days: d))),
      ];

  /// The first day of the window from which [slot] has the same medicines every day to the
  /// end of the window, at least one of them with no end inside it; past the window when
  /// there is no such day (then only one-off alarms are used).
  int _repeatFrom(String slot, List<Map<String, List<Medicine>>> days, DateTime today, int horizon) {
    final last = days[horizon][slot] ?? const <Medicine>[];
    final end = today.add(Duration(days: horizon));
    if (!last.any((m) => m.endDate == null || dateOnly(m.endDate!).isAfter(end))) return horizon + 1;
    Set<String> ids(List<Medicine> g) => {for (final m in g) m.id};
    final want = ids(last);
    var from = horizon;
    while (from > 0) {
      final g = days[from - 1][slot] ?? const <Medicine>[];
      if (g.length != want.length || !ids(g).containsAll(want)) break;
      from--;
    }
    return from;
  }

  /// "Time to buy" reminders for medicines whose counted stock is running low.
  Future<void> _scheduleRefillReminders(List<Medicine> medicines, List<DoseLog> logs, AppSettings settings) async {
    final now = DateTime.now();
    var count = 0;
    for (final m in medicines) {
      final s = stockStatus(m, logs, now, alertDays: settings.refillAlertDays);
      if (s == null) continue;
      for (final at in refillReminderTimes(s, now, alertDays: settings.refillAlertDays)) {
        final text = refillNoticeText(m, s, at, settings.language);
        final key = '${at.year}${at.month.toString().padLeft(2, '0')}${at.day.toString().padLeft(2, '0')}';
        try {
          await _plugin.zonedSchedule(
            _stableId('refill|${m.id}|$key'),
            text.title,
            text.body,
            tz.TZDateTime(tz.local, at.year, at.month, at.day, at.hour, at.minute),
            NotificationDetails(
              android: AndroidNotificationDetails(
                refillChannelId,
                'Medicine stock',
                channelDescription: 'Reminders to buy a medicine before it runs out.',
                importance: Importance.high,
                priority: Priority.high,
                styleInformation: BigTextStyleInformation(text.body),
              ),
              iOS: const DarwinNotificationDetails(),
            ),
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
            uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
            payload: jsonEncode({'type': 'refill', 'medicineId': m.id}),
          );
          count++;
        } catch (e) {
          dev.log('NotificationService: could not schedule refill reminder for ${m.name}: $e');
        }
      }
    }
    if (count > 0) dev.log('NotificationService: Scheduled $count refill reminders');
  }

  Future<void> _scheduleSlot({
    required int id,
    required String slot,
    required List<Medicine> medicines,
    required tz.TZDateTime fireAt,
    required bool repeatDaily,
    required String lang,
    bool isSnooze = false,
  }) async {
    final medCount = medicines.length;
    final List<String> medSummaryList = medicines.map((m) => '${m.name} ${m.strength}'.trim()).toList();

    final String title;
    if (isSnooze) {
      title = lang == 'bn' ? 'ওষুধ খাওয়ার সময় (আবার মনে করানো হচ্ছে)' : 'Medicine reminder (snoozed)';
    } else {
      title = lang == 'bn'
          ? (medCount > 1 ? 'ওষুধ খাওয়ার সময় ($medCountটি ওষুধ)' : 'ওষুধ খাওয়ার সময় হয়েছে')
          : (medCount > 1 ? 'Time for your medicines ($medCount)' : 'Time for your medicine');
    }
    // A meal-time slot names itself: "Morning · after meal — Due now: Napa, Seclo".
    final slotTimes = (LocalStorageService().getSettings() ?? AppSettings()).slotTimes;
    final mealSlot = slotAtTime(slot, slotTimes);
    final prefix = mealSlot != null && medicines.any((m) => m.slots.contains(mealSlot.key))
        ? '${mealSlot.label(lang == 'bn')} — '
        : '';
    final String body = lang == 'bn'
        ? '$prefixএখন খাওয়ার সময়: ${medSummaryList.join(", ")}'
        : '${prefix}Due now: ${medSummaryList.join(", ")}';
    // One line per medicine for the expanded notification: "Napa 500mg — 1 tablet".
    final lines = [
      for (final m in medicines) '${'${m.name} ${m.strength}'.trim()} — ${doseLabel(m, lang)}',
    ];
    final summary = mealSlot != null && prefix.isNotEmpty ? mealSlot.label(lang == 'bn') : null;

    final String payload = jsonEncode({
      'scheduledTime': slot,
      'medicineId': medicines.first.id,
      'medicineIds': medicines.map((m) => m.id).toList(),
      if (isSnooze) 'isSnooze': true,
    });

    final details = _buildAlarmNotificationDetails(ticker: title, lines: lines, summary: summary);

    if (!isSnooze) {
      // Also opened by the app itself if the phone is in use then (AlarmLaunch.kt). A daily
      // alarm is listed for each day of the launch window.
      final until = tz.TZDateTime.now(tz.local).add(launchWindow);
      for (var at = fireAt; !at.isAfter(until); at = at.add(const Duration(days: 1))) {
        _launches.add({'id': _stableId('launch|$id|${at.year}-${at.month}-${at.day}'), 'at': at.millisecondsSinceEpoch, 'payload': payload});
        if (!repeatDaily) break;
      }
    }

    Future<void> schedule(AndroidScheduleMode mode) => _plugin.zonedSchedule(
          id,
          title,
          body,
          fireAt,
          details,
          androidScheduleMode: mode,
          uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
          matchDateTimeComponents: repeatDaily ? DateTimeComponents.time : null,
          payload: payload,
        );

    await _scheduleMostReliable(schedule, 'alarm $id for $slot');
  }

  /// Schedules with Android's alarm-clock type first: it is never delayed by deep sleep or
  /// battery saving ("exact while idle" alarms may fire only once per ~9 minutes per app in
  /// deep sleep, and some phones delay them further). Falls back to exact, then inexact.
  Future<void> _scheduleMostReliable(Future<void> Function(AndroidScheduleMode) schedule, String what) async {
    for (final mode in const [
      AndroidScheduleMode.alarmClock,
      AndroidScheduleMode.exactAllowWhileIdle,
      AndroidScheduleMode.inexactAllowWhileIdle,
    ]) {
      try {
        await schedule(mode);
        if (mode == AndroidScheduleMode.inexactAllowWhileIdle) exactAlarmsUnavailable = true;
        return;
      } catch (e) {
        dev.log('NotificationService: $what with $mode failed ($e); trying the next type.');
      }
    }
    dev.log('NotificationService Error: could not schedule $what.');
  }

  /// How far ahead the app tells Android when to open the alarm screen (rebuilt whenever the
  /// app is opened or a dose is recorded).
  static const launchWindow = Duration(days: 3);

  /// Dose times collected during a rebuild: {id, at (ms), payload}.
  final List<Map<String, Object>> _launches = [];

  /// Calls the Android side; does nothing elsewhere (tests, web, iOS).
  Future<void> _native(String method, [Object? args]) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _alarmChannel.invokeMethod(method, args);
    } catch (e) {
      dev.log('NotificationService: $method failed: $e');
    }
  }

  /// Set when the OS refused exact alarms; reminders may then arrive several minutes late.
  bool exactAlarmsUnavailable = false;

  /// Clears the alarms a rebuild re-creates (pending snoozes are kept).
  Future<void> _cancelScheduledExceptSnoozes() async {
    try {
      final pending = await _plugin.pendingNotificationRequests();
      for (final request in pending) {
        var isSnooze = false;
        final p = request.payload;
        if (p != null) {
          try {
            isSnooze = (jsonDecode(p) as Map<String, dynamic>)['isSnooze'] == true;
          } catch (_) {}
        }
        if (!isSnooze) await _plugin.cancel(request.id);
      }
    } catch (e) {
      // pendingNotificationRequests can fail on some OEM builds; fall back to a full reset.
      dev.log('NotificationService: pending lookup failed ($e); cancelling all.');
      await cancelAll();
    }
  }

  /// Cancel all scheduled alarms in the system
  Future<void> cancelAll() async {
    if (kIsWeb) return;
    await _native('clearAlarmLaunches');
    try {
      await _plugin.cancelAll();
      dev.log('NotificationService: Cancelled all scheduled notifications');
    } catch (e) {
      dev.log('NotificationService: cancelAll notice: $e');
    }
  }

  /// Clears every alarm when nobody is signed in: ones left behind by an earlier install
  /// (restored by Android's backup) would otherwise ring for a person with no account here.
  /// Queued with the rebuilds, and skipped if someone signed in meanwhile, so it can never
  /// wipe the alarms of a user whose medicines have just loaded.
  Future<void> clearWhenSignedOut(bool Function() stillSignedOut) {
    if (kIsWeb) return Future.value();
    _serial = _serial.then((_) async {
      if (!stillSignedOut()) return;
      _lastMeds = null; // a late dismissTimeSlot must not rebuild them
      _lastLogs = null;
      await cancelAll();
    });
    return _serial;
  }

  /// Cancel alarms that mention a specific medicine (used before a full reschedule).
  Future<void> cancelForMedicine(String medicineId) async {
    if (kIsWeb) return;
    try {
      final List<PendingNotificationRequest> pending = await _plugin.pendingNotificationRequests();
      for (final request in pending) {
        final payloadStr = request.payload;
        if (payloadStr == null) continue;
        try {
          final Map<String, dynamic> data = jsonDecode(payloadStr) as Map<String, dynamic>;
          final List<dynamic>? medIds = data['medicineIds'] as List<dynamic>?;
          if (data['medicineId'] == medicineId || (medIds != null && medIds.contains(medicineId))) {
            await _plugin.cancel(request.id);
          }
        } catch (_) {}
      }
    } catch (e) {
      dev.log('NotificationService Error: Failed to cancel for medicine $medicineId: $e');
    }
  }

  /// Removes the alarm notification currently showing for [timeStr] (and any pending snooze
  /// for it). Call this when the dose is taken, skipped or snoozed. Because the visible
  /// alarm and the repeating schedule share an ID on Android, this also clears the
  /// repeating schedule, so the alarms are rebuilt right after, in the same queue as every
  /// rebuild (run alongside one, it could clear tomorrow's alarm just re-created).
  Future<void> dismissTimeSlot(String timeStr) {
    if (kIsWeb) return Future.value();
    final now = DateTime.now();
    final ids = <int>{
      getTimeSlotNotificationId(timeStr),
      _dayNotificationId(timeStr, now),
      _dayNotificationId(timeStr, DateTime(now.year, now.month, now.day - 1)),
      _snoozeNotificationId(timeStr),
      _legacySlotId(timeStr),
    };
    _serial = _serial.then((_) async {
      for (final id in ids) {
        try {
          await _plugin.cancel(id);
        } catch (_) {}
      }
      await _native('removeAlarmLaunch', _snoozeNotificationId(timeStr));
      final meds = _lastMeds;
      if (meds == null) return;
      try {
        await _rescheduleNow(meds, _lastLogs ?? const []);
      } catch (e) {
        dev.log('NotificationService Error: rebuild after dismiss failed: $e');
      }
    });
    return _serial;
  }

  /// After a dose is recorded outside the alarm screen (Home, a medicine's page): clears the
  /// alarm still showing for [timeStr] once every medicine due then is taken or skipped.
  /// Left showing, tapping it opened an alarm with nothing left to take.
  Future<void> dismissIfHandled(String timeStr) {
    final meds = _lastMeds, logs = _lastLogs ?? const <DoseLog>[];
    if (kIsWeb || meds == null) return Future.value();
    final due = dueDayFor(timeStr, DateTime.now());
    final group = groupMedicinesByTime(meds, day: due)[_slotKey(timeStr)] ?? const <Medicine>[];
    if (!group.every((m) => hasDoseLog(logs, m.id, timeStr, due))) return Future.value();
    return dismissTimeSlot(timeStr);
  }

  /// Compatibility alias.
  Future<void> cancelForTimeSlot(String timeStr) => dismissTimeSlot(timeStr);

  /// Compatibility wrapper for cancelSpecificNotification
  Future<void> cancelSpecificNotification(String medicineId, String timeStr) async {
    if (kIsWeb) return;
    await dismissTimeSlot(timeStr);
    await _plugin.cancel(getNotificationId(medicineId, timeStr));
  }

  /// Schedules a one-off "snoozed" alarm for a whole time slot in [minutes].
  /// Uses its own ID, so the daily alarm for this slot is never replaced.
  Future<void> scheduleSnoozeForTimeGroup(String scheduledTime, List<Medicine> medicines, int minutes) async {
    if (kIsWeb || medicines.isEmpty) return;
    final slot = _slotKey(scheduledTime);
    final settings = LocalStorageService().getSettings() ?? AppSettings();
    await _scheduleSlot(
      id: _snoozeNotificationId(slot),
      slot: slot,
      medicines: medicines,
      fireAt: tz.TZDateTime.now(tz.local).add(Duration(minutes: minutes)),
      repeatDaily: false,
      lang: settings.language,
      isSnooze: true,
    );
    if (settings.fullScreenAlarms) {
      await _native('addAlarmLaunch', {
        'id': _snoozeNotificationId(slot),
        'at': tz.TZDateTime.now(tz.local).add(Duration(minutes: minutes)).millisecondsSinceEpoch,
        'payload': jsonEncode({
          'scheduledTime': slot,
          'medicineId': medicines.first.id,
          'medicineIds': medicines.map((m) => m.id).toList(),
          'isSnooze': true,
        }),
      });
    }
    dev.log('NotificationService: Snooze set for $slot in $minutes minutes');
  }

  /// Compatibility wrapper for scheduleSnooze
  Future<void> scheduleSnooze(Medicine medicine, String timeStr, int minutes) async {
    await scheduleSnoozeForTimeGroup(timeStr, [medicine], minutes);
  }

  /// A family reminder that arrived while the app is open (shown on the family channel,
  /// never as an alarm). Tapping it opens Home, where the reminder is listed.
  Future<void> showFamilyReminder(String title, String body) async {
    if (kIsWeb) return;
    try {
      await _plugin.show(
        _stableId('family|${DateTime.now().millisecondsSinceEpoch}'),
        title,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            familyChannelId,
            'Family reminders',
            channelDescription: 'Reminders sent by family members who help you with your medicines.',
            importance: Importance.high,
            priority: Priority.high,
            styleInformation: BigTextStyleInformation(body),
          ),
          iOS: const DarwinNotificationDetails(),
        ),
        payload: jsonEncode({'type': 'family_reminder'}),
      );
    } catch (e) {
      dev.log('NotificationService: could not show family reminder: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Foreground monitoring
  // ---------------------------------------------------------------------------

  /// While the app is open, opens the reminder screen as soon as a dose time arrives,
  /// without waiting for the user to tap the notification.
  Timer? _foregroundMonitoringTimer;
  List<Medicine> _monitoredMedicines = [];
  List<DoseLog> _monitoredLogs = [];
  String? _lastTriggeredForegroundMinute;

  void startForegroundAlarmMonitoring(List<Medicine> medicines, {List<DoseLog> logs = const []}) {
    if (kIsWeb) return;
    _monitoredMedicines = medicines;
    _monitoredLogs = logs;
    _foregroundMonitoringTimer ??= Timer.periodic(const Duration(seconds: 5), (_) {
      _checkForegroundDueMedicines();
    });
  }

  void stopForegroundAlarmMonitoring() {
    _foregroundMonitoringTimer?.cancel();
    _foregroundMonitoringTimer = null;
  }

  void _checkForegroundDueMedicines() {
    if (_monitoredMedicines.isEmpty) return;
    final settings = LocalStorageService().getSettings() ?? AppSettings();
    // "Notification only" was chosen: no alarm screen pops up, the notification is enough.
    if (!settings.appNotificationsEnabled || !settings.fullScreenAlarms) return;

    final now = DateTime.now();
    final currentMinuteKey = '${now.year}-${now.month}-${now.day} ${now.hour}:${now.minute}';
    if (_lastTriggeredForegroundMinute == currentMinuteKey) return;

    final grouped = groupMedicinesByTime(_monitoredMedicines, day: now);
    for (final entry in grouped.entries) {
      final t = parseTimeOfDay(entry.key);
      if (t == null || t.hour != now.hour || t.minute != now.minute) continue;
      final pending = entry.value.where((m) => !hasDoseLog(_monitoredLogs, m.id, entry.key, now)).toList();
      if (pending.isEmpty) continue;
      _lastTriggeredForegroundMinute = currentMinuteKey;
      selectNotificationPayload.add(jsonEncode({
        'scheduledTime': entry.key,
        'medicineId': pending.first.id,
        'medicineIds': pending.map((m) => m.id).toList(),
      }));
      break;
    }
  }
}

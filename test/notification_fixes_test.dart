// The alarm rebuild and dose dates: late-night doses filed under the day they were due, the
// snoozes kept through rebuilds, a month of alarms for courses, and alarm text that
// names the medicines actually due that day.
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osudsheba/core/models/mock_models.dart';
import 'package:osudsheba/core/services/local_storage_service.dart';
import 'package:osudsheba/core/services/mock_data_service.dart';
import 'package:osudsheba/core/services/notification_service.dart';
import 'package:osudsheba/core/utils/schedule_utils.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

Medicine med(String id, String name, String time, {DateTime? end}) => Medicine(
      id: id,
      name: name,
      strength: '',
      form: MedicineForm.tablet,
      dose: '1 Tablet',
      times: [time],
      mealRelation: 'After Meal',
      instruction: '',
      createdAt: DateTime(2026, 1, 1),
      endDate: end,
    );

/// Calls the alarm rebuild made to the notification plugin.
final scheduled = <Map<dynamic, dynamic>>[];
final cancelled = <int>[];
var pending = <Map<String, Object?>>[];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    tz.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Dhaka'));
  });
  setUp(() {
    scheduled.clear();
    cancelled.clear();
    pending = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dexterous.com/flutter/local_notifications'),
      (call) async {
        switch (call.method) {
          case 'zonedSchedule':
            scheduled.add(call.arguments as Map);
          case 'cancel':
            cancelled.add((call.arguments as Map)['id'] as int);
          case 'pendingNotificationRequests':
            return pending;
        }
        return null;
      },
    );
  });

  group('the day a dose was due', () {
    test('an 11 PM dose taken at 12:10 AM belongs to the day before', () {
      expect(dueDayFor('11:00 PM', DateTime(2026, 12, 2, 0, 10)), DateTime(2026, 12, 1));
      expect(dueDayFor('08:00 AM', DateTime(2026, 12, 2, 7, 50)), DateTime(2026, 12, 2), reason: 'taken a little early');
      expect(dueDayFor('02:00 PM', DateTime(2026, 12, 2, 18, 0)), DateTime(2026, 12, 2), reason: 'taken late, same day');
      expect(dueDayFor('12:00 AM', DateTime(2026, 12, 2, 23, 0)), DateTime(2026, 12, 2));
    });

    test("taking last night's dose after midnight leaves tonight's dose open", () {
      final logs = DoseLogsNotifier(LocalStorageService(), [], null);
      logs.addLog(DoseLog(
        id: 'x',
        medicineId: 'm',
        medicineName: 'Napa',
        scheduledTime: '11:00 PM',
        status: 'taken',
        actualTime: DateTime(2026, 12, 2, 0, 10),
      ));
      expect(logs.state.single.scheduledDate, '2026-12-01');
      expect(hasDoseLog(logs.state, 'm', '11:00 PM', DateTime(2026, 12, 1)), isTrue);
      expect(hasDoseLog(logs.state, 'm', '11:00 PM', DateTime(2026, 12, 2)), isFalse,
          reason: "tonight's alarm must still ring");
      final missed = findMissedDoses(
        medicines: [med('m', 'Napa', '11:00 PM')],
        logs: logs.state,
        now: DateTime(2026, 12, 2, 0, 30),
      );
      expect(missed, isEmpty, reason: 'the late dose was taken: no false missed alert to family');
    });

    test('a log saved before due dates existed still counts for the day it was taken', () {
      final old = DoseLog(
        id: 'o',
        medicineId: 'm',
        medicineName: 'Napa',
        scheduledTime: '08:00 AM',
        status: 'taken',
        actualTime: DateTime(2026, 12, 2, 8, 5),
      );
      expect(hasDoseLog([old], 'm', '08:00 AM', DateTime(2026, 12, 2)), isTrue);
    });
  });

  group('alarm rebuild', () {
    test('keeps pending snoozes, clears the rest', () async {
      pending = [
        {'id': 7, 'title': 'snooze', 'body': '', 'payload': jsonEncode({'isSnooze': true})},
        {'id': 42, 'title': 'daily', 'body': '', 'payload': jsonEncode({'scheduledTime': '08:00 AM'})},
      ];
      await NotificationService.instance.rescheduleAll([]);
      expect(cancelled, [42]);
    });

    test('a course gets a month of alarms, not 10 days', () async {
      final today = DateTime.now();
      final end = DateTime(today.year, today.month, today.day + 25);
      await NotificationService.instance.rescheduleAll([med('c', 'Amoxicillin', '11:59 PM', end: end)]);
      final alarms = scheduled.where((a) => (a['title'] as String).contains('medicine')).toList();
      expect(alarms.length, greaterThanOrEqualTo(25));
      expect(alarms.every((a) => a['matchDateTimeComponents'] == null), isTrue, reason: 'one-offs: they stop on the end date');
    });

    test('a course and a daily medicine at one time: each alarm names what is due that day', () async {
      final today = DateTime.now();
      final end = DateTime(today.year, today.month, today.day + 3);
      await NotificationService.instance.rescheduleAll([
        med('a', 'Napa', '11:59 PM'),
        med('b', 'Amoxicillin', '11:59 PM', end: end),
      ]);
      final oneOffs = scheduled.where((a) => a['matchDateTimeComponents'] == null).toList();
      final daily = scheduled.where((a) => a['matchDateTimeComponents'] != null).toList();
      expect(oneOffs, isNotEmpty);
      expect(oneOffs.every((a) => (a['body'] as String).contains('Amoxicillin')), isTrue);
      expect(daily, hasLength(1));
      expect(daily.single['body'], contains('Napa'));
      expect(daily.single['body'], isNot(contains('Amoxicillin')), reason: 'the course has ended by then');
    });

    test('many times a day: the window shrinks to stay under the phone alarm limit', () {
      expect(NotificationService.horizonFor(5), 30);
      expect(NotificationService.horizonFor(20), 14);
      expect(NotificationService.horizonFor(60), 7);
    });
  });

  group('clearing the alarm after Taken on Home', () {
    DoseLog taken(String id, String slot) => DoseLog(
          id: 'l$id',
          medicineId: id,
          medicineName: id,
          scheduledTime: slot,
          status: 'taken',
          actualTime: DateTime.now(),
        );

    test('only once every medicine at that time is dealt with, and the daily alarm is put back', () async {
      const slot = '11:59 PM';
      final meds = [med('a', 'Napa', slot), med('b', 'Seclo', slot)];
      await NotificationService.instance.rescheduleAll(meds);
      await NotificationService.instance.rescheduleAll(meds, logs: [taken('a', slot)]);
      cancelled.clear();
      scheduled.clear();
      await NotificationService.instance.dismissIfHandled(slot);
      expect(cancelled, isEmpty, reason: 'Seclo is still due: keep the alarm showing');

      await NotificationService.instance.rescheduleAll(meds, logs: [taken('a', slot), taken('b', slot)]);
      cancelled.clear();
      scheduled.clear();
      await NotificationService.instance.dismissIfHandled(slot);
      expect(cancelled, contains(NotificationService.instance.getTimeSlotNotificationId(slot)));
      expect(scheduled.where((a) => a['id'] == NotificationService.instance.getTimeSlotNotificationId(slot)), hasLength(1),
          reason: 'the daily alarm is rebuilt after clearing');
    });
  });

  group('opening the alarm while the phone is in use', () {
    test('every rebuild sends Android the dose times of the next 3 days, with the alarm payload', () async {
      final sent = <List<dynamic>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.medisathi.bd.osudsheba/alarm'),
        (call) async {
          if (call.method == 'syncAlarmLaunches') sent.add(call.arguments as List<dynamic>);
          return null;
        },
      );
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('com.medisathi.bd.osudsheba/alarm'), null));

      await NotificationService.instance.rescheduleAll([med('a', 'Napa', '11:59 PM')]);
      final launches = sent.last.cast<Map<dynamic, dynamic>>();
      expect(launches.length, inInclusiveRange(2, 3), reason: 'one daily alarm, listed for each of the next 3 days');
      expect(launches.map((l) => l['id']).toSet(), hasLength(launches.length), reason: 'each has its own id');
      final payload = jsonDecode(launches.first['payload'] as String) as Map<String, dynamic>;
      expect(payload['scheduledTime'], '11:59 PM');
      expect(payload['medicineIds'], ['a']);
      final daily = scheduled.firstWhere((a) => a['matchDateTimeComponents'] != null);
      expect(launches.first['payload'], daily['payload'], reason: 'opens exactly as tapping the notification would');
    });
  });
}

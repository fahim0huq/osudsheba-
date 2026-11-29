// Demo medicines and a week of doses for website screenshots. Invented: no real patient.
import 'package:flutter/material.dart';
import 'package:osudsheba/core/models/mock_models.dart';

/// Today (the report counts back from the real date), in the morning: the 8:30 dose is due.
final demoToday = DateUtils.dateOnly(DateTime.now());
final demoNow = demoToday.add(const Duration(hours: 8, minutes: 40));

List<Medicine> demoMedicines(bool bn) {
  Medicine med(String id, String name, String strength, MedicineForm form, String dose, List<String> slots,
          List<String> times, String meal) =>
      Medicine(
        id: id,
        name: name,
        strength: strength,
        form: form,
        dose: dose,
        times: times,
        slots: slots,
        mealRelation: meal,
        instruction: id == 'm1' ? (bn ? 'এক গ্লাস পানির সাথে খাবেন' : 'Take with a full glass of water') : '',
        startDate: demoToday.subtract(const Duration(days: 20)),
        createdAt: demoToday.subtract(const Duration(days: 20)),
      );
  return [
    med('m1', 'Napa Extend', '665 mg', MedicineForm.tablet, '1 Tablet', ['morning_after', 'night_after'],
        ['08:30 AM', '09:30 PM'], 'After Meal'),
    med('m2', 'Seclo', '20 mg', MedicineForm.capsule, '1 Capsule', ['morning_before', 'night_before'],
        ['07:30 AM', '08:30 PM'], 'Before Meal'),
    med('m3', 'Amdocal', '5 mg', MedicineForm.tablet, '1 Tablet', ['morning_after'], ['08:30 AM'], 'After Meal'),
    med('m4', 'Comet', '500 mg', MedicineForm.tablet, '1 Tablet', ['noon_after'], ['02:00 PM'], 'After Meal'),
  ];
}

/// The last six days: almost every dose taken, two missed. Today: the 7:30 capsule taken.
List<DoseLog> demoLogs() {
  const plan = {
    'm1': ['08:30 AM', '09:30 PM'],
    'm2': ['07:30 AM', '08:30 PM'],
    'm3': ['08:30 AM'],
    'm4': ['02:00 PM'],
  };
  final logs = <DoseLog>[];
  for (var d = 6; d >= 1; d--) {
    final day = demoToday.subtract(Duration(days: d));
    plan.forEach((id, times) {
      for (final t in times) {
        final missed = (d == 4 && t == '02:00 PM') || (d == 2 && t == '09:30 PM');
        logs.add(DoseLog(
          id: 'l$id$d$t',
          medicineId: id,
          medicineName: id,
          scheduledTime: t,
          scheduledDate: dateKey(day),
          actualTime: missed ? null : day.add(const Duration(hours: 9)),
          status: missed ? 'missed' : 'taken',
        ));
      }
    });
  }
  logs.add(DoseLog(
    id: 'today-m2',
    medicineId: 'm2',
    medicineName: 'm2',
    scheduledTime: '07:30 AM',
    scheduledDate: dateKey(demoToday),
    actualTime: demoToday.add(const Duration(hours: 7, minutes: 35)),
    status: 'taken',
  ));
  return logs;
}

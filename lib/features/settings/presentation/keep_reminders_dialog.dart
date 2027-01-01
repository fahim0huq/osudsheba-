import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/services/mock_data_service.dart';
import '../../../core/services/notification_service.dart';
import '../../../shared/widgets/confirm_dialog.dart';

/// After unsubscribing: asks whether the medicine alarms should keep ringing.
///
/// Closing the dialog without choosing keeps them, so nobody misses a dose by accident.
/// Stopping uses the same switch as Reminder settings, where they can be turned on again.
/// Nothing is asked when there is nothing to stop.
Future<void> askToKeepReminders(BuildContext context, WidgetRef ref) async {
  final settings = ref.read(appSettingsProvider);
  if (!settings.appNotificationsEnabled || ref.read(medicinesProvider).isEmpty) return;
  // Read now: the screen behind the dialog may be gone when it closes.
  final settingsNotifier = ref.read(appSettingsProvider.notifier);
  final medicines = ref.read(medicinesProvider);
  final logs = ref.read(doseLogsProvider);
  final bn = settings.language == 'bn';
  final stop = await showConfirmDialog(
    context,
    title: bn ? 'ওষুধের রিমাইন্ডার চালু রাখবেন?' : 'Keep my medicine reminders?',
    message: bn
        ? 'সাবস্ক্রিপশন ছাড়াও আপনার ওষুধের অ্যালার্ম বাজতে পারে। বন্ধ করলে এই ফোনে আর বাজবে না। সেটিংসের "রিমাইন্ডার ও অ্যালার্ম" থেকে আবার চালু করা যাবে।'
        : 'Your medicine alarms can keep ringing without a subscription. If you stop them, they will not ring on this phone. You can turn them on again in Settings, under "Reminders & alarms".',
    cancelLabel: bn ? 'চালু রাখুন' : 'Keep',
    confirmLabel: bn ? 'বন্ধ করুন' : 'Stop',
    icon: Icons.alarm_rounded,
  );
  if (!stop) return;
  settingsNotifier.updateToggles(appNotifications: false);
  await NotificationService.instance.rescheduleAll(medicines, logs: logs);
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/services/mock_data_service.dart';
import '../../../core/services/notification_service.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import 'widgets/meal_times_card.dart';
import 'widgets/refill_days_card.dart';
import 'widgets/reminder_style_card.dart';

/// Reminder settings.
///
/// Only settings that actually do something are shown. The previous screens also offered
/// "SMS reminders", "Daily summary SMS", "Missed-dose SMS to family" and a ringtone picker;
/// none of these were implemented (no SMS is ever sent and the tone was never used), so
/// they gave users and caregivers false reassurance and have been removed.
class ReminderSettingsScreen extends ConsumerStatefulWidget {
  const ReminderSettingsScreen({super.key});

  @override
  ConsumerState<ReminderSettingsScreen> createState() => _ReminderSettingsScreenState();
}

class _ReminderSettingsScreenState extends ConsumerState<ReminderSettingsScreen> {
  Future<void> _toggleReminders(bool value, String lang) async {
    if (!value) {
      final confirmed = await showConfirmDialog(
        context,
        title: lang == 'bn' ? 'অ্যালার্ম বন্ধ করবেন?' : 'Turn off medicine alarms?',
        message: lang == 'bn'
            ? 'বন্ধ করলে এই ফোনে কোনো ওষুধের অ্যালার্ম বাজবে না। আপনি কি নিশ্চিত?'
            : 'If you turn this off, NO medicine alarms will ring on this phone. Are you sure?',
        confirmLabel: lang == 'bn' ? 'হ্যাঁ, বন্ধ করুন' : 'Yes, turn off alarms',
        cancelLabel: lang == 'bn' ? 'না, চালু রাখুন' : 'No, keep alarms on',
        icon: Icons.notifications_off_rounded,
      );
      if (!confirmed) return;
    }
    ref.read(appSettingsProvider.notifier).updateToggles(appNotifications: value);
    // Apply immediately: previously the switch was saved but alarms kept (or never
    // started) ringing until the medicine list happened to change.
    await NotificationService.instance.rescheduleAll(ref.read(medicinesProvider), logs: ref.read(doseLogsProvider));
    if (value) {
      await NotificationService.instance.requestPermissions();
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          value
              ? (lang == 'bn' ? 'ওষুধের অ্যালার্ম চালু করা হয়েছে' : 'Medicine alarms are on')
              : (lang == 'bn' ? 'ওষুধের অ্যালার্ম বন্ধ করা হয়েছে' : 'Medicine alarms are off'),
        ),
        backgroundColor: value ? AppColors.success : AppColors.error,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    final lang = settings.language;
    final remindersOn = settings.appNotificationsEnabled;

    return Scaffold(
      appBar: AppBar(title: Text(lang == 'bn' ? 'রিমাইন্ডার ও অ্যালার্ম' : 'Reminders & alarms')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 16.0),
          children: [
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20.0),
                border: Border.all(color: remindersOn ? AppColors.border : AppColors.error, width: remindersOn ? 1 : 2),
              ),
              child: SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                title: Text(
                  lang == 'bn' ? 'ওষুধের অ্যালার্ম' : 'Medicine alarms',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18.0, color: AppColors.textPrimary),
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4.0),
                  child: Text(
                    remindersOn
                        ? (lang == 'bn'
                              ? 'চালু — প্রতিটি ডোজের সময় ফোনে অ্যালার্ম বাজবে'
                              : 'On — your phone rings at each dose time')
                        : (lang == 'bn' ? 'বন্ধ — কোনো অ্যালার্ম বাজবে না' : 'Off — no alarms will ring'),
                    style: TextStyle(
                      fontSize: 16.0,
                      color: remindersOn ? AppColors.textSecondary : AppColors.error,
                      fontWeight: remindersOn ? FontWeight.normal : FontWeight.bold,
                    ),
                  ),
                ),
                value: remindersOn,
                onChanged: (v) => _toggleReminders(v, lang),
              ),
            ),
            const SizedBox(height: 12.0),
            if (remindersOn) ...[
              const MealTimesCard(),
              const SizedBox(height: 12.0),
              const ReminderStyleCard(),
              const SizedBox(height: 12.0),
              const RefillDaysCard(),
              const SizedBox(height: 12.0),
            ],
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20.0),
                border: Border.all(color: AppColors.border),
              ),
              child: SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                title: Text(
                  lang == 'bn' ? 'মিস হওয়া ডোজ দেখান' : 'Show missed doses',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18.0, color: AppColors.textPrimary),
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4.0),
                  child: Text(
                    lang == 'bn'
                        ? 'এই ফোনের "পরিবার" অংশে মিস হওয়া ডোজের সতর্কতা দেখাবে। (পরিবারের অন্য ফোনে বার্তা যায় না।)'
                        : 'Lists missed-dose alerts in the Family tab on this phone. (Nothing is sent to other phones.)',
                    style: const TextStyle(fontSize: 16.0, color: AppColors.textSecondary),
                  ),
                ),
                value: settings.caregiverAlertsEnabled,
                onChanged: (v) => ref.read(appSettingsProvider.notifier).updateToggles(caregiverAlerts: v),
              ),
            ),
            const SizedBox(height: 24.0),
            Container(
              padding: const EdgeInsets.all(18.0),
              decoration: BoxDecoration(
                color: AppColors.primaryLight,
                borderRadius: BorderRadius.circular(20.0),
                border: Border.all(color: AppColors.primary.withValues(alpha: 0.3)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    lang == 'bn' ? 'অ্যালার্মের জন্য ফোনের সেটিংস' : 'Phone settings for alarms',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18.0, color: AppColors.primaryDark),
                  ),
                  const SizedBox(height: 8.0),
                  Text(
                    lang == 'bn'
                        ? 'অ্যালার্ম ঠিক সময়ে, পুরো স্ক্রিনে এবং ফোন ব্যবহারের সময়ও খুলতে ফোনের কিছু সেটিং চালু থাকা দরকার। নতুন ফোনে একবার দেখে নিন।'
                        : 'A few phone settings let alarms ring on time, full screen, and open even while you use the phone. Check them once on every new phone.',
                    style: const TextStyle(fontSize: 16.0, color: AppColors.textPrimary, height: 1.4),
                  ),
                  const SizedBox(height: 14.0),
                  // The checklist of phone settings the alarms use (also "Appear on top", which
                  // lets the alarm open while the phone is in use).
                  ElevatedButton.icon(
                    onPressed: () => context.push('/alarm-setup'),
                    icon: const Icon(Icons.tune_rounded, size: 24),
                    label: Text(lang == 'bn' ? 'সেটিংস দেখুন' : 'Check the settings'),
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size(double.infinity, 56),
                      textStyle: Theme.of(
                        context,
                      ).textTheme.labelLarge!.copyWith(fontSize: 16.0, fontWeight: FontWeight.bold),
                    ),
                  ),
                  if (NotificationService.instance.exactAlarmsUnavailable) ...[
                    const SizedBox(height: 12.0),
                    Text(
                      lang == 'bn'
                          ? 'এই ফোন সঠিক সময়ের অ্যালার্মের অনুমতি দেয়নি, তাই অ্যালার্ম কয়েক মিনিট দেরিতে বাজতে পারে। ফোনের সেটিংসে "Alarms & reminders" অনুমতি চালু করুন।'
                          : 'This phone has not allowed exact alarms, so reminders may ring a few minutes late. Turn on "Alarms & reminders" for OsudSheba in the phone settings.',
                      style: const TextStyle(fontSize: 15.0, color: AppColors.error, fontWeight: FontWeight.w600),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16.0),
            Text(
              lang == 'bn'
                  ? 'অ্যালার্ম ঠিকমতো বাজাতে: ফোনের সাউন্ড চালু রাখুন, এবং ব্যাটারি সেটিংসে OsudSheba-কে "Unrestricted" বা "No restrictions" দিন।'
                  : 'For reliable alarms: keep the phone sound on, and set OsudSheba to "Unrestricted" / "No restrictions" in the phone\'s battery settings.',
              style: const TextStyle(fontSize: 15.0, color: AppColors.textSecondary, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }
}

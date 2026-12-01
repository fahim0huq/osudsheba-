import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/services/alarm_permissions.dart';
import '../../../../core/services/mock_data_service.dart';

/// The phone settings the alarms need, each with a big "Turn on" button. Re-checks when the
/// person comes back from the phone's settings page.
class AlarmPermissionChecklist extends ConsumerStatefulWidget {
  const AlarmPermissionChecklist({super.key});

  @override
  ConsumerState<AlarmPermissionChecklist> createState() => _AlarmPermissionChecklistState();
}

class _AlarmPermissionChecklistState extends ConsumerState<AlarmPermissionChecklist> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) ref.invalidate(alarmPermissionsProvider);
  }

  static (String, String) _text(AlarmPermission p, bool bn) => switch (p) {
        AlarmPermission.notifications => bn
            ? ('নোটিফিকেশন', 'না থাকলে কোনো রিমাইন্ডার দেখা যাবে না')
            : ('Notifications', 'Without them, no reminder can show'),
        AlarmPermission.exactAlarms => bn
            ? ('ঠিক সময়ে অ্যালার্ম', 'না থাকলে অ্যালার্ম দেরিতে বাজতে পারে')
            : ('Alarms on time', 'Without it, alarms can ring late'),
        AlarmPermission.fullScreen => bn
            ? ('পুরো স্ক্রিনে অ্যালার্ম', 'লক স্ক্রিনেও বড় করে দেখাবে')
            : ('Full-screen alarm', 'Shows big, even on the lock screen'),
        AlarmPermission.overlay => bn
            ? ('অন্য অ্যাপের উপরে দেখানো (প্রস্তাবিত)', 'ফোন ব্যবহারের সময়ও অ্যালার্ম নিজে থেকে পুরো স্ক্রিনে খুলবে')
            : ('Appear on top (recommended)', 'The alarm opens full screen by itself even while you use the phone'),
        AlarmPermission.battery => bn
            ? ('ব্যাটারি: Unrestricted (প্রস্তাবিত)', '"Battery" খুলে "Unrestricted" বেছে নিন, যাতে ফোন অ্যালার্ম বন্ধ না করে')
            : ('Battery: Unrestricted (recommended)', 'Open "Battery" and choose "Unrestricted" so the phone never stops alarms'),
      };

  @override
  Widget build(BuildContext context) {
    final bn = ref.watch(appSettingsProvider).language == 'bn';
    final status = ref.watch(alarmPermissionsProvider).valueOrNull ?? AlarmPermissionStatus.unknown;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final p in AlarmPermission.values) ...[
        _row(p, status.isAllowed(p), bn),
        const SizedBox(height: 10),
      ],
      const SizedBox(height: 4),
      if (status.alarmsWillWork)
        Row(children: [
          const Icon(Icons.check_circle_rounded, color: AppColors.success, size: 26),
          const SizedBox(width: 8),
          Expanded(
            child: Text(bn ? 'সব ঠিক আছে! অ্যালার্ম সময়মতো বাজবে।' : 'All set! Alarms will ring on time.',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.success)),
          ),
        ]),
    ]);
  }

  Widget _row(AlarmPermission p, bool ok, bool bn) {
    final (title, why) = _text(p, bn);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      decoration: BoxDecoration(
        color: ok ? AppColors.primaryLight : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ok ? AppColors.softGreen : AppColors.border),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
            color: ok ? AppColors.success : (p.required ? AppColors.error : AppColors.warning), size: 28),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.textPrimary)),
            const SizedBox(height: 2),
            Text(why, style: const TextStyle(fontSize: 13.5, height: 1.3, color: AppColors.textSecondary)),
            // Under the text, not beside it: fits large text and is easy to hit.
            if (!ok) ...[
              const SizedBox(height: 10),
              FilledButton(
                onPressed: () async {
                  await ref.read(alarmPermissionsServiceProvider).fix(p);
                  ref.invalidate(alarmPermissionsProvider);
                },
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  minimumSize: const Size(140, 46),
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                ),
                child: Text(bn ? 'চালু করুন' : 'Turn on', style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          ]),
        ),
      ]),
    );
  }
}

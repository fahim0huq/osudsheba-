import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/services/alarm_permissions.dart';
import '../../../../core/services/mock_data_service.dart';
import '../../../../shared/widgets/fit_widgets.dart';

/// Home: shown only when a setting the alarms need is off (notifications, exact alarms or
/// full-screen), so a patient never thinks reminders are set when they cannot ring.
/// Re-checked each time the app comes back to the front.
class AlarmWarningBanner extends ConsumerStatefulWidget {
  const AlarmWarningBanner({super.key});

  @override
  ConsumerState<AlarmWarningBanner> createState() => _AlarmWarningBannerState();
}

class _AlarmWarningBannerState extends ConsumerState<AlarmWarningBanner> with WidgetsBindingObserver {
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

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(alarmPermissionsProvider).valueOrNull;
    if (status == null || status.alarmsWillWork) return const SizedBox.shrink();
    final bn = ref.watch(appSettingsProvider).language == 'bn';
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: const Color(0xFFFEF2F2),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: AppColors.error),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
          child: TextWithAction(
            leading: const Icon(Icons.notifications_off_rounded, color: AppColors.error, size: 26),
            text: Text(
              bn ? 'অ্যালার্ম বাজবে না: ফোনের একটি সেটিং বন্ধ আছে।' : 'Alarms may not ring: a phone setting is off.',
              style: const TextStyle(
                fontSize: 15,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            action: FilledButton(
              onPressed: () => context.push('/alarm-setup'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.error,
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              child: Text(bn ? 'ঠিক করুন' : 'Fix', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
            ),
          ),
        ),
      ),
    );
  }
}

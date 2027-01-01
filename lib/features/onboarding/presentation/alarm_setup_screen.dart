import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/services/mock_data_service.dart';
import 'widgets/alarm_permission_checklist.dart';
import '../../../shared/widgets/fit_widgets.dart';

/// Opened from the Home warning when an alarm setting is off: a checklist of the phone
/// settings the alarms need, each with a button that opens it.
class AlarmSetupScreen extends ConsumerWidget {
  const AlarmSetupScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bn = ref.watch(appSettingsProvider).language == 'bn';
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: ShrinkToFit(child: Text(bn ? 'অ্যালার্ম ঠিক করুন' : 'Fix the alarms')),
        backgroundColor: Colors.transparent,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          children: [
            Text(
              bn
                  ? 'নিচের সেটিংগুলো চালু থাকলে তবেই অ্যালার্ম সময়মতো বাজবে। "চালু করুন" চাপুন, তারপর এখানে ফিরে আসুন।'
                  : 'Alarms ring on time only if these settings are on. Tap "Turn on", then come back here.',
              style: const TextStyle(fontSize: 17, height: 1.45, color: AppColors.textPrimary),
            ),
            const SizedBox(height: 18),
            const AlarmPermissionChecklist(),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/services/mock_data_service.dart';
import '../../../../core/services/update_check_service.dart';
import '../../../../core/utils/time_label.dart';

/// Home: "A new version is available" when the server has a newer build. Update opens the
/// website's download page; Later hides it until the next app start (unless required).
class UpdateBanner extends ConsumerWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    AppUpdate? update;
    try {
      update = ref.watch(appUpdateProvider).valueOrNull;
    } catch (_) {
      update = null;
    }
    if (update == null) return const SizedBox.shrink();
    if (!update.required && ref.watch(dismissedUpdateProvider) == update.latestBuild) return const SizedBox.shrink();

    final lang = ref.watch(appSettingsProvider).language;
    final bn = lang == 'bn';
    final version = bn ? localDigits(update.latestVersion, lang) : update.latestVersion;
    final notes = bn ? update.notesBn : update.notesEn;
    final latest = update;

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: const Color(0xFFEFF6FF),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: Color(0xFF93C5FD)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.system_update_rounded, color: Color(0xFF1D4ED8), size: 26),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  bn ? 'নতুন সংস্করণ $version এসেছে' : 'Version $version is available',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF1E3A8A)),
                ),
              ),
              if (!latest.required)
                IconButton(
                  tooltip: bn ? 'পরে' : 'Later',
                  icon: const Icon(Icons.close_rounded, color: AppColors.textSecondary),
                  onPressed: () => ref.read(dismissedUpdateProvider.notifier).state = latest.latestBuild,
                ),
            ]),
            if (notes.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 36, right: 8),
                child: Text(notes, style: const TextStyle(fontSize: 14, height: 1.3, color: AppColors.textSecondary)),
              ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(left: 36, right: 6),
              child: FilledButton.icon(
                onPressed: () => launchUrl(Uri.parse(latest.downloadUrl), mode: LaunchMode.externalApplication),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF1D4ED8),
                  minimumSize: const Size.fromHeight(46),
                ),
                icon: const Icon(Icons.download_rounded),
                label: Text(bn ? 'আপডেট করুন' : 'Update', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

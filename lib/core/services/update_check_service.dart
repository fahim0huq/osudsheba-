import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'subscription_service.dart';

/// A newer app release than the one installed.
///
/// The APK comes from the website, so Android never tells users about new versions: the app
/// asks the server (GET /app/version) on launch and Home offers the update.
class AppUpdate {
  const AppUpdate({
    required this.latestVersion,
    required this.latestBuild,
    required this.required,
    required this.downloadUrl,
    required this.notesEn,
    required this.notesBn,
  });

  final String latestVersion;
  final int latestBuild;

  /// The installed build is below the server's minimum: the card cannot be hidden.
  final bool required;
  final String downloadUrl;
  final String notesEn;
  final String notesBn;

  /// The update for [installedBuild] from the server's answer, or null if it is up to date
  /// (or the answer is unusable).
  static AppUpdate? fromServer(Map<String, dynamic> json, int installedBuild) {
    final latest = json['latestBuild'];
    final version = json['latestVersion'];
    if (latest is! int || version is! String || latest <= installedBuild) return null;
    final minimum = json['minimumBuild'] is int ? json['minimumBuild'] as int : 1;
    final url = json['downloadUrl'];
    return AppUpdate(
      latestVersion: version,
      latestBuild: latest,
      required: installedBuild < minimum,
      downloadUrl: url is String && url.startsWith('https://') ? url : 'https://osudsheba.vercel.app/download',
      notesEn: json['notesEn'] is String ? json['notesEn'] as String : '',
      notesBn: json['notesBn'] is String ? json['notesBn'] as String : '',
    );
  }
}

/// Asks the server once per app start. Offline, or any problem: no update shown.
final appUpdateProvider = FutureProvider<AppUpdate?>((ref) async {
  try {
    final installed = int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ?? 0;
    if (installed == 0) return null;
    final response = await http
        .get(Uri.parse('${SubscriptionService.baseUrl}/app/version'))
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) return null;
    return AppUpdate.fromServer(jsonDecode(response.body) as Map<String, dynamic>, installed);
  } catch (e) {
    debugPrint('[Update] check skipped: $e');
    return null;
  }
});

/// The build whose card the user closed ("Later"); shown again on the next app start.
final dismissedUpdateProvider = StateProvider<int?>((ref) => null);

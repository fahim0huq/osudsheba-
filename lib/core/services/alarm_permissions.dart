import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'notification_service.dart';

/// One phone setting the alarms depend on.
enum AlarmPermission {
  /// Without it, no reminder can be shown at all.
  notifications(required: true),

  /// Android 12+: without it, alarms can come late (Android batches them).
  exactAlarms(required: true),

  /// Android 14+: without it, the alarm is a small notification, not the full screen.
  fullScreen(required: true),

  /// "Appear on top": the alarm screen opens by itself while the phone is in use (Android
  /// opens a full-screen alarm by itself only on a locked phone). Recommended, not required.
  overlay(required: false),

  /// Battery saving can stop alarms on some phones (Samsung, Xiaomi, Oppo, Vivo...).
  /// Recommended, not required.
  battery(required: false);

  const AlarmPermission({required this.required});
  final bool required;
}

/// Which of those settings are fine on this phone right now.
class AlarmPermissionStatus {
  const AlarmPermissionStatus(this.allowed);
  final Map<AlarmPermission, bool> allowed;

  bool isAllowed(AlarmPermission p) => allowed[p] ?? true;

  /// Every setting the alarms need is on (battery is only recommended).
  bool get alarmsWillWork => AlarmPermission.values.where((p) => p.required).every(isAllowed);

  /// Not on a phone (tests, web): nothing to fix.
  static const unknown = AlarmPermissionStatus({});

  static AlarmPermissionStatus fromPlatform(Map<dynamic, dynamic>? raw) => AlarmPermissionStatus({
        for (final p in AlarmPermission.values)
          if (raw?[p.name] is bool) p: raw![p.name] as bool,
      });
}

class AlarmPermissionsService {
  static const _channel = MethodChannel('com.medisathi.bd.osudsheba/alarm');

  Future<AlarmPermissionStatus> check() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return AlarmPermissionStatus.unknown;
    try {
      return AlarmPermissionStatus.fromPlatform(await _channel.invokeMethod<Map<dynamic, dynamic>>('alarmPermissions'));
    } catch (_) {
      return AlarmPermissionStatus.unknown;
    }
  }

  /// Asks Android's own permission prompt when there is one, otherwise opens the phone's
  /// settings page for [p]. Re-check when the app comes back to the front.
  Future<void> fix(AlarmPermission p) async {
    if (p == AlarmPermission.notifications) {
      final granted = await NotificationService.instance.requestPermissions();
      if (granted) return;
    }
    try {
      await _channel.invokeMethod('openAlarmSetting', p.name);
    } catch (_) {}
  }
}

final alarmPermissionsServiceProvider = Provider((ref) => AlarmPermissionsService());

/// Current status; refresh with ref.invalidate(alarmPermissionsProvider) (e.g. on resume).
final alarmPermissionsProvider = FutureProvider<AlarmPermissionStatus>(
  (ref) => ref.watch(alarmPermissionsServiceProvider).check(),
);

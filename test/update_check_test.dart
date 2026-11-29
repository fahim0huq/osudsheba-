// "New version available": the APK comes from the website, so the app itself tells users
// when the server has a newer build.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osudsheba/core/models/mock_models.dart';
import 'package:osudsheba/core/services/local_storage_service.dart';
import 'package:osudsheba/core/services/mock_data_service.dart';
import 'package:osudsheba/core/services/update_check_service.dart';
import 'package:osudsheba/features/home/presentation/widgets/update_banner.dart';

Map<String, dynamic> server({int latest = 3, int minimum = 1}) => {
      'latestVersion': '1.0.2',
      'latestBuild': latest,
      'minimumBuild': minimum,
      'downloadUrl': 'https://osudsheba.vercel.app/download',
      'notesEn': 'Fixes',
      'notesBn': 'ঠিক করা',
    };

void main() {
  test('a newer build is offered; the same or an older one is not', () {
    expect(AppUpdate.fromServer(server(), 2)?.latestBuild, 3);
    expect(AppUpdate.fromServer(server(), 3), isNull);
    expect(AppUpdate.fromServer(server(), 4), isNull);
  });

  test('below the minimum build the update is required', () {
    expect(AppUpdate.fromServer(server(minimum: 3), 2)!.required, isTrue);
    expect(AppUpdate.fromServer(server(minimum: 1), 2)!.required, isFalse);
  });

  test('a broken answer offers nothing, and only https download links are used', () {
    expect(AppUpdate.fromServer({'latestBuild': 'three', 'latestVersion': '1.0.2'}, 1), isNull);
    expect(AppUpdate.fromServer({'latestVersion': '1.0.2'}, 1), isNull);
    final odd = AppUpdate.fromServer({...server(), 'downloadUrl': 'http://evil.example/app.apk'}, 1)!;
    expect(odd.downloadUrl, 'https://osudsheba.vercel.app/download');
  });

  Future<void> pumpBanner(WidgetTester tester, AppUpdate? update) async {
    final storage = LocalStorageService();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appSettingsProvider.overrideWith((ref) => AppSettingsNotifier(storage, AppSettings())),
        appUpdateProvider.overrideWith((ref) async => update),
      ],
      child: const MaterialApp(home: Scaffold(body: UpdateBanner())),
    ));
    await tester.pump();
  }

  testWidgets('the card shows, and Later hides it', (tester) async {
    await pumpBanner(tester, AppUpdate.fromServer(server(), 2));
    expect(find.textContaining('1.0.2'), findsOneWidget);
    expect(find.text('Update'), findsOneWidget);
    await tester.tap(find.byTooltip('Later'));
    await tester.pump();
    expect(find.text('Update'), findsNothing);
  });

  testWidgets('a required update cannot be hidden', (tester) async {
    await pumpBanner(tester, AppUpdate.fromServer(server(minimum: 3), 2));
    expect(find.byTooltip('Later'), findsNothing);
    expect(find.text('Update'), findsOneWidget);
  });

  testWidgets('no update: nothing shown', (tester) async {
    await pumpBanner(tester, null);
    expect(find.byType(FilledButton), findsNothing);
  });
}

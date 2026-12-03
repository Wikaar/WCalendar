import 'dart:convert';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wcalendar/features/updates/application/update_controller.dart';
import 'package:wcalendar/features/updates/data/github_release_source.dart';
import 'package:wcalendar/features/updates/domain/app_version.dart';
import 'package:wcalendar/features/updates/domain/release_info.dart';
import 'package:wcalendar/features/updates/platform/update_installer.dart';

import '../../support.dart';

final class FakeInstaller implements UpdateInstaller {
  FakeInstaller({this.platform = UpdatePlatform.android});

  @override
  final UpdatePlatform? platform;

  final installResults = <InstallStart>[
    InstallStart.needsInstallPermission,
    InstallStart.started,
  ];
  final downloaded = <String>[];
  var permissionScreenOpened = false;

  @override
  Future<String> download(
    ReleaseAsset asset, {
    void Function(double progress)? onProgress,
  }) async {
    onProgress?.call(1);
    downloaded.add(asset.name);
    return '/cache/updates/${asset.name}';
  }

  @override
  Future<InstallStart> install(String path) async => installResults.removeAt(0);

  @override
  Future<void> openInstallPermissionSettings() async =>
      permissionScreenOpened = true;
}

String latestRelease(String tag) => jsonEncode({
  'tag_name': tag,
  'body': 'Исправления',
  'html_url': 'https://github.com/o/r/releases/tag/$tag',
  'assets': [
    {
      'name': 'wcalendar-${tag.substring(1)}.apk',
      'browser_download_url':
          'https://github.com/o/r/releases/download/$tag/app.apk',
      'size': 10,
    },
  ],
});

List<Override> updateOverrides({
  required FakeInstaller installer,
  String latestTag = 'v0.2.0',
  String repository = 'o/r',
}) => [
  updateRepositoryProvider.overrideWithValue(repository),
  currentVersionProvider.overrideWith((ref) async => const AppVersion(0, 1, 0)),
  updateInstallerProvider.overrideWithValue(installer),
  releaseSourceProvider.overrideWithValue(
    GitHubReleaseSource(
      repository: repository,
      client: MockClient(
        (_) async =>
            http.Response.bytes(utf8.encode(latestRelease(latestTag)), 200),
      ),
    ),
  ),
];

Future<void> openSettings(WidgetTester tester) async {
  await tester.tap(find.text('Ещё'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Настройки'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('check, download, grant permission and install on Android', (
    tester,
  ) async {
    final installer = FakeInstaller();
    await pumpApp(
      tester,
      preferences: {'updates.autoCheck': false},
      overrides: updateOverrides(installer: installer),
    );
    await openSettings(tester);

    expect(find.text('Установлена версия 0.1.0'), findsOneWidget);
    await scrollTo(tester, find.text('Проверить обновления'));
    await tester.tap(find.text('Проверить обновления'));
    await tester.pumpAndSettle();
    expect(find.text('Доступна версия 0.2.0'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is SelectableText && w.data == 'Исправления',
      ),
      findsOneWidget,
    );

    await scrollTo(tester, find.text('Обновить'));
    await tester.tap(find.text('Обновить'));
    await tester.pumpAndSettle();
    expect(installer.downloaded, ['wcalendar-0.2.0.apk']);
    expect(find.textContaining('Разрешите WCalendar'), findsOneWidget);

    await tester.tap(find.text('Открыть настройки'));
    await tester.pumpAndSettle();
    expect(installer.permissionScreenOpened, isTrue);

    await tester.tap(find.text('Продолжить'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Установщик запущен'), findsOneWidget);
  });

  testWidgets('reports up to date when the latest release is not newer', (
    tester,
  ) async {
    await pumpApp(
      tester,
      preferences: {'updates.autoCheck': false},
      overrides: updateOverrides(
        installer: FakeInstaller(),
        latestTag: 'v0.1.0',
      ),
    );
    await openSettings(tester);

    await scrollTo(tester, find.text('Проверить обновления'));
    await tester.tap(find.text('Проверить обновления'));
    await tester.pumpAndSettle();

    expect(find.text('У вас последняя версия.'), findsOneWidget);
  });

  testWidgets('automatic check on start shows a notification', (tester) async {
    await pumpApp(
      tester,
      overrides: updateOverrides(installer: FakeInstaller()),
    );

    expect(find.text('Доступна новая версия WCalendar 0.2.0'), findsOneWidget);
    await tester.tap(find.text('Подробнее'));
    await tester.pumpAndSettle();
    expect(find.text('Доступна версия 0.2.0'), findsOneWidget);
  });

  testWidgets('no automatic check when the user turned it off', (tester) async {
    await pumpApp(
      tester,
      preferences: {'updates.autoCheck': false},
      overrides: updateOverrides(installer: FakeInstaller()),
    );

    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('web build explains that it updates itself', (tester) async {
    await pumpApp(
      tester,
      overrides: updateOverrides(installer: FakeInstaller(platform: null)),
    );
    await openSettings(tester);

    expect(find.textContaining('Веб-версия обновляется сама'), findsOneWidget);
    expect(find.text('Проверить обновления'), findsNothing);
  });

  testWidgets('development build without repository disables updates', (
    tester,
  ) async {
    await pumpApp(
      tester,
      overrides: [
        updateRepositoryProvider.overrideWithValue(''),
        releaseSourceProvider.overrideWithValue(null),
        currentVersionProvider.overrideWith(
          (ref) async => const AppVersion(0, 1, 0),
        ),
        updateInstallerProvider.overrideWithValue(FakeInstaller()),
      ],
    );
    await openSettings(tester);

    expect(
      find.text('Проверка обновлений отключена в этой сборке.'),
      findsOneWidget,
    );
  });
}

/// Scrolls the settings list until [finder] is on screen.
Future<void> scrollTo(WidgetTester tester, Finder finder) async {
  await tester.dragUntilVisible(
    finder,
    find.byType(ListView).first,
    const Offset(0, -300),
  );
  await tester.pumpAndSettle();
}

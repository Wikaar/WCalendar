import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wcalendar/features/updates/data/github_release_source.dart';
import 'package:wcalendar/features/updates/domain/app_version.dart';
import 'package:wcalendar/features/updates/domain/release_info.dart';

const _digest =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

String releaseJson({String tag = 'v0.2.0'}) => jsonEncode({
  'tag_name': tag,
  'body': 'Новое: кнопка обновления',
  'html_url': 'https://github.com/o/r/releases/tag/$tag',
  'assets': [
    {
      'name': 'wcalendar-0.2.0.apk',
      'browser_download_url':
          'https://github.com/o/r/releases/download/$tag/wcalendar-0.2.0.apk',
      'size': 1000,
      'digest': 'sha256:${_digest.toUpperCase()}',
    },
    {
      'name': 'wcalendar-0.2.0-windows-setup.exe',
      'browser_download_url':
          'https://github.com/o/r/releases/download/$tag/wcalendar-0.2.0-windows-setup.exe',
      'size': 2000,
    },
    {
      'name': 'evil.apk',
      'browser_download_url': 'http://example.com/evil.apk',
      'size': 1,
    },
  ],
});

void main() {
  test('parses version, notes, assets and digest', () {
    final release = GitHubReleaseSource.parseRelease(releaseJson())!;

    expect(release.version, const AppVersion(0, 2, 0));
    expect(release.notes, 'Новое: кнопка обновления');
    final apk = release.assetFor(UpdatePlatform.android)!;
    expect(apk.name, 'wcalendar-0.2.0.apk');
    expect(apk.sha256, _digest);
    final exe = release.assetFor(UpdatePlatform.windows)!;
    expect(exe.sizeBytes, 2000);
    expect(exe.sha256, isNull);
  });

  test('skips non-https assets', () {
    final release = GitHubReleaseSource.parseRelease(releaseJson())!;
    expect(release.assets.map((a) => a.name), isNot(contains('evil.apk')));
  });

  test('ignores tags that are not plain versions', () {
    expect(
      GitHubReleaseSource.parseRelease(releaseJson(tag: 'nightly')),
      isNull,
    );
  });

  test('fetchLatest calls the releases/latest endpoint', () async {
    late Uri requested;
    final source = GitHubReleaseSource(
      repository: 'o/r',
      client: MockClient((request) async {
        requested = request.url;
        return http.Response.bytes(utf8.encode(releaseJson()), 200);
      }),
    );

    final release = await source.fetchLatest();

    expect(
      requested.toString(),
      'https://api.github.com/repos/o/r/releases/latest',
    );
    expect(release!.version, const AppVersion(0, 2, 0));
  });

  test('fetchLatest returns null when nothing is published', () async {
    final source = GitHubReleaseSource(
      repository: 'o/r',
      client: MockClient((_) async => http.Response('{}', 404)),
    );
    expect(await source.fetchLatest(), isNull);
  });

  test('fetchLatest throws on server errors', () async {
    final source = GitHubReleaseSource(
      repository: 'o/r',
      client: MockClient((_) async => http.Response('', 503)),
    );
    expect(source.fetchLatest, throwsA(isA<ReleaseSourceException>()));
  });
}

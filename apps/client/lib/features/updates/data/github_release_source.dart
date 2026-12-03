import 'dart:convert';

import 'package:http/http.dart' as http;

import '../domain/app_version.dart';
import '../domain/release_info.dart';

/// Thrown when the release feed cannot be read or is malformed.
final class ReleaseSourceException implements Exception {
  const ReleaseSourceException(this.message);
  final String message;
  @override
  String toString() => 'ReleaseSourceException: $message';
}

/// Reads the latest published (non-draft, non-prerelease) GitHub release of a
/// public repository. No authentication is used.
final class GitHubReleaseSource {
  GitHubReleaseSource({required this.repository, required this._client});

  /// `owner/name`.
  final String repository;
  final http.Client _client;

  Future<ReleaseInfo?> fetchLatest() async {
    final uri = Uri.https(
      'api.github.com',
      '/repos/$repository/releases/latest',
    );
    final http.Response response;
    try {
      response = await _client
          .get(uri, headers: const {'Accept': 'application/vnd.github+json'})
          .timeout(const Duration(seconds: 15));
    } on Exception catch (e) {
      throw ReleaseSourceException('network: $e');
    }

    // 404: the repository has no published release yet.
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw ReleaseSourceException('HTTP ${response.statusCode}');
    }
    // GitHub returns UTF-8 JSON; do not rely on the Content-Type charset.
    final String body;
    try {
      body = utf8.decode(response.bodyBytes);
    } on FormatException {
      throw const ReleaseSourceException('response is not UTF-8');
    }
    return parseRelease(body);
  }

  /// Parses a GitHub "release" JSON object. Returns null when the tag is not a
  /// plain release version.
  static ReleaseInfo? parseRelease(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException catch (e) {
      throw ReleaseSourceException('invalid JSON: ${e.message}');
    }
    if (decoded is! Map<String, Object?>) {
      throw const ReleaseSourceException('unexpected JSON shape');
    }

    final version = AppVersion.tryParse(_string(decoded, 'tag_name') ?? '');
    if (version == null) return null;

    final assets = <ReleaseAsset>[];
    final rawAssets = decoded['assets'];
    if (rawAssets is List<Object?>) {
      for (final raw in rawAssets) {
        if (raw is! Map<String, Object?>) continue;
        final name = _string(raw, 'name');
        final url = _string(raw, 'browser_download_url');
        final size = raw['size'];
        if (name == null || url == null || size is! int) continue;
        final uri = Uri.tryParse(url);
        if (uri == null || uri.scheme != 'https') continue;
        assets.add(
          ReleaseAsset(
            name: name,
            downloadUrl: uri,
            sizeBytes: size,
            sha256: _sha256(_string(raw, 'digest')),
          ),
        );
      }
    }

    return ReleaseInfo(
      version: version,
      notes: _string(decoded, 'body') ?? '',
      pageUrl: Uri.parse(_string(decoded, 'html_url') ?? 'https://github.com'),
      assets: List.unmodifiable(assets),
    );
  }

  static String? _string(Map<String, Object?> map, String key) {
    final value = map[key];
    return value is String ? value : null;
  }

  static final _digestPattern = RegExp(r'^sha256:([0-9a-fA-F]{64})$');

  static String? _sha256(String? digest) {
    if (digest == null) return null;
    return _digestPattern.firstMatch(digest)?.group(1)?.toLowerCase();
  }
}

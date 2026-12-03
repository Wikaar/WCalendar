import 'app_version.dart';

/// Platforms that can install an update from inside the app.
enum UpdatePlatform { android, windows }

/// A downloadable file attached to a release.
final class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
    this.sha256,
  });

  final String name;
  final Uri downloadUrl;
  final int sizeBytes;

  /// Lower-case hex SHA-256 published by GitHub, when available.
  final String? sha256;
}

/// The newest published release.
final class ReleaseInfo {
  const ReleaseInfo({
    required this.version,
    required this.notes,
    required this.pageUrl,
    required this.assets,
  });

  final AppVersion version;
  final String notes;
  final Uri pageUrl;
  final List<ReleaseAsset> assets;

  /// Asset naming convention, produced by .github/workflows/release.yml:
  /// - Android: `wcalendar-<version>.apk`
  /// - Windows: `wcalendar-<version>-windows-setup.exe`
  ReleaseAsset? assetFor(UpdatePlatform platform) {
    final suffix = switch (platform) {
      UpdatePlatform.android => '.apk',
      UpdatePlatform.windows => '-windows-setup.exe',
    };
    for (final asset in assets) {
      if (asset.name.startsWith('wcalendar-') && asset.name.endsWith(suffix)) {
        return asset;
      }
    }
    return null;
  }
}

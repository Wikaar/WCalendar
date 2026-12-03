import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/github_release_source.dart';
import '../domain/app_version.dart';
import '../domain/release_info.dart';
import '../platform/update_installer.dart';

/// GitHub repository (`owner/name`) that publishes releases. Injected at build
/// time by the release workflow (`--dart-define=WCAL_UPDATE_REPO=...`); empty
/// in development builds, which disables update checks.
const updateRepository = String.fromEnvironment('WCAL_UPDATE_REPO');

/// Overridden in `main()` with the loaded instance.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw StateError('sharedPreferencesProvider must be overridden'),
);

final updateRepositoryProvider = Provider<String>((ref) => updateRepository);

final releaseSourceProvider = Provider<GitHubReleaseSource?>((ref) {
  final repository = ref.watch(updateRepositoryProvider);
  if (repository.isEmpty) return null;
  final client = http.Client();
  ref.onDispose(client.close);
  return GitHubReleaseSource(repository: repository, client: client);
});

final updateInstallerProvider = Provider<UpdateInstaller>(
  (ref) => createPlatformUpdateInstaller(),
);

final currentVersionProvider = FutureProvider<AppVersion?>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return AppVersion.tryParse(info.version);
});

/// User setting: check for updates automatically on start. Default on.
final autoCheckUpdatesProvider = NotifierProvider<AutoCheckUpdates, bool>(
  AutoCheckUpdates.new,
);

class AutoCheckUpdates extends Notifier<bool> {
  static const _key = 'updates.autoCheck';

  @override
  bool build() => ref.watch(sharedPreferencesProvider).getBool(_key) ?? true;

  Future<void> set({required bool enabled}) async {
    state = enabled;
    await ref.read(sharedPreferencesProvider).setBool(_key, enabled);
  }
}

enum UpdateFailure { network, download, install }

sealed class UpdateState {
  const UpdateState();
}

final class UpdateIdle extends UpdateState {
  const UpdateIdle();
}

final class UpdateChecking extends UpdateState {
  const UpdateChecking();
}

final class UpdateUpToDate extends UpdateState {
  const UpdateUpToDate();
}

final class UpdateAvailable extends UpdateState {
  const UpdateAvailable(this.release, this.asset);
  final ReleaseInfo release;

  /// Null when the release has no file for this platform.
  final ReleaseAsset? asset;
}

final class UpdateDownloading extends UpdateState {
  const UpdateDownloading(this.release, this.progress);
  final ReleaseInfo release;
  final double progress;
}

final class UpdateNeedsPermission extends UpdateState {
  const UpdateNeedsPermission(this.release, this.path);
  final ReleaseInfo release;
  final String path;
}

final class UpdateInstalling extends UpdateState {
  const UpdateInstalling(this.release);
  final ReleaseInfo release;
}

final class UpdateFailed extends UpdateState {
  const UpdateFailed(this.failure, {this.release, this.asset});
  final UpdateFailure failure;
  final ReleaseInfo? release;
  final ReleaseAsset? asset;
}

final updateControllerProvider =
    NotifierProvider<UpdateController, UpdateState>(UpdateController.new);

class UpdateController extends Notifier<UpdateState> {
  @override
  UpdateState build() => const UpdateIdle();

  /// Whether this build can check and install updates at all.
  bool get isSupported =>
      ref.read(releaseSourceProvider) != null &&
      ref.read(updateInstallerProvider).platform != null;

  Future<void> check() async {
    final source = ref.read(releaseSourceProvider);
    final platform = ref.read(updateInstallerProvider).platform;
    if (source == null || platform == null) return;
    if (state is UpdateChecking ||
        state is UpdateDownloading ||
        state is UpdateInstalling) {
      return;
    }

    state = const UpdateChecking();
    try {
      final current = await ref.read(currentVersionProvider.future);
      final latest = await source.fetchLatest();
      if (latest == null || current == null || !(latest.version > current)) {
        state = const UpdateUpToDate();
        return;
      }
      state = UpdateAvailable(latest, latest.assetFor(platform));
    } on ReleaseSourceException {
      state = const UpdateFailed(UpdateFailure.network);
    }
  }

  Future<void> downloadAndInstall() async {
    final current = state;
    final (release, asset) = switch (current) {
      UpdateAvailable(:final release, :final asset) => (release, asset),
      UpdateFailed(:final release?, :final asset?) => (release, asset),
      _ => (null, null),
    };
    if (release == null || asset == null) return;

    final installer = ref.read(updateInstallerProvider);
    state = UpdateDownloading(release, 0);
    final String path;
    try {
      path = await installer.download(
        asset,
        onProgress: (p) => state = UpdateDownloading(release, p),
      );
    } on UpdateInstallException {
      state = UpdateFailed(
        UpdateFailure.download,
        release: release,
        asset: asset,
      );
      return;
    }
    await _install(release, asset, path);
  }

  /// After the user granted the install permission on Android.
  Future<void> retryInstall() async {
    final current = state;
    if (current is! UpdateNeedsPermission) return;
    final asset = current.release.assetFor(UpdatePlatform.android);
    if (asset == null) return;
    await _install(current.release, asset, current.path);
  }

  Future<void> openInstallPermissionSettings() =>
      ref.read(updateInstallerProvider).openInstallPermissionSettings();

  Future<void> _install(
    ReleaseInfo release,
    ReleaseAsset asset,
    String path,
  ) async {
    state = UpdateInstalling(release);
    try {
      final result = await ref.read(updateInstallerProvider).install(path);
      state = switch (result) {
        InstallStart.started => UpdateInstalling(release),
        InstallStart.needsInstallPermission => UpdateNeedsPermission(
          release,
          path,
        ),
      };
    } on UpdateInstallException {
      state = UpdateFailed(
        UpdateFailure.install,
        release: release,
        asset: asset,
      );
    }
  }
}

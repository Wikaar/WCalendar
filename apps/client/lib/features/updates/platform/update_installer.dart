import '../domain/release_info.dart';
import 'update_installer_stub.dart'
    if (dart.library.io) 'update_installer_io.dart'
    as impl;

/// Result of asking the platform to install a downloaded update.
enum InstallStart {
  /// The system installer was opened (Android) or launched (Windows; the app
  /// exits right after).
  started,

  /// Android: the user must first allow installing apps from WCalendar.
  needsInstallPermission,
}

/// Thrown when a download fails, is corrupted, or cannot be installed.
final class UpdateInstallException implements Exception {
  const UpdateInstallException(this.message);
  final String message;
  @override
  String toString() => 'UpdateInstallException: $message';
}

/// Downloads and launches the installer for the current platform.
abstract interface class UpdateInstaller {
  /// The platform this build can update itself on, or null (Web, tests,
  /// unsupported desktop platforms).
  UpdatePlatform? get platform;

  /// Downloads [asset], verifies its size and SHA-256 (when published), and
  /// returns the local file path.
  Future<String> download(
    ReleaseAsset asset, {
    void Function(double progress)? onProgress,
  });

  Future<InstallStart> install(String path);

  /// Android: opens the system screen to allow installing from this app.
  Future<void> openInstallPermissionSettings();
}

UpdateInstaller createPlatformUpdateInstaller() =>
    impl.createPlatformUpdateInstaller();

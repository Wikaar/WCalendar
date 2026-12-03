import '../domain/release_info.dart';
import 'update_installer.dart';

/// Web: the browser always loads the deployed version; nothing to install.
UpdateInstaller createPlatformUpdateInstaller() =>
    const _UnsupportedInstaller();

final class _UnsupportedInstaller implements UpdateInstaller {
  const _UnsupportedInstaller();

  @override
  UpdatePlatform? get platform => null;

  @override
  Future<String> download(
    ReleaseAsset asset, {
    void Function(double progress)? onProgress,
  }) => throw const UpdateInstallException('unsupported platform');

  @override
  Future<InstallStart> install(String path) =>
      throw const UpdateInstallException('unsupported platform');

  @override
  Future<void> openInstallPermissionSettings() async {}
}

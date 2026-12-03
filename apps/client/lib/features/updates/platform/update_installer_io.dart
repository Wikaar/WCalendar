import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../domain/release_info.dart';
import 'update_installer.dart';

UpdateInstaller createPlatformUpdateInstaller() {
  if (Platform.isAndroid) return _IoUpdateInstaller(UpdatePlatform.android);
  if (Platform.isWindows) return _IoUpdateInstaller(UpdatePlatform.windows);
  return _IoUpdateInstaller(null);
}

final class _IoUpdateInstaller implements UpdateInstaller {
  _IoUpdateInstaller(this.platform);

  static const _channel = MethodChannel('wcalendar/updater');

  @override
  final UpdatePlatform? platform;

  @override
  Future<String> download(
    ReleaseAsset asset, {
    void Function(double progress)? onProgress,
  }) async {
    final directory = await _updatesDirectory();
    // Asset names come from the network: keep only a safe file name.
    final safeName = asset.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final target = File('${directory.path}${Platform.pathSeparator}$safeName');
    final partial = File('${target.path}.part');

    final client = http.Client();
    try {
      final response = await client
          .send(http.Request('GET', asset.downloadUrl))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw UpdateInstallException('HTTP ${response.statusCode}');
      }

      final sink = partial.openWrite();
      final digestSink = _DigestSink();
      final hasher = sha256.startChunkedConversion(digestSink);
      var received = 0;
      try {
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 60),
        )) {
          sink.add(chunk);
          hasher.add(chunk);
          received += chunk.length;
          if (asset.sizeBytes > 0) {
            onProgress?.call((received / asset.sizeBytes).clamp(0, 1));
          }
        }
      } finally {
        await sink.close();
        hasher.close();
      }

      if (asset.sizeBytes > 0 && received != asset.sizeBytes) {
        throw UpdateInstallException(
          'size mismatch: $received of ${asset.sizeBytes} bytes',
        );
      }
      final expected = asset.sha256;
      if (expected != null && digestSink.value.toString() != expected) {
        throw const UpdateInstallException('checksum mismatch');
      }

      if (target.existsSync()) target.deleteSync();
      await partial.rename(target.path);
      return target.path;
    } on UpdateInstallException {
      if (partial.existsSync()) partial.deleteSync();
      rethrow;
    } on Exception catch (e) {
      if (partial.existsSync()) partial.deleteSync();
      throw UpdateInstallException('download failed: $e');
    } finally {
      client.close();
    }
  }

  @override
  Future<InstallStart> install(String path) async {
    switch (platform) {
      case UpdatePlatform.android:
        final allowed =
            await _channel.invokeMethod<bool>('canInstallPackages') ?? false;
        if (!allowed) return InstallStart.needsInstallPermission;
        try {
          await _channel.invokeMethod<void>('installApk', {'path': path});
        } on PlatformException catch (e) {
          throw UpdateInstallException('installer: ${e.message}');
        }
        return InstallStart.started;
      case UpdatePlatform.windows:
        // Inno Setup: /SILENT shows progress only; the installer closes this
        // app, replaces it in place and starts the new version.
        await Process.start(path, const [
          '/SILENT',
          '/SUPPRESSMSGBOXES',
          '/NORESTART',
          '/CLOSEAPPLICATIONS',
        ], mode: ProcessStartMode.detached);
        exit(0);
      case null:
        throw const UpdateInstallException('unsupported platform');
    }
  }

  @override
  Future<void> openInstallPermissionSettings() async {
    if (platform == UpdatePlatform.android) {
      await _channel.invokeMethod<void>('openInstallPermissionSettings');
    }
  }

  Future<Directory> _updatesDirectory() async {
    if (platform == UpdatePlatform.android) {
      // Must match the FileProvider path (res/xml/update_paths.xml).
      final path = await _channel.invokeMethod<String>('updatesDirectory');
      if (path == null) throw const UpdateInstallException('no cache dir');
      return Directory(path);
    }
    final temp = await getTemporaryDirectory();
    return Directory('${temp.path}${Platform.pathSeparator}wcalendar-updates')
      ..createSync(recursive: true);
  }
}

final class _DigestSink implements Sink<Digest> {
  Digest? _value;
  Digest get value => _value!;

  @override
  void add(Digest data) => _value = data;

  @override
  void close() {}
}

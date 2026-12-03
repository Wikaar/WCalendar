import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the account's tokens are kept (docs/DECISIONS.md D16): the platform
/// keystore (Android Keystore, Windows Credential Manager, WebCrypto on web).
/// Reads are synchronous from a copy loaded at start; writes persist in the
/// background.
abstract interface class TokenVault {
  String? read();
  Future<void> write(String? value);
}

/// Keeps the value in memory only (tests, or no platform storage).
final class MemoryTokenVault implements TokenVault {
  MemoryTokenVault([this._value]);
  String? _value;

  @override
  String? read() => _value;

  @override
  Future<void> write(String? value) async => _value = value;
}

final class SecureTokenVault implements TokenVault {
  SecureTokenVault._(this._storage, this._value);

  static const _key = 'account.tokens';
  final FlutterSecureStorage _storage;
  String? _value;
  Future<void> _pending = Future.value();

  /// Opens the platform storage, or a memory vault when it is unavailable
  /// (the user then signs in again after a restart).
  static Future<TokenVault> open([
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  ]) async {
    try {
      return SecureTokenVault._(storage, await storage.read(key: _key));
    } on Object catch (error) {
      debugPrint('Secure storage unavailable: $error');
      return MemoryTokenVault();
    }
  }

  @override
  String? read() => _value;

  @override
  Future<void> write(String? value) {
    _value = value;
    // Writes run in order, so the last one wins.
    return _pending = _pending.then((_) async {
      try {
        if (value == null) {
          await _storage.delete(key: _key);
        } else {
          await _storage.write(key: _key, value: value);
        }
      } on Object catch (error) {
        debugPrint('Secure storage write failed: $error');
      }
    });
  }
}

/// Overridden in `main()` with [SecureTokenVault.open].
final tokenVaultProvider = Provider<TokenVault>((ref) => MemoryTokenVault());

// Loopback redirects need a local HTTP server: available on Android and
// Windows (dart:io), not in the browser.
export 'loopback_stub.dart' if (dart.library.io) 'loopback_io.dart';

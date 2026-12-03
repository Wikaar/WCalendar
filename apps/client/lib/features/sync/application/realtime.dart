import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

typedef RealtimeConnector = WebSocketChannel Function(Uri url);

WebSocketChannel connectRealtime(Uri url) => WebSocketChannel.connect(url);

/// Keeps the realtime WebSocket open (docs/API_CONTRACT.md → Sync). Messages
/// are only hints that something changed; data still comes from the feed.
/// Reconnects with growing pauses (up to a minute) while started.
final class RealtimeLink {
  RealtimeLink({
    required this.connect,
    required this.url,
    required this.onHint,
    required this.onConnected,
  });

  final RealtimeConnector connect;

  /// Fresh address (with a current access token) for each connection.
  final Future<Uri> Function() url;
  final VoidCallback onHint;

  /// Called when a connection opened: changes made while it was closed
  /// were not announced.
  final VoidCallback onConnected;

  WebSocketChannel? _channel;
  StreamSubscription<Object?>? _subscription;
  Timer? _retry;
  Timer? _ping;
  var _failures = 0;
  var _running = false;

  void start() {
    _running = true;
    unawaited(_open());
  }

  void stop() {
    _running = false;
    _retry?.cancel();
    _ping?.cancel();
    unawaited(_subscription?.cancel());
    unawaited(_channel?.sink.close());
    _channel = null;
  }

  Future<void> _open() async {
    if (!_running) return;
    try {
      final channel = connect(await url());
      _channel = channel;
      await channel.ready;
      _failures = 0;
      _ping = Timer.periodic(
        const Duration(seconds: 25),
        (_) => channel.sink.add('ping'),
      );
      _subscription = channel.stream.listen(
        _onMessage,
        onDone: _reconnect,
        onError: (Object _) => _reconnect(),
        cancelOnError: true,
      );
    } on Object catch (e) {
      debugPrint('Realtime connection failed: $e');
      _reconnect();
    }
  }

  void _onMessage(Object? message) {
    if (message is! String) return;
    final Object? json;
    try {
      json = jsonDecode(message);
    } on FormatException {
      return;
    }
    if (json is! Map<String, Object?>) return;
    switch (json['type']) {
      case 'hello':
        onConnected();
      case 'entity.changed':
        onHint();
    }
  }

  void _reconnect() {
    _ping?.cancel();
    _channel = null;
    if (!_running) return;
    _failures++;
    final seconds = min(60, 2 << min(_failures, 5));
    _retry = Timer(Duration(seconds: seconds), () => unawaited(_open()));
  }
}

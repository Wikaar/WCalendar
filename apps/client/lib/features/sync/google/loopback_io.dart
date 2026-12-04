import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'loopback_receiver.dart';

/// Whether this platform can receive a loopback redirect.
const loopbackSupported = true;

/// Listens on 127.0.0.1 with a port chosen by the system.
Future<LoopbackReceiver> openLoopback({
  required String successPage,
  required String failurePage,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  return _IoLoopback(server, successPage, failurePage);
}

final class _IoLoopback implements LoopbackReceiver {
  _IoLoopback(this._server, this._success, this._failure) {
    _subscription = _server.listen(_handle);
  }

  final HttpServer _server;
  final String _success;
  final String _failure;
  final _result = Completer<Map<String, String>>();
  late final StreamSubscription<HttpRequest> _subscription;

  @override
  Uri get redirectUri => Uri.parse('http://127.0.0.1:${_server.port}');

  @override
  Future<Map<String, String>> get result => _result.future;

  Future<void> _handle(HttpRequest request) async {
    final query = request.uri.queryParameters;
    final response = request.response;
    if (!query.containsKey('code') && !query.containsKey('error')) {
      // favicon.ico and the like.
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    final text = query.containsKey('code') ? _success : _failure;
    response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.html
      ..headers.set('Cache-Control', 'no-store')
      ..write(
        '<!doctype html><html><head><meta charset="utf-8">'
        '<title>WCalendar</title></head><body style="font:16px sans-serif;'
        'margin:4em auto;max-width:28em;text-align:center">'
        '<p>${const HtmlEscape().convert(text)}</p></body></html>',
      );
    await response.close();
    if (!_result.isCompleted) _result.complete(query);
  }

  @override
  Future<void> close() async {
    await _subscription.cancel();
    await _server.close(force: true);
  }
}

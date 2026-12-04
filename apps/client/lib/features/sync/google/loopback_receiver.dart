/// A one-shot HTTP listener on 127.0.0.1 that receives the OAuth redirect
/// (`?code=…&state=…` or `?error=…`) of a sign-in in the system browser.
abstract interface class LoopbackReceiver {
  /// `http://127.0.0.1:<port>`: the redirect URI given to Google.
  Uri get redirectUri;

  /// Query parameters of the first redirect that carries `code` or `error`.
  Future<Map<String, String>> get result;

  Future<void> close();
}

/// Opens a [LoopbackReceiver]. The browser shows [successPage] or
/// [failurePage] (plain text) after the redirect.
typedef LoopbackOpener =
    Future<LoopbackReceiver> Function({
      required String successPage,
      required String failurePage,
    });

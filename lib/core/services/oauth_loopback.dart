import 'dart:io';

typedef OAuthLoopbackFactory =
    Future<OAuthLoopback> Function(
      Uri redirect,
      Future<bool> Function(Uri) receive,
    );

/// A listener on this device only. Callback values never enter logs or storage.
class OAuthLoopback {
  final Future<void> Function() close;
  OAuthLoopback({required this.close});

  static bool isPhoneLoopback(Uri? uri) =>
      uri != null &&
      uri.scheme == 'http' &&
      {'127.0.0.1', 'localhost', '::1'}.contains(uri.host) &&
      uri.hasPort &&
      uri.port > 0;

  static Future<OAuthLoopback> bind(
    Uri redirect,
    Future<bool> Function(Uri) receive,
  ) async {
    final address = redirect.host == '::1'
        ? InternetAddress.loopbackIPv6
        : InternetAddress.loopbackIPv4;
    final server = await HttpServer.bind(address, redirect.port);
    var inFlightResponses = 0;
    var closeRequested = false;
    Future<void>? closing;
    Future<void> finishClose() {
      return closing ??= server.close(force: true);
    }

    server.listen((request) async {
      inFlightResponses++;
      try {
        final hasError =
            (request.uri.queryParameters['error'] ?? '').isNotEmpty;
        final accepted =
            !closeRequested &&
            request.method == 'GET' &&
            request.uri.path == redirect.path &&
            await receive(redirect.resolveUri(request.uri));
        request.response
          ..statusCode = accepted ? 200 : 400
          ..headers.contentType = ContentType.html
          ..headers.set('Cache-Control', 'no-store')
          ..headers.set('Referrer-Policy', 'no-referrer')
          ..write(
            accepted
                ? (hasError
                      ? '<h1>Sign-in cancelled</h1><p>Return to Wing to check sign-in.</p>'
                      : '<h1>Authorization received</h1><p>Return to Wing to check sign-in.</p>')
                : '<h1>Callback not accepted</h1><p>Return to Wing and check sign-in.</p>',
          );
        await request.response.close();
      } catch (_) {
        // Browser disconnects must not expose the callback in exception logs.
        request.response.close().ignore();
      } finally {
        inFlightResponses--;
        if (closeRequested && inFlightResponses == 0) {
          finishClose().ignore();
        }
      }
    });
    return OAuthLoopback(
      close: () async {
        closeRequested = true;
        if (inFlightResponses == 0) {
          await finishClose();
        }
      },
    );
  }
}

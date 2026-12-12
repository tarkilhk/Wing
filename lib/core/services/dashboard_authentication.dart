import 'package:http/http.dart' as http;

enum DashboardCredentialKind { cookie, token }

/// Ephemeral sign-in for one captured saved authority. Each origin and auth
/// mode has its own credential; HTTP transports still belong to their readers.
class DashboardAuthentication {
  DashboardAuthentication({
    Map<String, String>? initialCookies,
    this.onCookieStored,
    this.onCookieRejected,
  }) {
    if (initialCookies != null) {
      for (final entry in initialCookies.entries) {
        if (entry.value.isNotEmpty) {
          _credentials[(entry.key, DashboardCredentialKind.cookie)] =
              _DashboardCredential()..value = entry.value;
        }
      }
    }
  }

  final void Function(String baseUrl, String cookie)? onCookieStored;
  final void Function(String baseUrl)? onCookieRejected;
  final _credentials =
      <(String, DashboardCredentialKind), _DashboardCredential>{};

  Future<String> credential({
    required String baseUrl,
    required DashboardCredentialKind kind,
    required Future<String> Function() authenticate,
    required bool Function() isActive,
  }) async {
    final state = _credentials.putIfAbsent((
      baseUrl,
      kind,
    ), _DashboardCredential.new);
    if (state.value case final value?) return value;
    if (state.pending case final pending?) {
      try {
        return await pending.result;
      } on http.RequestAbortedException {
        // Replace only a request physically canceled by a departing reader.
        // Authentication rejection and ordinary transport failures propagate.
        if (pending.isActive() || !isActive()) rethrow;
        return credential(
          baseUrl: baseUrl,
          kind: kind,
          authenticate: authenticate,
          isActive: isActive,
        );
      }
    }
    final pending = _DashboardSignIn(authenticate(), isActive);
    state.pending = pending;
    try {
      final value = await pending.result;
      state.value = value;
      if (kind == DashboardCredentialKind.cookie) {
        onCookieStored?.call(baseUrl, value);
      }
      return value;
    } finally {
      if (identical(state.pending, pending)) state.pending = null;
    }
  }

  void adopt(
    String baseUrl,
    DashboardCredentialKind kind, {
    required String expected,
    required String updated,
  }) {
    if (updated.isEmpty || updated == expected) return;
    final state = _credentials[(baseUrl, kind)];
    // A delayed response must not overwrite a newer sign-in or renewal.
    if (state != null && state.value == expected) {
      state.value = updated;
      if (kind == DashboardCredentialKind.cookie) {
        onCookieStored?.call(baseUrl, updated);
      }
    }
  }

  void reject(String baseUrl, DashboardCredentialKind kind, String? rejected) {
    final state = _credentials[(baseUrl, kind)];
    // A delayed 401 must not discard a newer sign-in or its in-flight renewal.
    if (state != null && state.value == rejected) {
      state.value = null;
      if (kind == DashboardCredentialKind.cookie) {
        onCookieRejected?.call(baseUrl);
      }
    }
  }
}

class _DashboardCredential {
  String? value;
  _DashboardSignIn? pending;
}

class _DashboardSignIn {
  _DashboardSignIn(this.result, this.isActive);
  final Future<String> result;
  final bool Function() isActive;
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/profile_connectors.dart';
import 'administration_repository.dart';
import 'mcp_error.dart';
import 'oauth_loopback.dart';
import 'ws_client.dart';
import 'workspace_connection_failure.dart';

/// One profile-owned PKCE flow. Hermes owns state/PKCE validation and tokens;
/// Wing captures only the browser callback and relays it through the stock RPC.
class McpOAuth extends ChangeNotifier {
  final ProfileAdministration _administration;
  String get profileName => _administration.name;
  String get scopeLabel => _administration.label;
  String get terminalCommand => mcpOAuthTerminalCommand(profileName, name);
  final String name;
  final OAuthLoopbackFactory bindLoopback;
  late final _gateway = _administration.gateway;
  OAuthLoopback? _listener;
  Timer? _timer;
  bool _disposed = false;
  bool _polling = false;
  bool _pollBlocked = false;
  bool _closing = false;
  String? _sessionId;
  String? _state;
  Uri? _authUrl;
  Uri? _callbackUri;
  bool _manualOnly = false;
  bool _terminalRequired = false;
  String _status = 'idle';
  String? _error;
  bool _busy = false;
  bool _starting = false;
  bool _submitting = false;
  bool _cancelling = false;
  bool _callbackAccepted = false;
  Uri? get authUrl => _authUrl;
  bool get manualOnly => _manualOnly;
  bool get terminalRequired => _terminalRequired;
  String get status => _status;
  String? get error => _error;
  bool get busy => _busy;
  bool get starting => _starting;
  bool get submitting => _submitting;
  bool get cancelling => _cancelling;
  bool? _stored;
  bool? get storedSignIn => _stored;
  bool _removing = false;
  String get _serverPath => 'mcp/servers/${Uri.encodeComponent(name)}';

  Future<void> signOut() async {
    if (_disposed ||
        _busy ||
        _removing ||
        _status != 'error' ||
        _stored != true) {
      throw const AdministrationFailure('This sign-in has changed.');
    }
    _removing = true;
    _administration.server.retain();
    try {
      final reply = await _administration.write(
        'POST',
        '$_serverPath/sign-out',
      );
      if (reply['ok'] != true) {
        throw const AdministrationFailure('Sign-out was not confirmed.');
      }
      if (_disposed) return;
      _stored = false;
      _status = 'signedOut';
      _error = null;
      _changed();
    } finally {
      _removing = false;
      _administration.server.release();
    }
  }

  bool get callbackAccepted => _callbackAccepted;
  bool get pending => _sessionId != null && _status == 'pending';
  bool get canRecoverPoll =>
      pending &&
      !_busy &&
      !_polling &&
      !_pollBlocked &&
      !_disposed &&
      !_closing;

  McpOAuth({
    required ProfileAdministration profile,
    required this.name,
    this.bindLoopback = OAuthLoopback.bind,
  }) : _administration = profile {
    _administration.server.retain();
  }

  /// Stable per connector: repeated login must not change a DCR callback port.
  /// Explicit provider-approved redirect_uri settings take precedence.
  static Uri stableLoopbackCallback({
    required String connectionId,
    required String profileName,
    required String name,
  }) {
    var hash = 2166136261;
    for (final unit in '$connectionId/$profileName/$name'.codeUnits) {
      hash = ((hash ^ unit) * 16777619) & 0xffffffff;
    }
    return Uri.parse('http://127.0.0.1:${20000 + hash % 40000}/callback');
  }

  /// Validates a phone-loopback OAuth callback URL before relaying it to Hermes.
  static bool isValidLoopbackCallbackUri(
    Uri? uri, {
    required Uri? expectedCallback,
    required String? expectedState,
  }) {
    final values = uri?.queryParametersAll;
    return uri != null &&
        expectedCallback != null &&
        uri.scheme == expectedCallback.scheme &&
        uri.host == expectedCallback.host &&
        uri.port == expectedCallback.port &&
        uri.path == expectedCallback.path &&
        uri.userInfo.isEmpty &&
        !uri.hasFragment &&
        values != null &&
        ['code', 'state', 'error', 'iss'].every(
          (key) => !values.containsKey(key) || values[key]!.length == 1,
        ) &&
        expectedState != null &&
        expectedState.isNotEmpty &&
        uri.queryParameters['state'] == expectedState &&
        ((uri.queryParameters['code'] ?? '').isNotEmpty !=
            (uri.queryParameters['error'] ?? '').isNotEmpty);
  }

  Uri get defaultCallback => stableLoopbackCallback(
    connectionId: _administration.server.connectionId,
    profileName: _administration.name,
    name: name,
  );

  int _notificationDepth = 0;
  void _changed() {
    if (_disposed) return;
    _notificationDepth++;
    try {
      notifyListeners();
    } finally {
      _notificationDepth--;
      if (_disposed && _notificationDepth == 0) super.dispose();
    }
  }

  Future<Map<String, dynamic>> _request(
    String action, [
    Map<String, dynamic> params = const {},
  ]) async {
    _administration.server.retain();
    try {
      final result = await _gateway.mcpCommand(
        'oauth.$action',
        {'name': name, ...params},
        canDispatch: () =>
            !_disposed || action == 'cancel' && _sessionId != null,
        onDispatched: () {},
      );
      if (result['ok'] != true) {
        throw AdministrationFailure(
          mcpErrorMessage(
            result['error_message'],
            summary: 'Sign-in could not be completed.',
          ),
        );
      }
      return result;
    } finally {
      _administration.server.release();
    }
  }

  String _failure(Object failure) {
    if (failure is JsonRpcError) {
      if (failure.code == -32601) {
        return 'This Hermes server does not support loopback sign-in. Update Hermes before trying again.';
      }
      final detail = failure.message.toLowerCase();
      if (detail.contains('device authorization') ||
          detail.contains('--flow device')) {
        _terminalRequired = true;
        return 'This service needs device-code sign-in. Use the terminal instructions below, then test the connector here.';
      }
      if (detail.contains('redirect_uri') ||
          detail.contains('approved callback')) {
        return mcpErrorMessage(
          failure.message,
          summary:
              'The service rejected the callback address. Check the provider’s registered-client settings. Pasting a URL cannot bypass this restriction.',
        );
      }
      if (detail.contains('timed out waiting for mcp authorization url')) {
        return 'Hermes did not return a sign-in page. Test the connector to check whether it is already authorized before retrying.';
      }
      return mcpErrorMessage(
        failure.message,
        summary: 'Sign-in did not complete.',
      );
    }
    if (failure is AdministrationFailure) return failure.message;
    if (failure is SocketException) {
      return 'Could not open the callback on this phone. Close other sign-in attempts and try again.';
    }
    return 'Sign-in could not be confirmed. Check the connection and try again.';
  }

  Future<void> _readStoredSignIn() async {
    if (_disposed || _closing) return;
    // A failed lookup says nothing about the credentials on disk. Check once.
    final result = await _administration.optionalRead('$_serverPath/auth');
    if (!_disposed && result?['stored'] is bool) {
      _stored = result!['stored'] as bool;
    }
  }

  Future<void> start() async {
    if (_busy || pending || _disposed || _removing) return;
    _stored = null;
    _status = 'idle';
    _sessionId = null;
    _pollBlocked = true;
    _authUrl = null;
    _callbackAccepted = false;
    _terminalRequired = false;
    _busy = true;
    _starting = true;
    _error = null;
    _administration.server.retain();
    _changed();
    try {
      if (_disposed) return;
      await _administration.requireProfile();
      if (_disposed) return;
      final inventory = await _administration.read('mcp/servers');
      if (_disposed) return;
      final connector = ProfileConnector.decodeList(
        inventory,
      ).where((row) => row.name == name).firstOrNull;
      if (connector?.canSignIn != true) {
        throw const AdministrationFailure(
          'This browser sign-in needs an existing remote connector. Refresh the connector list.',
        );
      }
      final pluginOwned = connector!.plugin != null;
      // Config-owned callbacks remain explicit. Plugin definitions belong to
      // Hermes; its returned authorization URL supplies their effective callback.
      final config = pluginOwned ? null : await _administration.config();
      if (_disposed) return;
      final servers = config?['mcp_servers'];
      final entry = pluginOwned
          ? (inventory['servers'] as List).whereType<Map>().firstWhere(
              (row) => row['name'] == name,
            )
          : servers is Map
          ? servers[name]
          : null;
      if (entry is! Map || entry['url'] is! String) {
        throw const AdministrationFailure(
          'This browser sign-in needs an existing remote connector. Refresh the connector list.',
        );
      }
      final oauth = entry['oauth'] is Map ? entry['oauth'] as Map : const {};
      if (oauth['flow'] == 'device') {
        _terminalRequired = true;
        throw const AdministrationFailure(
          'This connector uses device-code sign-in. Complete it in a terminal on Hermes, then test the connection here.',
        );
      }
      final configured = oauth['redirect_uri'];
      final target = configured is String && configured.isNotEmpty
          ? Uri.tryParse(configured)
          : defaultCallback;
      if (!_validCallback(target)) {
        throw const AdministrationFailure(
          'The connector has an invalid callback address. Correct its OAuth settings on Hermes before signing in.',
        );
      }
      final callback = target!;
      _callbackUri = target;
      _manualOnly = !OAuthLoopback.isPhoneLoopback(callback);
      if (!_manualOnly && !pluginOwned) {
        _listener = await bindLoopback(
          callback,
          (uri) => submitCallback(uri.toString()),
        );
      }
      if (_disposed) return;
      final result = await _request('start', {
        'client_redirect_uri': (_manualOnly ? defaultCallback : _callbackUri!)
            .toString(),
      });
      final session = result['session_id'];
      if (session is! String || session.isEmpty) {
        throw const AdministrationFailure(
          'Sign-in start could not be confirmed.',
        );
      }
      _sessionId = session;
      _status = 'pending';
      if (_disposed) {
        await _request('cancel', {'session_id': session});
        return;
      }
      final url = result['auth_url'] is String
          ? Uri.tryParse(result['auth_url'] as String)
          : null;
      if (result['flow'] != 'pkce' ||
          url == null ||
          !{'https', 'http'}.contains(url.scheme) ||
          url.host.isEmpty ||
          url.userInfo.isNotEmpty ||
          (url.queryParameters['state'] ?? '').isEmpty) {
        throw const AdministrationFailure(
          'Hermes returned an invalid sign-in link. Cancel this sign-in and try again.',
        );
      }
      if (pluginOwned) {
        final returned = Uri.tryParse(
          url.queryParameters['redirect_uri'] ?? '',
        );
        if (!_validCallback(returned)) {
          throw const AdministrationFailure(
            'Hermes returned an invalid callback address. Cancel this sign-in and check the connector’s OAuth settings.',
          );
        }
        _callbackUri = returned;
        _manualOnly = !OAuthLoopback.isPhoneLoopback(returned!);
        if (!_manualOnly) {
          _listener = await bindLoopback(
            returned,
            (uri) => submitCallback(uri.toString()),
          );
          if (_disposed) return;
        }
      } else if (url.queryParameters['redirect_uri'] !=
          _callbackUri.toString()) {
        throw const AdministrationFailure(
          'Hermes returned a different callback address. Cancel this sign-in and check the connector’s OAuth settings.',
        );
      }
      _authUrl = url;
      _state = url.queryParameters['state'];
      _pollBlocked = false;
      _schedulePoll();
    } catch (e) {
      _error = _failure(e);
      if (e is JsonRpcError &&
          e.method == 'mcp.servers.oauth.start' &&
          e.code == 5024 &&
          !_terminalRequired &&
          !isTemporaryWorkspaceFailure(e)) {
        _status = 'error';
        _changed();
        await _readStoredSignIn();
      }
    } finally {
      try {
        if (_disposed || _sessionId == null) await _closeListener();
        _busy = false;
        _starting = false;
        _changed();
      } finally {
        _administration.server.release();
      }
    }
  }

  /// Full URLs only: reject a different listener, missing/duplicate parameters,
  /// wrong state, and replays before sending a code to the captured profile.
  Future<bool> submitCallback(String input) async {
    if (!pending || _busy || _callbackAccepted || _disposed) return false;
    final uri = Uri.tryParse(input.trim());
    final valid = isValidLoopbackCallbackUri(
      uri,
      expectedCallback: _callbackUri,
      expectedState: _state,
    );
    if (!valid) {
      _error = 'Paste the complete callback URL from this sign-in attempt.';
      _changed();
      return false;
    }
    final callbackUri = uri!;
    _busy = true;
    _submitting = true;
    _error = null;
    _timer?.cancel();
    _changed();
    try {
      await _request('callback', {
        'session_id': _sessionId,
        for (final key in ['code', 'state', 'error', 'iss'])
          if (callbackUri.queryParameters.containsKey(key))
            key: callbackUri.queryParameters[key],
      });
      _callbackAccepted = true;
      return true;
    } catch (e) {
      _error = _failure(e);
      return false;
    } finally {
      _busy = false;
      _submitting = false;
      _changed();
      _schedulePoll();
    }
  }

  void _schedulePoll() {
    _timer?.cancel();
    if (pending && !_disposed && !_closing) {
      _timer = Timer(const Duration(seconds: 3), poll);
    }
  }

  Future<void> poll() async {
    if (!pending || _busy || _polling || _disposed || _closing) return;
    _timer?.cancel();
    _polling = true;
    try {
      final result = await _request('poll', {'session_id': _sessionId});
      if (_disposed || _closing || !pending) return;
      if (!{'pending', 'approved', 'error'}.contains(result['status'])) {
        throw const AdministrationFailure(
          'Hermes returned an unknown sign-in status.',
        );
      }
      _status = result['status'] as String;
      _pollBlocked = false;
      _error = _status == 'error'
          ? mcpErrorMessage(
              result['error_message'],
              summary: 'Sign-in did not complete.',
            )
          : null;
      if (_status == 'error') {
        _busy = true;
        _administration.server.retain();
        _changed();
        try {
          await _closeListener();
          await _readStoredSignIn();
        } finally {
          _busy = false;
          _administration.server.release();
        }
      } else if (!pending) {
        await _closeListener();
      }
      _schedulePoll();
    } catch (e) {
      if (!_closing) {
        _error = _failure(e);
        _pollBlocked = !isTemporaryWorkspaceFailure(e);
      }
    } finally {
      _polling = false;
      _changed();
    }
  }

  Future<bool> cancel() async {
    if (_busy || _disposed) return false;
    if (!pending) return true;
    _busy = true;
    _cancelling = true;
    _closing = true;
    _timer?.cancel();
    _changed();
    try {
      await _request('cancel', {'session_id': _sessionId});
      _status = 'cancelled';
      await _closeListener();
      return true;
    } catch (_) {
      _error = 'Cancellation was not confirmed. Retry before closing.';
      return false;
    } finally {
      _busy = false;
      _cancelling = false;
      _closing = false;
      _changed();
    }
  }

  Future<void> _closeListener() async {
    final listener = _listener;
    _listener = null;
    _state = null;
    _callbackUri = null;
    if (listener != null) await listener.close();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    if (pending && !_closing) {
      _request('cancel', {'session_id': _sessionId}).ignore();
    }
    _closeListener().ignore();
    _administration.server.release();
    if (_notificationDepth == 0) super.dispose();
  }
}

bool _validCallback(Uri? uri) =>
    uri != null &&
    {'http', 'https'}.contains(uri.scheme) &&
    uri.host.isNotEmpty &&
    uri.userInfo.isEmpty &&
    !uri.hasQuery &&
    !uri.hasFragment;

String mcpOAuthTerminalCommand(String profileName, String connectorName) =>
    "hermes --profile ${_shellQuote(profileName)} mcp login ${_shellQuote(connectorName)}";

String _shellQuote(String value) => "'${value.replaceAll("'", "'\"'\"'")}'";

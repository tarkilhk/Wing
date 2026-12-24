import 'provider_inventory.dart';

enum ProviderDeviceStatus {
  pending,
  approved,
  denied,
  expired,
  error,
  cancelled,
}

class ProviderSignInOutcome {
  const ProviderSignInOutcome(
    this.status, {
    this.accountEmail,
    this.message,
    this.authUrl,
    this.callbackUrl,
    this.cliMessage,
    this.account,
  });
  final ProviderDeviceStatus status;
  final String? accountEmail;
  final String? message;
  final Uri? authUrl;
  final Uri? callbackUrl;
  final String? cliMessage;
  final String? account;
}

/// Current stock's attempt identity and display fields, bound to a captured route.
/// Poll and submit responses must match this exact session before changing state.
class ProviderDeviceSession {
  ProviderDeviceSession._({
    required this.id,
    required this.flow,
    required this.verificationUrl,
    required this.pollInterval,
    required this.deadline,
    this.userCode,
    this.callbackUri,
    this.expectedState,
    this.account,
  });

  final String id;
  final ProviderSignInFlow flow;
  final String? userCode;
  final Uri? verificationUrl;
  final Uri? callbackUri;
  final String? expectedState;
  final String? account;
  final Duration pollInterval;
  final DateTime deadline;
  static const maximumLifetime = Duration(minutes: 15);

  bool get isPkce => flow == ProviderSignInFlow.pkce;
  bool get isCliLogin => flow == ProviderSignInFlow.cliLogin;
  Uri? get authUrl => verificationUrl;

  ProviderDeviceSession withCliUrls({
    Uri? authUrl,
    Uri? callbackUrl,
    String? account,
  }) => ProviderDeviceSession._(
    id: id,
    flow: flow,
    verificationUrl: authUrl ?? callbackUrl ?? verificationUrl,
    callbackUri: callbackUrl ?? callbackUri,
    expectedState: expectedState,
    account: account ?? this.account,
    userCode: userCode,
    pollInterval: pollInterval,
    deadline: deadline,
  );

  /// Extracts only the canonical returned identity for cleanup. This cannot
  /// establish display validity, approval, or permission to replay a start.
  static String? returnedIdentity(Map<String, dynamic> data) {
    final value = data['session_id'];
    return value is String && value.isNotEmpty && value == value.trim()
        ? value
        : null;
  }

  factory ProviderDeviceSession.fromStart(
    Map<String, dynamic> data,
    DateTime now, {
    ProviderSignInFlow expectedFlow = ProviderSignInFlow.deviceCode,
  }) {
    final id = returnedIdentity(data);
    final expires = data['expires_in'];
    final interval = data['poll_interval'];
    if (id == null ||
        expires is! int ||
        expires <= 0 ||
        interval is! int ||
        interval <= 0) {
      throw const FormatException('Unsupported sign-in session');
    }
    final deadline = now.add(
      Duration(seconds: expires.clamp(1, maximumLifetime.inSeconds)),
    );
    if (expectedFlow == ProviderSignInFlow.cliLogin) {
      if (data['flow'] != 'cli_login') {
        throw const FormatException('Unsupported sign-in session');
      }
      return ProviderDeviceSession._(
        id: id,
        flow: ProviderSignInFlow.cliLogin,
        verificationUrl: _safeHttpUri(data['auth_url']),
        callbackUri: _safeHttpUri(data['callback_url']),
        account: _boundedString(data['account'], maxLength: 100),
        pollInterval: Duration(seconds: interval.clamp(1, 60)),
        deadline: deadline,
      );
    }
    if (expectedFlow == ProviderSignInFlow.pkce) {
      final rawUrl = data['auth_url'];
      final uri = rawUrl is String ? Uri.tryParse(rawUrl) : null;
      if (data['flow'] != 'pkce' ||
          uri == null ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          !{'http', 'https'}.contains(uri.scheme)) {
        throw const FormatException('Unsupported sign-in session');
      }
      final rawRedirect = uri.queryParameters['redirect_uri'];
      final parsedRedirect = rawRedirect != null && rawRedirect.isNotEmpty
          ? Uri.tryParse(rawRedirect)
          : null;
      final callbackUri = _validCallbackUri(parsedRedirect)
          ? parsedRedirect
          : null;
      final rawState = uri.queryParameters['state'];
      final expectedState = rawState != null && rawState.isNotEmpty
          ? rawState
          : null;
      return ProviderDeviceSession._(
        id: id,
        flow: ProviderSignInFlow.pkce,
        verificationUrl: uri,
        callbackUri: callbackUri,
        expectedState: expectedState,
        pollInterval: Duration(seconds: interval.clamp(2, 60)),
        deadline: deadline,
      );
    }

    final code = data['user_code'];
    final url = data['verification_url'];
    final uri = url is String ? Uri.tryParse(url) : null;
    if (data['flow'] != 'device_code' ||
        code is! String ||
        code.isEmpty ||
        uri == null ||
        uri.host.isEmpty ||
        !{'http', 'https'}.contains(uri.scheme)) {
      throw const FormatException('Unsupported sign-in session');
    }
    return ProviderDeviceSession._(
      id: id,
      flow: ProviderSignInFlow.deviceCode,
      userCode: code,
      verificationUrl: uri,
      pollInterval: Duration(seconds: interval.clamp(3, 60)),
      deadline: deadline,
    );
  }

  /// Validates a pasted or loopback-captured callback before sending to `/submit`.
  /// Rejects wrong listeners, mismatched state, duplicate parameters, or blank input
  /// locally so a mistake never burns the server's single-claim PKCE session.
  String? validateCallbackInput(String raw) {
    if (isCliLogin) {
      final cleaned = raw.trim();
      if (cleaned.isEmpty ||
          RegExp(r'[\x00-\x1f\x7f]').hasMatch(cleaned)) {
        return null;
      }
      return cleaned;
    }
    if (!isPkce) {
      return null;
    }
    var cleaned = raw.trim();
    if (cleaned.length >= 2) {
      final first = cleaned[0];
      final last = cleaned[cleaned.length - 1];
      if ((first == '"' && last == '"') ||
          (first == "'" && last == "'") ||
          (first == '<' && last == '>')) {
        cleaned = cleaned.substring(1, cleaned.length - 1).trim();
      }
    }
    if (cleaned.isEmpty) {
      return null;
    }
    final target = callbackUri;
    if (target != null) {
      final uri = Uri.tryParse(cleaned);
      if (uri == null ||
          uri.scheme != target.scheme ||
          uri.host != target.host ||
          uri.port != target.port ||
          uri.path != target.path ||
          uri.userInfo.isNotEmpty ||
          (uri.hasFragment && uri.fragment.isNotEmpty)) {
        return null;
      }
      final values = uri.queryParametersAll;
      final singleValues = ['code', 'state', 'error'].every(
        (key) => !values.containsKey(key) || values[key]!.length == 1,
      );
      if (!singleValues) {
        return null;
      }
      if (expectedState != null &&
          uri.queryParameters['state'] != expectedState) {
        return null;
      }
      final hasCode = (uri.queryParameters['code'] ?? '').isNotEmpty;
      final hasError = (uri.queryParameters['error'] ?? '').isNotEmpty;
      if (hasCode == hasError) {
        return null;
      }
      return uri.hasFragment ? uri.removeFragment().toString() : cleaned;
    }

    // Fallback for a PKCE provider whose authorize URL has no redirect_uri.
    if (RegExp(r'[\s\x00-\x1f\x7f]').hasMatch(cleaned)) {
      return null;
    }
    if (cleaned.contains('://') || cleaned.contains('?')) {
      final uri = Uri.tryParse(cleaned);
      if (uri == null || uri.userInfo.isNotEmpty) {
        return null;
      }
      if (expectedState != null &&
          uri.queryParameters['state'] != expectedState) {
        return null;
      }
      final hasCode = (uri.queryParameters['code'] ?? '').isNotEmpty;
      final hasError = (uri.queryParameters['error'] ?? '').isNotEmpty;
      if (hasCode == hasError) {
        return null;
      }
      return uri.hasFragment && uri.fragment.isEmpty
          ? uri.removeFragment().toString()
          : cleaned;
    }
    return cleaned;
  }

  ProviderDeviceStatus statusFromPoll(Map<String, dynamic> data) =>
      outcomeFromPoll(data).status;

  ProviderSignInOutcome outcomeFromPoll(Map<String, dynamic> data) {
    if (data['session_id'] != id || data['status'] is! String) {
      throw const FormatException(
        'Sign-in session identity or status mismatch',
      );
    }
    final status = _parseStatus(data['status'] as String);
    return ProviderSignInOutcome(
      status,
      accountEmail: _boundedString(data['account_email'], maxLength: 200),
      message: _boundedString(data['error_message'], maxLength: 400),
      authUrl: isCliLogin ? _safeHttpUri(data['auth_url']) : null,
      callbackUrl: isCliLogin ? _safeHttpUri(data['callback_url']) : null,
      cliMessage: isCliLogin
          ? _boundedString(data['cli_message'], maxLength: 400)
          : null,
      account: isCliLogin
          ? _boundedString(data['account'], maxLength: 100)
          : null,
    );
  }

  ProviderSignInOutcome outcomeFromSubmit(Map<String, dynamic> data) {
    final ok = data['ok'];
    final rawStatus = data['status'];
    if (ok is! bool || rawStatus is! String) {
      throw const FormatException('Sign-in submit response malformed');
    }
    final status = _parseStatus(rawStatus);
    final expectedOk = isCliLogin
        ? status == ProviderDeviceStatus.approved ||
              status == ProviderDeviceStatus.pending
        : status == ProviderDeviceStatus.approved;
    if (ok != expectedOk) {
      throw const FormatException('Sign-in submit status mismatch');
    }
    return ProviderSignInOutcome(
      status,
      accountEmail: _boundedString(data['account_email'], maxLength: 200),
      message:
          _boundedString(data['message'], maxLength: 400) ??
          _boundedString(data['error_message'], maxLength: 400),
    );
  }
}

ProviderDeviceStatus _parseStatus(String value) => switch (value) {
  'pending' => ProviderDeviceStatus.pending,
  'approved' => ProviderDeviceStatus.approved,
  'denied' => ProviderDeviceStatus.denied,
  'expired' => ProviderDeviceStatus.expired,
  'error' => ProviderDeviceStatus.error,
  'cancelled' => ProviderDeviceStatus.cancelled,
  _ => throw const FormatException('Unsupported sign-in status'),
};

Uri? _safeHttpUri(Object? value) {
  if (value is! String) return null;
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      !{'http', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

bool _validCallbackUri(Uri? uri) =>
    uri != null &&
    {'http', 'https'}.contains(uri.scheme) &&
    uri.host.isNotEmpty &&
    uri.userInfo.isEmpty &&
    !uri.hasQuery &&
    !uri.hasFragment;

String? _boundedString(Object? value, {required int maxLength}) {
  if (value is! String) {
    return null;
  }
  final trimmed = value.trim();
  if (trimmed.isEmpty || RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]').hasMatch(trimmed)) {
    return null;
  }
  return trimmed.length > maxLength ? trimmed.substring(0, maxLength) : trimmed;
}

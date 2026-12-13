import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import '../models/wing_plugin.dart';

/// Safe release-check feedback, without response bodies or transport details.
final class WingPluginReleaseFailure implements Exception {
  const WingPluginReleaseFailure(this.message);
  final String message;
}

const Duration _kReleaseCacheTtl = Duration(minutes: 5);
WingPluginRelease? _cachedRelease;
DateTime? _cachedReleaseAt;

@visibleForTesting
void clearWingPluginReleaseCache() {
  _cachedRelease = null;
  _cachedReleaseAt = null;
}

/// Public release discovery never receives a backend credential or session.
Future<WingPluginRelease> readWingPluginRelease({
  bool forceRefresh = false,
}) async {
  if (!forceRefresh &&
      _cachedRelease != null &&
      _cachedReleaseAt != null &&
      DateTime.now().difference(_cachedReleaseAt!) < _kReleaseCacheTtl) {
    return _cachedRelease!;
  }
  final client = http.Client();
  try {
    final version = WingPluginRelease.decodeVersion(
      await _readGitHub(client, 'releases/latest'),
    );
    // The commit-by-ref endpoint resolves lightweight and annotated tags alike.
    // Release target_commitish describes tag creation, not the tag's identity.
    final commit = await _readGitHub(client, 'commits/v${version.value}');
    final release = WingPluginRelease.fromTagCommit(version, commit);
    _cachedRelease = release;
    _cachedReleaseAt = DateTime.now();
    return release;
  } on TimeoutException {
    throw const WingPluginReleaseFailure(
      'GitHub did not respond in time. Refresh to try again.',
    );
  } on http.ClientException {
    throw const WingPluginReleaseFailure(
      'Could not connect to GitHub. Check your connection and refresh.',
    );
  } on FormatException {
    throw const WingPluginReleaseFailure(
      'GitHub returned invalid Wing release information.',
    );
  } finally {
    client.close();
  }
}

Future<Object?> _readGitHub(http.Client client, String path) async {
  final response = await client
      .get(
        Uri.parse(
          'https://api.github.com/repos/tarkilhk/wing-hermes-plugin/$path',
        ),
        headers: {'Accept': 'application/vnd.github+json'},
      )
      .timeout(const Duration(seconds: 20));
  if (response.statusCode != 200) {
    final status = response.statusCode;
    final limited =
        status == 429 ||
        (status == 403 &&
            (response.headers['x-ratelimit-remaining'] == '0' ||
                response.headers.containsKey('retry-after')));
    throw WingPluginReleaseFailure(
      limited
          ? 'GitHub is limiting release checks. Try again later.'
          : status == 404
          ? 'The Wing plugin release could not be found on GitHub.'
          : status >= 500
          ? 'GitHub is unavailable (HTTP $status). Try again later.'
          : 'GitHub refused the release check (HTTP $status).',
    );
  }
  return jsonDecode(response.body);
}

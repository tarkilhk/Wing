import 'package:flutter/foundation.dart';

import '../models/messaging_platforms.dart';
import 'administration_repository.dart';

/// Profile-scoped owner for stock Hermes messaging platforms:
/// - `GET /api/messaging/platforms?profile=<name>`
/// - `PUT /api/messaging/platforms/{platform_id}?profile=<name>`
/// - `POST /api/messaging/platforms/{platform_id}/test?profile=<name>`
class MessagingPlatformsSession extends ChangeNotifier {
  MessagingPlatformsSession(this._profile) {
    _profile.server.retain();
  }

  final ProfileAdministration _profile;
  AdministrationRepository get server => _profile.server;

  MessagingPlatformsSnapshot? _snapshot;
  bool _loading = false;
  bool _mutating = false;
  bool _hasObservation = false;
  String? _testingPlatformId;
  String? _error;
  String? _notice;
  final Map<String, MessagingPlatformTestResult> _testResults = {};
  bool _disposed = false;
  int _generation = 0;
  int _notificationDepth = 0;

  String get scopeLabel => _profile.label;
  bool get loading => _loading;
  bool get mutating => _mutating;
  bool get busy => _loading || _mutating || _testingPlatformId != null;
  bool get hasObservation => _hasObservation;
  String? get testingPlatformId => _testingPlatformId;
  String? get error => _error;
  String? get notice => _notice;

  MessagingPlatform? platformById(String id) => _snapshot?.byId(id);
  MessagingPlatformTestResult? testResultFor(String id) => _testResults[id];

  bool _live(int generation) => !_disposed && generation == _generation;

  void _emit() {
    if (_disposed) return;
    _notificationDepth++;
    try {
      notifyListeners();
    } finally {
      _notificationDepth--;
      if (_disposed && _notificationDepth == 0) super.dispose();
    }
  }

  Future<void> refresh() async {
    if (_disposed) return;
    final generation = ++_generation;
    _loading = true;
    _error = null;
    _emit();
    try {
      final response = await _profile.read('messaging/platforms');
      if (!_live(generation)) return;
      _snapshot = MessagingPlatformsSnapshot.fromJson(response);
      _hasObservation = true;
      _error = null;
    } catch (error) {
      if (!_live(generation)) return;
      _error = administrationError(error);
    } finally {
      if (_live(generation)) {
        _loading = false;
        _emit();
      }
    }
  }

  Future<MessagingPlatformTestResult?> testPlatform(String platformId) async {
    if (_disposed || _testingPlatformId != null) return null;
    final id = platformId.trim();
    if (id.isEmpty) return null;
    final generation = _generation;
    _testingPlatformId = id;
    _testResults.remove(id);
    _error = null;
    _emit();
    try {
      final response = await _profile.server.request(
        'POST',
        'messaging/platforms/${Uri.encodeComponent(id)}/test',
        {'profile': _profile.name},
        const {},
      );
      if (!_live(generation)) return null;
      final result = MessagingPlatformTestResult.fromJson(id, response);
      _testResults[id] = result;
      return result;
    } catch (error) {
      if (!_live(generation)) return null;
      _error = administrationError(error);
      return null;
    } finally {
      _testingPlatformId = null;
      if (!_disposed) _emit();
    }
  }

  Future<bool> updatePlatform(
    String platformId, {
    bool? enabled,
    Map<String, String> env = const {},
    List<String> clearEnv = const [],
  }) async {
    if (_disposed || _mutating) return false;
    final id = platformId.trim();
    if (id.isEmpty) return false;
    final generation = _generation;
    _mutating = true;
    _testResults.remove(id);
    _error = null;
    _notice = null;
    _emit();

    final sanitizedEnv = <String, String>{};
    for (final entry in env.entries) {
      final trimmed = entry.value.trim();
      if (trimmed.isNotEmpty) {
        sanitizedEnv[entry.key] = trimmed;
      }
    }
    var saved = false;
    try {
      final response = await _profile.write(
        'PUT',
        'messaging/platforms/${Uri.encodeComponent(id)}',
        <String, dynamic>{
          'enabled': ?enabled,
          if (sanitizedEnv.isNotEmpty) 'env': sanitizedEnv,
          if (clearEnv.isNotEmpty) 'clear_env': clearEnv,
        },
      );
      if (!_live(generation)) return false;
      final hotServed = response['hot_served'] == true;
      _notice = hotServed
          ? 'Saved and applied to the running gateway.'
          : 'Saved. Restart the gateway if needed to apply changes.';
      saved = true;
    } catch (error) {
      if (!_live(generation)) return false;
      var message = administrationError(error);
      for (final secret in sanitizedEnv.values) {
        if (secret.length >= 4 && message.contains(secret)) {
          message = message.replaceAll(secret, '[redacted]');
        }
      }
      _error = message;
    } finally {
      _mutating = false;
      if (!_disposed) _emit();
    }
    if (!saved || _disposed) return false;
    await refresh();
    if (!_disposed && clearEnv.isNotEmpty && _error == null) {
      final refreshed = _snapshot?.byId(id);
      if (refreshed != null) {
        final clearSet = clearEnv.toSet();
        final stillSet = [
          for (final ev in refreshed.envVars)
            if (clearSet.contains(ev.key) && ev.isSet) ev.displayLabel,
        ];
        if (stillSet.isNotEmpty) {
          final count = stillSet.length;
          final labels = stillSet.join(', ');
          _notice =
              'Removed from .env, but Hermes still reports $labels set in its running environment. Restart the Hermes dashboard/gateway or check external secret sources so ${count == 1 ? 'it clears' : 'they clear'}.';
          _emit();
        }
      }
    }
    return true;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ++_generation;
    _profile.server.release();
    if (_notificationDepth == 0) super.dispose();
  }
}

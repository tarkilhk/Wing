import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/provider_inventory.dart';
import 'administration_repository.dart';
import 'connection_manager.dart';

enum ProviderCredentialOutcome {
  saved,
  removed,
  failed,
  uncertain,
  retired,
  blocked,
}

enum ProviderCredentialVerificationStatus {
  valid,
  invalid,
  unreachable,
  unsupported,
  failed,
}

/// Immutable result of probing the current credential draft against stock
/// `POST /api/providers/validate`. Never holds or echoes the secret value.
@immutable
class ProviderCredentialVerification {
  const ProviderCredentialVerification({
    required this.status,
    required this.checkedAt,
    this.message,
  });

  final ProviderCredentialVerificationStatus status;
  final DateTime checkedAt;
  final String? message;
}

/// The entered secret exists only in this route's draft and the captured request.
/// Env observations are whitelisted metadata; no reveal/read-secret operation is
/// available. Stock cannot compare a credential version atomically.
class ProviderCredentialEditSession extends ChangeNotifier {
  ProviderCredentialEditSession(
    this.profile, {
    required this.key,
    required bool isSet,
    DateTime Function()? clock,
  }) : _baselineIsSet = isSet,
       _clock = clock ?? DateTime.now {
    if (key.isEmpty) {
      throw ArgumentError.value(key);
    }
    profile.server.retain();
  }

  bool get busy => _busy;
  bool get testing => _testing;
  bool get reviewRequired => _reviewRequired;
  String? get error => _error;
  ProviderCredentialVerification? get verification => _verification;
  final ProfileAdministration profile;
  final String key;
  final DateTime Function() _clock;
  bool _baselineIsSet;
  String _draft = '';
  bool _busy = false,
      _testing = false,
      _reviewRequired = false,
      _disposed = false;
  String? _error;
  ProviderCredentialVerification? _verification;
  int _generation = 0;
  int _verificationGeneration = 0;
  String get draft => _draft;
  bool get dirty => _draft.isNotEmpty;
  bool get isSet => _baselineIsSet;
  bool get canSave =>
      !_disposed && !_busy && !_reviewRequired && _draft.trim().isNotEmpty;
  bool get canTest =>
      !_disposed &&
      !_busy &&
      !_testing &&
      !_reviewRequired &&
      _draft.trim().isNotEmpty;
  bool get canRemove => !_disposed && !_busy && !_reviewRequired && isSet;
  void _changed() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  bool _owns(int generation) => !_disposed && generation == _generation;
  bool _ownsVerification(int generation) =>
      !_disposed && generation == _verificationGeneration;

  void setDraft(String value) {
    if (_disposed || _busy) {
      return;
    }
    final trimmedChanged = value.trim() != _draft.trim();
    _draft = value;
    if (trimmedChanged) {
      _verificationGeneration++;
      _testing = false;
      _verification = null;
    }
    if (!_reviewRequired) {
      _error = null;
    }
    _changed();
  }

  String? _sanitizeMessage(Object? raw, String secret) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (secret.isNotEmpty && trimmed.contains(secret)) {
      return null;
    }
    return trimmed;
  }

  /// Runs a read-only live probe via stock `POST /api/providers/validate`
  /// without persisting the draft. Retires cleanly on edit, save or disposal.
  Future<ProviderCredentialVerification?> testDraft() async {
    if (!canTest) {
      return null;
    }
    final value = _draft.trim();
    final generation = ++_verificationGeneration;
    _testing = true;
    _verification = null;
    _changed();
    profile.server.retain();
    try {
      final response = await profile.server.request(
        'POST',
        'providers/validate',
        {'profile': profile.name},
        {'key': key, 'value': value, 'profile': profile.name},
      );
      if (!_ownsVerification(generation)) {
        return null;
      }
      final ok = response['ok'];
      final reachable = response['reachable'];
      final message = _sanitizeMessage(response['message'], value);
      final ProviderCredentialVerification result;
      if (ok is! bool || reachable is! bool) {
        result = ProviderCredentialVerification(
          status: ProviderCredentialVerificationStatus.failed,
          checkedAt: _clock(),
          message: 'Server returned an unexpected verification response.',
        );
      } else if (ok && reachable) {
        result = ProviderCredentialVerification(
          status: ProviderCredentialVerificationStatus.valid,
          checkedAt: _clock(),
          message: message,
        );
      } else if (!ok && reachable) {
        result = ProviderCredentialVerification(
          status: ProviderCredentialVerificationStatus.invalid,
          checkedAt: _clock(),
          message:
              message ??
              'That API key was rejected. Double-check it and try again.',
        );
      } else if (ok && !reachable) {
        result = ProviderCredentialVerification(
          status: ProviderCredentialVerificationStatus.unsupported,
          checkedAt: _clock(),
          message: message,
        );
      } else {
        result = ProviderCredentialVerification(
          status: ProviderCredentialVerificationStatus.unreachable,
          checkedAt: _clock(),
          message: message,
        );
      }
      _verification = result;
      return result;
    } catch (failure) {
      if (!_ownsVerification(generation)) {
        return null;
      }
      final ProviderCredentialVerification result;
      if (failure is DashboardHttpException &&
          (failure.statusCode == 404 || failure.statusCode == 405)) {
        result = ProviderCredentialVerification(
          status: ProviderCredentialVerificationStatus.unsupported,
          checkedAt: _clock(),
        );
      } else if (failure is SocketException ||
          failure is TimeoutException ||
          failure is http.ClientException ||
          failure is DashboardRequestNotSentException) {
        result = ProviderCredentialVerification(
          status: ProviderCredentialVerificationStatus.unreachable,
          checkedAt: _clock(),
        );
      } else {
        final detail = _sanitizeMessage(administrationError(failure), value);
        result = ProviderCredentialVerification(
          status: ProviderCredentialVerificationStatus.failed,
          checkedAt: _clock(),
          message: detail ?? 'Could not verify this key right now.',
        );
      }
      _verification = result;
      return result;
    } finally {
      profile.server.release();
      if (_ownsVerification(generation)) {
        _testing = false;
        _changed();
      }
    }
  }

  Future<ProviderEnvironmentField> _observe() async {
    final fields = ProviderEnvironmentField.fromResponse(
      await profile.read('env'),
    );
    final field = fields.where((field) => field.key == key).firstOrNull;
    if (field == null || !field.editable) {
      throw const AdministrationFailure(
        'This key belongs to another settings owner. Your draft is kept.',
      );
    }
    return field;
  }

  Future<ProviderCredentialOutcome> save({required bool remove}) async {
    if (remove ? !canRemove : !canSave) {
      return ProviderCredentialOutcome.blocked;
    }
    final generation = ++_generation;
    // Saving never waits on or collides with an in-flight probe.
    _verificationGeneration++;
    _testing = false;
    final value = _draft.trim();
    var dispatchActive = true, dispatched = false, rejected = false;
    bool active() => dispatchActive && _owns(generation);
    _busy = true;
    _error = null;
    _changed();
    profile.server.retain();
    try {
      final latest = await _observe();
      if (!active()) {
        return ProviderCredentialOutcome.retired;
      }
      if (latest.isSet != _baselineIsSet) {
        _reviewRequired = true;
        throw const AdministrationFailure(
          'The stored key state changed. Refresh and review before saving. Your draft is kept.',
        );
      }
      await profile.requireProfile();
      if (!active()) {
        return ProviderCredentialOutcome.retired;
      }
      final result = await profile.server.ownedMutation(
        remove ? 'DELETE' : 'PUT',
        'env',
        {'profile': profile.name},
        {'key': key, 'profile': profile.name, if (!remove) 'value': value},
        active,
        () => dispatched = true,
      );
      rejected = result['ok'] == false;
      if (result['ok'] != true || result['key'] != key) {
        throw const AdministrationFailure(
          'Credential change was not confirmed.',
        );
      }
      final saved = await _observe();
      if (saved.isSet == remove) {
        throw const AdministrationFailure(
          'Credential state could not be confirmed.',
        );
      }
      if (!_owns(generation)) {
        return ProviderCredentialOutcome.retired;
      }
      _baselineIsSet = saved.isSet;
      _draft = '';
      _verification = null;
      _reviewRequired = false;
      profile.server.notifyProfileMutation(profile.name, const {
        ProfileHealthMutation.providerAccess,
        ProfileHealthMutation.toolSetup,
      });
      return remove
          ? ProviderCredentialOutcome.removed
          : ProviderCredentialOutcome.saved;
    } catch (failure) {
      if (!_owns(generation)) {
        return ProviderCredentialOutcome.retired;
      }
      if (dispatched && !rejected) {
        _reviewRequired = true;
        _error =
            'Credential change not confirmed. Your draft is kept. Refresh and review before trying again.';
        return ProviderCredentialOutcome.uncertain;
      }
      _error = administrationError(failure, writing: true);
      return ProviderCredentialOutcome.failed;
    } finally {
      dispatchActive = false;
      profile.server.release();
      if (_owns(generation)) {
        _busy = false;
        _changed();
      }
    }
  }

  /// A metadata review cannot establish the submitted secret's exact value.
  /// It permits a later explicit action; it never automatically resends a key.
  Future<void> review() async {
    if (_disposed || _busy || !_reviewRequired) {
      return;
    }
    final generation = ++_generation;
    _busy = true;
    _changed();
    try {
      final latest = await _observe();
      if (!_owns(generation)) {
        return;
      }
      _baselineIsSet = latest.isSet;
      _reviewRequired = false;
      _error = null;
    } catch (failure) {
      if (_owns(generation)) {
        _error = administrationError(failure);
      }
    } finally {
      if (_owns(generation)) {
        _busy = false;
        _changed();
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _generation++;
    _verificationGeneration++;
    _draft = '';
    profile.server.release();
    super.dispose();
  }
}

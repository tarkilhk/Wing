import 'package:flutter/foundation.dart';

import '../models/conversation_styles.dart';
import '../models/settings_edit.dart';
import 'administration_repository.dart';
import 'workspace_connection_failure.dart';

enum PersonalitySaveOutcome {
  confirmed,
  invalid,
  conflict,
  rejected,
  failed,
  uncertain,
  retired,
}

class ProfilePersonalitiesState {
  const ProfilePersonalitiesState({
    required this.snapshot,
    required this.loading,
    required this.saving,
    required this.applyingName,
    required this.error,
    required this.actionError,
    required this.canRecover,
  });

  final ConversationStylesSnapshot? snapshot;
  final bool loading;
  final bool saving;
  final String? applyingName;
  final String? error;
  final String? actionError;
  final bool canRecover;
}

/// Scoped session for reusable profile conversation styles (`display.personality`,
/// `agent.personalities`, and legacy root `personalities`).
/// Uses safe deep-merge `PUT /api/config` through [ProfileAdministration] with
/// preflight conflict checks, managed-key refusal handling, and readback.
class ProfilePersonalitiesSession extends ChangeNotifier {
  ProfilePersonalitiesSession(this.profile) {
    profile.server.retain();
  }

  final ProfileAdministration profile;

  ConversationStylesSnapshot? _snapshot;
  bool _loading = true;
  bool _saving = false;
  bool _retryable = false;
  bool _disposed = false;
  String? _applyingName;
  String? _error;
  String? _actionError;
  int _generation = 0;

  ProfilePersonalitiesState get state => ProfilePersonalitiesState(
    snapshot: _snapshot,
    loading: _loading,
    saving: _saving,
    applyingName: _applyingName,
    error: _error,
    actionError: _actionError,
    canRecover: !_disposed && !_loading && _retryable,
  );

  bool _owns(int generation) => !_disposed && generation == _generation;

  void _emit() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void clearActionError() {
    if (_disposed || _actionError == null) return;
    _actionError = null;
    _emit();
  }

  Future<void> refresh() async {
    if (_disposed) return;
    final generation = ++_generation;
    _loading = true;
    _retryable = false;
    _error = null;
    profile.server.retain();
    try {
      _emit();
      if (!_owns(generation)) return;
      final config = await profile.config();
      if (!_owns(generation)) return;
      _snapshot = ConversationStylesSnapshot.fromConfig(config);
    } catch (failure) {
      if (!_owns(generation)) return;
      _error = failure is FormatException
          ? 'The server returned an invalid configuration.'
          : administrationError(failure);
      _retryable = isTemporaryWorkspaceFailure(failure);
    } finally {
      profile.server.release();
      if (_owns(generation)) {
        _loading = false;
        _emit();
      }
    }
  }

  /// Applies a built-in, custom, or neutral (`''`) conversation style to
  /// `display.personality` via safe `PUT /api/config` with conflict check
  /// and authoritative readback.
  Future<PersonalitySaveOutcome> applyStyle(String nameOrEmpty) async {
    if (_disposed) return PersonalitySaveOutcome.retired;
    if (_saving || _snapshot == null) return PersonalitySaveOutcome.failed;

    final target = foldPersonalityName(nameOrEmpty);
    final baselineRawConfigured = _snapshot!.rawConfiguredName;
    final generation = ++_generation;
    var dispatchActive = true;
    var dispatched = false;
    _saving = true;
    _applyingName = target;
    _actionError = null;
    profile.server.retain();
    try {
      _emit();
      if (!_owns(generation)) return PersonalitySaveOutcome.retired;

      final latest = await profile.config();
      if (!_owns(generation)) return PersonalitySaveOutcome.retired;
      final latestSnapshot = ConversationStylesSnapshot.fromConfig(latest);

      if (target.isNotEmpty && latestSnapshot.styleNamed(target) == null) {
        _snapshot = latestSnapshot;
        _actionError =
            'The style "$target" is no longer defined in this profile.';
        return PersonalitySaveOutcome.conflict;
      }

      if (latestSnapshot.rawConfiguredName != baselineRawConfigured &&
          latestSnapshot.rawConfiguredName != target) {
        _snapshot = latestSnapshot;
        _actionError =
            'The active style changed elsewhere. Review the current selection and try again.';
        return PersonalitySaveOutcome.conflict;
      }

      if (latestSnapshot.rawConfiguredName == target) {
        _snapshot = latestSnapshot;
        return PersonalitySaveOutcome.confirmed;
      }

      await profile.requireProfile();
      if (!_owns(generation)) return PersonalitySaveOutcome.retired;

      final response = await profile.server.settingsWrite(
        profile.name,
        {
          'display': {'personality': target},
        },
        () => dispatchActive && _owns(generation),
        () => dispatched = true,
      );
      if (!_owns(generation)) return PersonalitySaveOutcome.retired;

      if (response['ok'] == false) {
        throw const SettingsWriteRejected('The server rejected this change.');
      }
      if (response['ok'] != true) {
        throw const SettingsSaveUnconfirmed();
      }

      final saved = await profile.config();
      if (!_owns(generation)) return PersonalitySaveOutcome.retired;
      final savedSnapshot = ConversationStylesSnapshot.fromConfig(saved);
      if (savedSnapshot.rawConfiguredName != target) {
        throw const SettingsSaveUnconfirmed();
      }
      _snapshot = savedSnapshot;
      return PersonalitySaveOutcome.confirmed;
    } catch (failure) {
      if (!_owns(generation)) return PersonalitySaveOutcome.retired;
      return _handleWriteFailure(failure, dispatched: dispatched);
    } finally {
      dispatchActive = false;
      profile.server.release();
      if (_owns(generation)) {
        _saving = false;
        _applyingName = null;
        _emit();
      }
    }
  }

  /// Creates or edits a custom conversation style under `agent.personalities.<name>`,
  /// preserving structured map fields (`tone`, `style`, `description`, etc.)
  /// when editing an existing structured definition.
  Future<PersonalitySaveOutcome> saveCustomStyle({
    required String name,
    required String prompt,
    bool applyImmediately = false,
  }) async {
    if (_disposed) return PersonalitySaveOutcome.retired;
    if (_saving || _snapshot == null) return PersonalitySaveOutcome.failed;

    final validation = validateCustomStyleName(name);
    if (!validation.isValid) {
      _actionError = validation.error;
      _emit();
      return PersonalitySaveOutcome.invalid;
    }
    final trimmedPrompt = prompt.trim();
    if (trimmedPrompt.isEmpty) {
      _actionError = 'Enter a prompt for this style.';
      _emit();
      return PersonalitySaveOutcome.invalid;
    }

    final folded = validation.folded;
    final baselineSnapshot = _snapshot!;
    final baselineRawValue = baselineSnapshot.agentPersonalitiesRaw[folded];
    final baselineStyle = baselineSnapshot.styleNamed(folded);

    final generation = ++_generation;
    var dispatchActive = true;
    var dispatched = false;
    _saving = true;
    _applyingName = applyImmediately ? folded : null;
    _actionError = null;
    profile.server.retain();
    try {
      _emit();
      if (!_owns(generation)) return PersonalitySaveOutcome.retired;

      final latest = await profile.config();
      if (!_owns(generation)) return PersonalitySaveOutcome.retired;
      final latestSnapshot = ConversationStylesSnapshot.fromConfig(latest);
      final latestRawValue = latestSnapshot.agentPersonalitiesRaw[folded];
      final existingStyle = latestSnapshot.styleNamed(folded) ?? baselineStyle;

      final Object nextValue =
          existingStyle != null && existingStyle.isCustom
              ? existingStyle.buildUpdatedValue(trimmedPrompt)
              : trimmedPrompt;

      if (!sameSetting(latestRawValue, baselineRawValue) &&
          !sameSetting(latestRawValue, nextValue)) {
        _snapshot = latestSnapshot;
        _actionError =
            'The style "$folded" changed elsewhere. Review it and save again.';
        return PersonalitySaveOutcome.conflict;
      }

      if (applyImmediately &&
          latestSnapshot.rawConfiguredName !=
              baselineSnapshot.rawConfiguredName &&
          latestSnapshot.rawConfiguredName != folded) {
        _snapshot = latestSnapshot;
        _actionError =
            'The active style changed elsewhere. Review it and save again.';
        return PersonalitySaveOutcome.conflict;
      }

      final storageKey = latestSnapshot.storageKeyFor(folded);
      final patch = <String, dynamic>{
        'agent': {
          'personalities': {
            storageKey: _toMutableJson(nextValue),
          },
        },
        if (applyImmediately) 'display': {'personality': folded},
      };

      await profile.requireProfile();
      if (!_owns(generation)) return PersonalitySaveOutcome.retired;

      final response = await profile.server.settingsWrite(
        profile.name,
        patch,
        () => dispatchActive && _owns(generation),
        () => dispatched = true,
      );
      if (!_owns(generation)) return PersonalitySaveOutcome.retired;

      if (response['ok'] == false) {
        throw const SettingsWriteRejected('The server rejected this change.');
      }
      if (response['ok'] != true) {
        throw const SettingsSaveUnconfirmed();
      }

      final saved = await profile.config();
      if (!_owns(generation)) return PersonalitySaveOutcome.retired;
      final savedSnapshot = ConversationStylesSnapshot.fromConfig(saved);
      final confirmedValue = savedSnapshot.agentPersonalitiesRaw[folded];
      if (!sameSetting(confirmedValue, nextValue) ||
          (applyImmediately && savedSnapshot.rawConfiguredName != folded)) {
        throw const SettingsSaveUnconfirmed();
      }
      _snapshot = savedSnapshot;
      return PersonalitySaveOutcome.confirmed;
    } catch (failure) {
      if (!_owns(generation)) return PersonalitySaveOutcome.retired;
      return _handleWriteFailure(failure, dispatched: dispatched);
    } finally {
      dispatchActive = false;
      profile.server.release();
      if (_owns(generation)) {
        _saving = false;
        _applyingName = null;
        _emit();
      }
    }
  }

  PersonalitySaveOutcome _handleWriteFailure(
    Object failure, {
    required bool dispatched,
  }) {
    if (failure is SettingsEditRetired) {
      return PersonalitySaveOutcome.retired;
    }
    if (failure is SettingsWriteRejected) {
      _actionError = failure.message;
      return PersonalitySaveOutcome.rejected;
    }
    if (failure is SettingsSaveUnconfirmed || dispatched) {
      _actionError =
          'Save not confirmed. Refresh and review before trying again.';
      return PersonalitySaveOutcome.uncertain;
    }
    _actionError = administrationError(failure, writing: true);
    return PersonalitySaveOutcome.failed;
  }

  static Object _toMutableJson(Object value) {
    if (value is Map) {
      return <String, dynamic>{
        for (final entry in value.entries)
          entry.key.toString():
              entry.value == null ? null : _toMutableJson(entry.value!),
      };
    }
    if (value is List) {
      return [
        for (final item in value)
          item == null ? null : _toMutableJson(item),
      ];
    }
    return value;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    profile.server.release();
    super.dispose();
  }
}

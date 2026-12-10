part of 'app_preferences.dart';

/// Confirmed model favorites and recents share the app FIFO, not a second queue.
class _ModelSelectionPreferences {
  _ModelSelectionPreferences(this.owner) {
    observe();
  }

  final AppPreferences owner;
  ModelSelectionPreferences? _confirmed;
  bool _invalid = false;
  bool _unverified = false;
  bool _failed = false;
  final _pending = <ModelSelectionPreferenceIntent>[];
  _ModelSelectionPreferencesChannel? _channel;

  void _read() {
    const key = ModelSelectionPreferencesCodec.storageKey;
    try {
      final value = owner._preferences.containsKey(key)
          ? ModelSelectionPreferencesCodec.decode(owner._preferences.get(key))
          : ModelSelectionPreferences.empty();
      _confirmed = value == _confirmed ? _confirmed : value;
      _invalid = false;
    } catch (_) {
      _invalid = true;
    }
  }

  ModelSelectionPreferencesFact _fact() {
    final validity = owner._reloadFailed || _unverified
        ? ModelSelectionPreferencesValidity.unverified
        : _invalid
        ? ModelSelectionPreferencesValidity.invalid
        : ModelSelectionPreferencesValidity.valid;
    var display = validity == ModelSelectionPreferencesValidity.valid
        ? _confirmed
        : null;
    if (display != null) {
      var pendingDisplay = display;
      for (final intent in _pending) {
        pendingDisplay = pendingDisplay.apply(intent);
      }
      display = pendingDisplay;
    }
    return ModelSelectionPreferencesFact(
      validity: validity,
      confirmed: _confirmed,
      display: display,
      busy: _pending.isNotEmpty || owner._reloadRequests > 0,
      error: switch (validity) {
        ModelSelectionPreferencesValidity.unverified =>
          'Reload settings to verify model favorites.',
        ModelSelectionPreferencesValidity.invalid =>
          'Saved model favorites are invalid. Reset them to edit.',
        ModelSelectionPreferencesValidity.valid =>
          _failed ? 'Model favorites could not be saved on this device.' : null,
      },
    );
  }

  ValueListenable<ModelSelectionPreferencesFact> get channel {
    observe();
    return _channel ??= _ModelSelectionPreferencesChannel(_fact());
  }

  Future<ModelSelectionPreferencesSaveOutcome> choose(
    ModelSelectionPreferenceIntent intent,
  ) {
    if (owner._closed) {
      return Future.value(ModelSelectionPreferencesSaveOutcome.retired);
    }
    observe();
    _pending.add(intent);
    _failed = false;
    final settled = owner._ordered(() async {
      try {
        return await _save(intent);
      } catch (_) {
        _unverified = true;
        _failed = true;
        return ModelSelectionPreferencesSaveOutcome.failedUnverified;
      } finally {
        // Remove the applied intention before the next admitted write starts.
        _pending.remove(intent);
        publish();
      }
    });
    // Reserve FIFO and pending intent before synchronous observer reentrancy.
    publish();
    return settled;
  }

  Future<ModelSelectionPreferencesSaveOutcome> _save(
    ModelSelectionPreferenceIntent intent,
  ) async {
    if (owner._closed) return ModelSelectionPreferencesSaveOutcome.retired;
    if (owner._reloadFailed || _unverified) {
      return ModelSelectionPreferencesSaveOutcome.blocked;
    }
    _read();
    final resetting =
        intent.operation == ModelSelectionPreferenceOperation.reset;
    if (_invalid && !resetting) {
      return ModelSelectionPreferencesSaveOutcome.blocked;
    }
    final target = resetting
        ? ModelSelectionPreferences.empty()
        : _confirmed!.apply(intent);
    if (!_invalid && target == _confirmed) {
      return ModelSelectionPreferencesSaveOutcome.unchanged;
    }
    const key = ModelSelectionPreferencesCodec.storageKey;
    final raw = owner._preferences.get(key);
    final previous = raw is List<String> ? List<String>.of(raw) : raw;
    try {
      if (!await owner._writeRaw(key, jsonEncode(target.toJson()))) {
        throw StateError('Model selection preference write was not acknowledged');
      }
    } catch (_) {
      var restored = false;
      try {
        restored = await owner._writeRaw(key, previous);
      } catch (_) {}
      _failed = true;
      _unverified = !restored;
      if (restored) _read();
      return restored
          ? ModelSelectionPreferencesSaveOutcome.failedRestored
          : ModelSelectionPreferencesSaveOutcome.failedUnverified;
    }
    _failed = false;
    _read();
    return ModelSelectionPreferencesSaveOutcome.saved;
  }

  void observe() {
    if (_pending.isEmpty && !_unverified && !owner._reloadFailed) {
      _read();
    }
  }

  void freshlyReloaded() {
    if (_unverified) _failed = false;
    _unverified = false;
    // This fresh read is inside the shared FIFO: older writes have settled,
    // and queued intentions have not begun their physical writes yet.
    _read();
  }

  void publish() {
    if (owner._closed) return;
    _channel?.publish(_fact());
  }

  void dispose() {
    _channel?.dispose();
  }
}

class _ModelSelectionPreferencesChannel
    extends ValueNotifier<ModelSelectionPreferencesFact> {
  _ModelSelectionPreferencesChannel(super.value);
  bool _closed = false;
  int _depth = 0;

  void publish(ModelSelectionPreferencesFact fact) {
    if (_closed || value == fact) return;
    _depth++;
    try {
      value = fact;
    } finally {
      _depth--;
      if (_closed && _depth == 0) super.dispose();
    }
  }

  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    if (_depth == 0) super.dispose();
  }
}

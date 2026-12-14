import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/chat_account_usage.dart';

/// Live route and transport snapshot for the chat owning an account-usage visit.
/// Returning `null` means the chat or profile itself departed the workspace.
typedef ChatAccountUsageRoute = ({
  String runtimeId,
  String? model,
  String? provider,
  String title,
  bool ready,
  String? replayEpoch,
  int? authorityEpoch,
});

/// One account-report visit. Follows route, runtime and reconnect updates for
/// the same chat, retiring only if the chat or profile itself departs.
class ChatAccountUsageSession extends ChangeNotifier {
  ChatAccountUsageSession(this._authority, this._observe, this._read)
    : _route = _observe() {
    _retired = _route == null;
    _authority.addListener(_onAuthorityChanged);
  }

  final Listenable _authority;
  final ChatAccountUsageRoute? Function() _observe;
  final Future<ChatAccountUsage> Function(String runtimeId) _read;
  ChatAccountUsageRoute? _route;
  ChatAccountUsage? _report;
  String? _error;
  bool _loading = false, _retired = false, _closed = false, _started = false;
  bool _needsRefreshWhenReady = false;
  bool _explicitLoad = false;
  bool _explicitRefreshWhenReady = false;
  int _generation = 0;
  Future<void>? _pending;

  ChatAccountUsage? get report => _report;
  String? get error => _error;
  bool get loading => _loading;
  bool get retired => _retired;
  String? get activeProviderSlug => _route?.provider;
  String? get activeModel => _route?.model;
  String? get chatTitle => _route?.title;

  void _retire() {
    if (_closed || _retired) return;
    _retired = true;
    _generation++;
    _pending = null;
    _loading = false;
    _explicitLoad = false;
    _needsRefreshWhenReady = false;
    _explicitRefreshWhenReady = false;
    _report = null;
    _error = null;
    notifyListeners();
  }

  void _onAuthorityChanged() {
    if (_closed || _retired) return;
    final next = _observe();
    if (next == null) {
      _retire();
      return;
    }
    final previous = _route;
    _route = next;
    final routeChanged =
        previous != null &&
        (next.provider != previous.provider || next.model != previous.model);
    final runtimeChanged =
        previous != null && next.runtimeId != previous.runtimeId;
    final replayEpochReplaced =
        previous != null &&
        previous.replayEpoch != null &&
        next.replayEpoch != previous.replayEpoch;
    final authorityEpochReplaced =
        previous != null &&
        previous.authorityEpoch != null &&
        next.authorityEpoch != previous.authorityEpoch;
    final transportChanged =
        runtimeChanged || replayEpochReplaced || authorityEpochReplaced;
    final titleChanged = previous != null && next.title != previous.title;

    if (routeChanged) {
      final wasExplicit = _explicitLoad || _explicitRefreshWhenReady;
      _generation++;
      _pending = null;
      _report = null;
      _error = null;
      if (!_started) {
        _loading = false;
        _explicitLoad = false;
        _needsRefreshWhenReady = false;
        _explicitRefreshWhenReady = false;
        notifyListeners();
        return;
      }
      if (!next.ready) {
        _needsRefreshWhenReady = true;
        _explicitRefreshWhenReady = wasExplicit;
        _loading = true;
        _explicitLoad = false;
        notifyListeners();
        return;
      }
      _needsRefreshWhenReady = false;
      _explicitRefreshWhenReady = false;
      unawaited(
        _startLoad(next.runtimeId, explicit: wasExplicit, showLoading: true),
      );
      return;
    }

    if (!next.ready) {
      var changed = titleChanged;
      if (_pending != null) {
        if (_explicitLoad) _explicitRefreshWhenReady = true;
        _generation++;
        _pending = null;
        _explicitLoad = false;
        if (_report != null && _loading) {
          _loading = false;
        }
        changed = true;
      }
      if (_started) {
        _needsRefreshWhenReady = true;
      }
      if (changed) notifyListeners();
      return;
    }

    if (transportChanged || _needsRefreshWhenReady) {
      final wasExplicit = _explicitLoad || _explicitRefreshWhenReady;
      if (_pending != null && transportChanged) {
        _generation++;
        _pending = null;
        _explicitLoad = false;
      }
      if (!_started) {
        if (titleChanged) notifyListeners();
        return;
      }
      _needsRefreshWhenReady = false;
      _explicitRefreshWhenReady = false;
      if (_pending == null) {
        unawaited(
          _startLoad(
            next.runtimeId,
            explicit: wasExplicit,
            showLoading: wasExplicit || _report == null,
          ),
        );
        return;
      }
    }

    if (titleChanged) notifyListeners();
  }

  Future<void> refresh() {
    if (_closed) return Future.value();
    _started = true;
    _onAuthorityChanged();
    if (_retired) return Future.value();
    final route = _route!;
    if (_pending case final pending?) {
      if (!_loading || !_explicitLoad) {
        _loading = true;
        _explicitLoad = true;
        notifyListeners();
      }
      return pending;
    }
    if (!route.ready) {
      _needsRefreshWhenReady = true;
      _explicitRefreshWhenReady = true;
      if (!_loading) {
        _loading = true;
        notifyListeners();
      }
      return Future.value();
    }
    _needsRefreshWhenReady = false;
    _explicitRefreshWhenReady = false;
    return _startLoad(route.runtimeId, explicit: true, showLoading: true);
  }

  Future<void> _startLoad(
    String runtimeId, {
    required bool explicit,
    required bool showLoading,
  }) {
    final completion = Completer<void>();
    _pending = completion.future;
    _explicitLoad = explicit;
    _loading = showLoading;
    final generation = ++_generation;
    notifyListeners();
    unawaited(_load(runtimeId, generation, completion));
    return completion.future;
  }

  bool _accepts(int generation) {
    _onAuthorityChanged();
    return !_closed && !_retired && generation == _generation;
  }

  Future<void> _load(
    String runtimeId,
    int generation,
    Completer<void> completion,
  ) async {
    try {
      final value = await _read(runtimeId);
      if (_accepts(generation)) {
        _report = value;
        _error = null;
      }
    } catch (_) {
      if (_accepts(generation)) {
        if (_explicitLoad || _report == null) {
          _error = _report == null
              ? 'Account usage could not be loaded.'
              : 'Account usage could not be refreshed. Showing the last received report.';
        }
      }
    } finally {
      final current = _accepts(generation);
      if (identical(_pending, completion.future)) {
        _pending = null;
      }
      if (current) {
        _loading = false;
        _explicitLoad = false;
        notifyListeners();
      }
      if (!completion.isCompleted) {
        completion.complete();
      }
    }
  }

  @override
  void dispose() {
    _closed = true;
    _generation++;
    _pending = null;
    _authority.removeListener(_onAuthorityChanged);
    super.dispose();
  }
}

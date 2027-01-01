import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../models/mcp_tool_filter.dart';
import '../models/profile_connectors.dart';
import 'administration_repository.dart';
import 'connection_manager.dart' show DashboardHttpException;
import 'mcp_error.dart';

enum McpToolAccessPhase { idle, reading, saving }

/// Owns one checklist for the captured profile and connector detail route.
final class McpToolAccessSession extends ChangeNotifier {
  McpToolAccessSession(this._profile, this.name, this._routeActive);

  final ProfileAdministration _profile;
  final String name;
  final bool Function() _routeActive;
  AdministrationRepository get server => _profile.server;
  String get scopeLabel => _profile.label;

  _ConnectorPolicy? _baseline;
  List<ConnectorTool> _tools = const [];
  Set<String>? _selection;
  Set<String> _baselineSelection = const {};
  Set<String> _lastSelection = const {};
  McpToolAccessPhase _phase = McpToolAccessPhase.idle;
  String? _error;
  bool _needsReview = false;
  bool _reviewed = false;
  bool _disposed = false;
  int _notificationDepth = 0;

  McpToolAccessPhase get phase => _phase;
  String? get error => _error;
  bool get ready => _baseline != null;
  bool get readOnly => _baseline?.readOnly ?? false;
  bool get allTools => _selection == null;
  bool get reviewed => _reviewed;
  bool get canReview =>
      _phase == McpToolAccessPhase.idle && (!ready || _needsReview);
  bool get canEdit =>
      _active &&
      ready &&
      !readOnly &&
      !_needsReview &&
      _phase == McpToolAccessPhase.idle;
  bool get canSave =>
      canEdit &&
      (allTools != _baseline!.filter.all ||
          !allTools && !setEquals(_selection, _baselineSelection));
  bool get replacesPatterns =>
      _baseline?.filter.hasPatterns == true && !allTools && canSave;
  int get discoveredCount => _tools.length;
  int get allowedCount => _tools.where((tool) => allowed(tool.name)).length;
  Iterable<ConnectorTool> get tools sync* {
    yield* _tools;
    if (!readOnly && _selection != null) {
      final discovered = _tools.map((tool) => tool.name).toSet();
      for (final name in _selection!.difference(discovered).toList()..sort()) {
        yield ConnectorTool(name, 'Currently unavailable from the connector');
      }
    }
  }

  bool allowed(String name) =>
      readOnly ? savedAllowed(name) : (_selection?.contains(name) ?? true);
  bool savedAllowed(String name) => _baseline?.filter.allows(name) ?? false;
  bool get savedAllTools => _baseline?.filter.all ?? false;
  bool get _active => !_disposed && _routeActive();

  void _emit() {
    if (!_active) return;
    _notificationDepth++;
    try {
      notifyListeners();
    } finally {
      _notificationDepth--;
      if (_disposed && _notificationDepth == 0) super.dispose();
    }
  }

  void chooseAll(bool all) {
    if (!canEdit || allTools == all) return;
    if (all) {
      _lastSelection = _selection!;
      _selection = null;
    } else {
      _selection = Set.of(_lastSelection);
    }
    _emit();
  }

  void chooseTool(String name, bool enabled) {
    if (!canEdit || _selection == null) return;
    if (enabled) {
      _selection!.add(name);
    } else {
      _selection!.remove(name);
    }
    _emit();
  }

  Future<void> load() async {
    if (!_active || !canReview) return;
    final alreadyOpen = ready;
    _profile.server.retain();
    _phase = McpToolAccessPhase.reading;
    _error = null;
    _emit();
    try {
      if (!_active) return;
      final current = await _read(allowReadOnly: true);
      if (!_active) return;
      final result = await _profile.probeConnector(
        name,
        refresh: alreadyOpen,
        canDispatch: () => _active,
        onDispatched: () {},
      );
      if (!_active) return;
      final probe = ConnectorProbe.decode(
        result,
        (error) => mcpErrorMessage(error, summary: 'Could not load tools.'),
      );
      if (probe.failure case final failure?) {
        throw AdministrationFailure(failure);
      }
      _baseline = current;
      _tools = probe.tools;
      _baselineSelection = current.filter.selection(probe.tools);
      if (!alreadyOpen) {
        _selection = current.filter.all ? null : Set.of(_baselineSelection);
        _lastSelection = Set.of(_baselineSelection);
      }
      _reviewed = alreadyOpen;
      _needsReview = false;
    } on _UnavailableConnector catch (failure) {
      _error = _unavailable(failure, editing: alreadyOpen);
    } on AdministrationFailure catch (failure) {
      _error = failure.message;
    } catch (_) {
      _error = 'Could not load tool access. Try again.';
    } finally {
      _phase = McpToolAccessPhase.idle;
      _profile.server.release();
      _emit();
    }
  }

  Future<bool> save() async {
    if (!canSave) return false;
    final baseline = _baseline!;
    final selection = _selection?.toList()?..sort();
    _profile.server.retain();
    _phase = McpToolAccessPhase.saving;
    _error = null;
    _emit();
    var dispatched = false;
    var dispatchAllowed = true;
    try {
      if (!_active) return false;
      await _profile.requireProfile();
      if (!_active) return false;
      final current = await _read();
      if (!_active) return false;
      if (current.identity != baseline.identity ||
          current.revision != baseline.revision) {
        _requireReview(_changedMessage);
        return false;
      }
      final result = await _saveFilter(
        selection,
        () => dispatchAllowed && _active,
        () {
          dispatched = true;
          _profile.server.connectorInventory.invalidate(_profile.name);
        },
      );
      if (!_active ||
          result['ok'] != true ||
          result['name'] != name ||
          !result.containsKey('tools') ||
          !McpToolFilter.decode(result['tools']).matchesSelection(selection)) {
        throw const SettingsSaveUnconfirmed();
      }
      _profile.server.connectorInventory.invalidate(_profile.name);
      final saved = await _read(refreshInventory: true);
      if (!_active) return false;
      if (saved.identity != baseline.identity) {
        _requireReview(_changedMessage);
        return false;
      }
      if (!saved.filter.matchesSelection(selection)) {
        throw const SettingsSaveUnconfirmed();
      }
      _baseline = saved;
      _baselineSelection = saved.filter.selection(_tools);
      return true;
    } on _UnavailableConnector catch (failure) {
      _requireReview(_unavailable(failure, editing: true));
    } on SettingsWriteRejected catch (failure) {
      _error = failure.message;
    } catch (_) {
      if (dispatched) {
        _requireReview(
          'Could not confirm the save. Your selection is kept. '
          'Review the latest settings before saving again.',
        );
      } else {
        _error = 'Could not check the connector. Your selection is kept.';
      }
    } finally {
      dispatchAllowed = false;
      _phase = McpToolAccessPhase.idle;
      _profile.server.release();
      _emit();
    }
    return false;
  }

  Future<Map<String, dynamic>> _saveFilter(
    List<String>? selection,
    bool Function() canDispatch,
    void Function() onDispatched,
  ) async {
    try {
      return await _profile.server.ownedMutation(
        'PUT',
        'mcp/servers/${Uri.encodeComponent(name)}/tools',
        {'profile': _profile.name},
        {'include': selection},
        canDispatch,
        onDispatched,
      );
    } on DashboardHttpException catch (failure) {
      if (failure.statusCode == 404) throw _UnavailableConnector.removed;
      if (const {400, 401, 403, 422}.contains(failure.statusCode)) {
        throw SettingsWriteRejected(
          mcpErrorMessage(
            failure.serverMessage,
            summary: 'Hermes declined this tool selection.',
          ),
        );
      }
      rethrow;
    }
  }

  String get _displayName => '${name[0].toUpperCase()}${name.substring(1)}';
  String get _changedMessage =>
      '$_displayName changed while you were editing. Your selection is kept. '
      'Review the latest settings before saving.';

  void _requireReview(String message) {
    _needsReview = true;
    _error = message;
  }

  String _unavailable(_UnavailableConnector reason, {required bool editing}) {
    if (reason == _UnavailableConnector.removed) {
      return editing
          ? '$_displayName was removed while you were editing. Your selection is kept.'
          : '$_displayName is no longer available in this profile.';
    }
    return editing
        ? '$_displayName can no longer be edited here. Your selection is kept.'
        : '$_displayName is managed outside this profile’s editable settings.';
  }

  Future<_ConnectorPolicy> _read({
    bool refreshInventory = false,
    bool allowReadOnly = false,
  }) async {
    final inventory = await (refreshInventory
        ? _profile.server.connectorInventory.refresh(_profile.name)
        : _profile.read('mcp/servers'));
    final connector = ProfileConnector.decodeList(
      inventory,
    ).where((row) => row.name == name).firstOrNull;
    if (connector == null) throw _UnavailableConnector.removed;
    final summary = (inventory['servers'] as List).whereType<Map>().firstWhere(
      (row) => row['name'] == name,
    );
    if (!summary.containsKey('tools')) {
      throw const FormatException('Missing MCP tool policy');
    }
    final filter = McpToolFilter.decode(summary['tools']);
    final config = await _profile.read('config', {'include_defaults': 'false'});
    if (connector.plugin != null) {
      final plugins = config['plugins'];
      final overrides = plugins is Map ? plugins['mcp_tools'] : null;
      final override = overrides is Map ? overrides[name] : null;
      if (override != null && override is! Map) {
        throw const FormatException('Invalid plugin MCP tool policy');
      }
      final identity = Map<String, dynamic>.from(summary)..remove('tools');
      return _ConnectorPolicy(
        _fingerprint(identity),
        _fingerprint([override, summary['tools']]),
        filter,
      );
    }
    final servers = config['mcp_servers'];
    final entry = servers is Map ? servers[name] : null;
    if (entry is! Map<String, dynamic>) {
      if (allowReadOnly) return _ConnectorPolicy.readOnly(filter);
      throw _UnavailableConnector.managed;
    }
    final rawTools = entry['tools'];
    final identity = {...entry}..remove('tools');
    if (rawTools is Map<String, dynamic>) {
      identity['tools'] = {...rawTools}
        ..remove('include')
        ..remove('exclude');
      if ((identity['tools'] as Map).isEmpty) identity.remove('tools');
    }
    return _ConnectorPolicy(
      _fingerprint(identity),
      _fingerprint([rawTools, summary['tools']]),
      filter,
    );
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_notificationDepth == 0) super.dispose();
  }
}

enum _UnavailableConnector { removed, managed }

final class _ConnectorPolicy {
  const _ConnectorPolicy(this.identity, this.revision, this.filter);
  const _ConnectorPolicy.readOnly(this.filter)
    : identity = null,
      revision = null;
  final Digest? identity, revision;
  final McpToolFilter filter;
  bool get readOnly => identity == null;
}

Digest _fingerprint(Object? value) =>
    sha256.convert(utf8.encode(jsonEncode(_canonicalJson(value))));

Object? _canonicalJson(Object? value) => switch (value) {
  Map<String, dynamic>() => {
    for (final key in value.keys.toList()..sort())
      key: _canonicalJson(value[key]),
  },
  List() => value.map(_canonicalJson).toList(),
  _ => value,
};

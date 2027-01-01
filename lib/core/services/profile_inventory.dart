part of 'administration_repository.dart';

/// One independent read. A failed recheck preserves display data, but cannot
/// establish readiness. An edit supersedes any earlier read, even if it ends last.
final class InventoryRead<T extends Object> extends ChangeNotifier {
  InventoryRead._(this._server, this._read, [this._onAccepted]);
  final AdministrationRepository _server;
  final Future<T> Function() _read;
  final void Function(T, DateTime)? _onAccepted;
  T? _value;
  T? get value => _value;
  DateTime? _checkedAt;
  DateTime? get checkedAt => _checkedAt;
  String? _error;
  String? get error => _error;
  bool _retryable = false;
  bool get retryable => _retryable;
  Future<void>? _pending;
  bool get loading => _pending != null;
  bool _invalid = true;
  bool get verified =>
      !_invalid && !loading && _error == null && _value != null;

  bool get _fresh {
    if (!verified) return false;
    final age = _server._inventoryClock().difference(_checkedAt!);
    return !age.isNegative && age < const Duration(minutes: 30);
  }

  void _accept(T value) {
    final at = _server._inventoryClock();
    _value = value;
    _checkedAt = at;
    _invalid = false;
    _error = null;
    _retryable = false;
    _onAccepted?.call(value, at);
    if (!loading) notifyListeners();
  }

  void invalidate() {
    _invalid = true;
    _pending = null;
    notifyListeners();
  }

  Future<void> load({bool force = false}) {
    if (_pending case final pending?) return pending;
    if (_server._closing || _server._closed || (!force && _fresh)) {
      return Future.value();
    }
    final done = Completer<void>();
    _pending = done.future;
    _server.retain();
    _error = null;
    _retryable = false;
    notifyListeners();
    unawaited(_run(done));
    return done.future;
  }

  Future<void> _run(Completer<void> done) async {
    try {
      final result = await _read();
      if (_pending != done.future) return;
      _accept(result);
    } catch (failure) {
      if (_pending != done.future) return;
      _error = administrationError(failure);
      _retryable = isTemporaryWorkspaceFailure(failure);
    } finally {
      if (_pending == done.future) {
        _pending = null;
        notifyListeners();
      }
      done.complete();
      _server.release();
    }
  }
}

/// Connection-owned display metadata for one canonical profile. Editors keep
/// their own authority, configuration reads, drafts and operation lifetimes.
final class ProfileInventory {
  ProfileInventory._(this._profile) {
    _profile.server.connectorInventory.addListener(_syncConnectors);
  }

  // MCP readbacks also originate in dedicated editors and Health. Reuse the
  // validated membership and let ConnectorInventory own mutation fencing.
  void _syncConnectors() {
    if (connectors.loading) return;
    final next = _profile.server.connectorInventory.observations[_profile.name];
    if (identical(next, connectors.value)) return;
    if (next == null) {
      if (connectors.verified) connectors.invalidate();
      return;
    }
    connectors._accept(next);
  }

  final ProfileAdministration _profile;
  InventoryRead<T> _source<T extends Object>(
    Future<T> Function() read, {
    void Function(T, DateTime)? onAccepted,
  }) => InventoryRead<T>._(_profile.server, read, onAccepted);

  static Map<String, dynamic> _sanitizeProviders(
    Map<String, dynamic> response,
  ) {
    final seen = <String>{};
    final rows = <Map<String, dynamic>>[];
    for (final row in administrationRows(response['providers'])) {
      ProviderAccess.validateIdentity(row);
      final access = ProviderAccess(row);
      if (!seen.add(access.id)) {
        throw const FormatException('Duplicate provider');
      }
      final status = access.status;
      rows.add(
        Map.unmodifiable({
          'id': access.id,
          'name': access.name,
          if (row['flow'] is String) 'flow': row['flow'],
          'status': Map<String, dynamic>.unmodifiable({
            if (status['logged_in'] is bool) 'logged_in': status['logged_in'],
            if (status['expired'] is bool) 'expired': status['expired'],
            if (status['has_refresh_token'] is bool)
              'has_refresh_token': status['has_refresh_token'],
            if (status['inherited'] is bool) 'inherited': status['inherited'],
            if (status['error'] != null) 'error': true,
            if (status['source_label'] is String)
              'source_label': status['source_label'],
            if (access.accessExpiresAt case final date?)
              'expires_at': date.toIso8601String(),
            if (access.refreshExpiresAt case final date?)
              'refresh_token_expires_at': date.toIso8601String(),
          }),
        }),
      );
    }
    return Map<String, dynamic>.unmodifiable({
      'providers': List.unmodifiable(rows),
    });
  }

  /// Accepts a fresh validated `providers/oauth` response read by another
  /// route (such as Provider detail) so Health and shared
  /// connection summaries see recovery without issuing a duplicate request.
  void acceptProviders(Map<String, dynamic> response) {
    if (_profile.server._closed) return;
    final sanitized = _sanitizeProviders(response);
    providers._accept(sanitized);
  }

  late final providers = _source(
    () async => _sanitizeProviders(await _profile.read('providers/oauth')),
    onAccepted: (data, at) =>
        _profile.server._notifyProviderAccess(_profile.name, data, at),
  );

  late final hosted = _source(() => _profile.readHostedAccounts());

  late final connectors = _source(() async {
    final inventory = _profile.server.connectorInventory;
    await inventory.refresh(_profile.name);
    final result = inventory.observations[_profile.name];
    if (result == null) throw StateError('Connector inventory changed');
    return result;
  });

  late final messaging = _source(() async {
    final response = await _profile.read('messaging/platforms');
    if (response['platforms'] is! List) {
      throw const FormatException('Invalid platforms');
    }
    return MessagingPlatformsSnapshot.fromJson(
      response,
      includeSettings: false,
    );
  });

  late final quota = _source(() async {
    final payload = await _profile.read('model/options');
    final onDemand = ProviderQuotaSnapshot.hasOnDemandProviders(payload)
        ? await _profile
              .optionalRead('model/options', const {'picker_usage': '1'})
              .timeout(const Duration(seconds: 6), onTimeout: () => null)
        : null;
    final merged = ProviderQuotaSnapshot.mergeOnDemandPayload(
      payload,
      onDemand,
    );
    var decoded = AppConnectionQuotaWindow.decodeModelOptions(merged);
    if (ProviderQuotaSnapshot.needsColdCacheWarmup(
      merged,
      hasDecodedAny: decoded.isNotEmpty,
    )) {
      await Future<void>.delayed(_profile.server._coldQuotaWarmupDelay);
      final warmed = await _profile
          .optionalRead('model/options')
          .timeout(const Duration(seconds: 6), onTimeout: () => null);
      if (warmed != null) {
        decoded = {
          ...decoded,
          ...AppConnectionQuotaWindow.decodeModelOptions(warmed),
        };
      }
    }
    return Map<String, AppConnectionQuotaWindow>.unmodifiable(decoded);
  });

  late final model = _source(() async {
    final selected = ConfiguredModel.fromInfo(
      await _profile.read('model/info'),
    );
    return Map<String, dynamic>.unmodifiable({
      'provider': selected.provider,
      'model': selected.model,
    });
  });
  late final skills = _capabilities('skills');
  late final tools = _capabilities('tools/toolsets');
  InventoryRead<Map<String, dynamic>> _capabilities(String path) =>
      _source(() async {
        final response = await _profile.read(path);
        return Map<String, dynamic>.unmodifiable({
          'data': List.unmodifiable([
            for (final row in administrationRows(response['data']))
              Map<String, dynamic>.unmodifiable({
                for (final key in ['name', 'label'])
                  if (row[key] is String) key: row[key],
                for (final key in ['enabled', 'configured'])
                  if (row[key] is bool) key: row[key],
              }),
          ]),
        });
      });

  late final overview = Map<String, InventoryRead<Object>>.unmodifiable({
    'model': model,
    'skills': skills,
    'tools': tools,
    'access': providers,
    'connectors': connectors,
  });
  late final sources =
      Map<AppConnectionKind, InventoryRead<Object>>.unmodifiable({
        AppConnectionKind.provider: providers,
        AppConnectionKind.hostedApp: hosted,
        AppConnectionKind.mcpServer: connectors,
        AppConnectionKind.messaging: messaging,
      });

  Future<void> loadConnections({bool force = false}) async {
    await Future.wait([
      for (final source in sources.values) source.load(force: force),
      quota.load(force: force),
    ]);
  }

  Future<void> warmUp({bool Function()? stillActive}) async {
    final connections = loadConnections();
    // Give the lightweight provider and MCP reads priority, without queuing
    // model and tool summaries behind the much slower messaging response.
    await Future.wait([providers._pending, connectors._pending].nonNulls);
    if (!_profile.server._closing && (stillActive == null || stillActive())) {
      await Future.wait([
        model.load(),
        skills.load(),
        tools.load(),
        ConnectionCustomIconStore.shared.refresh(_profile.server),
      ]);
    }
    await connections;
  }

  RetainedMemoryGraph? _cachedMemoryGraph;
  DateTime? _cachedMemoryGraphAt;
  MemoryLayersSnapshot? _cachedMemoryLayers;
  final _cachedMemoryProviderConfigs = <String, MemoryProviderConfig>{};
  String? _cachedConfiguredMemoryProvider;

  RetainedMemoryGraph? get cachedMemoryGraph => _cachedMemoryGraph;
  DateTime? get cachedMemoryGraphAt => _cachedMemoryGraphAt;
  MemoryLayersSnapshot? get cachedMemoryLayers => _cachedMemoryLayers;
  Map<String, MemoryProviderConfig> get cachedMemoryProviderConfigs =>
      Map.unmodifiable(_cachedMemoryProviderConfigs);
  String? get cachedConfiguredMemoryProvider =>
      _cachedConfiguredMemoryProvider;

  void noteConfigMemoryProvider(Map<String, dynamic> config) {
    if (_profile.server._closed) return;
    final memory = config['memory'];
    if (memory is! Map) return;
    final raw = memory['provider'];
    if (raw is String) {
      _cachedConfiguredMemoryProvider = normalizeExternalMemoryProvider(raw);
    }
  }

  void cacheMemoryGraph(RetainedMemoryGraph graph, DateTime checkedAt) {
    if (_profile.server._closed) return;
    _cachedMemoryGraph = graph;
    _cachedMemoryGraphAt = checkedAt;
  }

  void cacheMemoryLayers(
    MemoryLayersSnapshot snapshot,
    Map<String, MemoryProviderConfig> providerConfigs,
  ) {
    if (_profile.server._closed) return;
    _cachedMemoryLayers = snapshot;
    _cachedConfiguredMemoryProvider = snapshot.effectiveExternalProvider;
    _cachedMemoryProviderConfigs
      ..clear()
      ..addAll(providerConfigs);
  }

  void _dispose() {
    _profile.server.connectorInventory.removeListener(_syncConnectors);
    _cachedMemoryGraph = null;
    _cachedMemoryGraphAt = null;
    _cachedMemoryLayers = null;
    _cachedConfiguredMemoryProvider = null;
    _cachedMemoryProviderConfigs.clear();
    for (final source in {...sources.values, ...overview.values, quota}) {
      source.dispose();
    }
  }
}

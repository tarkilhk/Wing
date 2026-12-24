import 'package:flutter/foundation.dart' show ChangeNotifier;
import '../models/app_connections.dart';
import '../models/hosted_connector_accounts.dart';
import '../models/messaging_platforms.dart';
import '../models/provider_access.dart';
import '../models/provider_inventory.dart';
import '../models/subscription_quota.dart';
import 'installed_wing_client_identity.dart';
import 'profile_model_catalog.dart';
import 'connector_inventory.dart';
import 'models_dev_pricing.dart';
import 'usage_analytics.dart';
import 'skill_reader_session.dart';
import '../models/skill_reader.dart';
import 'connection_access.dart';
import 'bot_display_client.dart';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../models/hermes_profile.dart';
import '../models/administration_operation.dart';
import '../models/memory_layers.dart';
import '../models/model_choice.dart';
import '../models/retained_memory.dart';
import '../models/settings_edit.dart';
import '../models/profile_identity_edit.dart';
import 'connection_manager.dart';
import 'profile_gateway.dart';
import 'provider_console.dart';
import 'profiles_repository.dart';
import 'profile_identity_repository.dart';
import 'server_connection_status.dart';
import 'workspace_connection_failure.dart';
import 'ws_client.dart';

part 'profile_inventory.dart';

typedef AdministrationRequest =
    Future<Map<String, dynamic>> Function(
      String method,
      String endpoint,
      Map<String, String> query,
      Map<String, dynamic>? body,
    );

typedef AdministrationSettingsWrite =
    Future<Map<String, dynamic>> Function(
      String profile,
      Map<String, dynamic> patch,
      bool Function() canDispatch,
      void Function() onDispatched,
    );

typedef AdministrationMutation =
    Future<Map<String, dynamic>> Function(
      String method,
      String endpoint,
      Map<String, String> query,
      Map<String, dynamic> body,
      bool Function() canDispatch,
      void Function() onDispatched,
    );

typedef AdministrationBinaryDownload =
    Future<({Uint8List bytes, String? contentDisposition})> Function(
      String endpoint,
      Map<String, String> query,
    );

typedef AdministrationMultipartUpload =
    Future<Map<String, dynamic>> Function(
      String endpoint,
      Map<String, String> query, {
      required String fieldName,
      required Uint8List bytes,
      required String filename,
      Map<String, String> fields,
    });

/// Confirmed profile-scoped administration writes that can resolve or change
/// cached profile health observations. Producers publish only after a server
/// write or sign-in settles; Health decides which observations to re-read.
enum ProfileHealthMutation { providerAccess, modelSelection, toolSetup }

/// One connection, independent of the currently selected workspace.
/// Profile views capture an explicit canonical scope.
class AdministrationRepository {
  final _profileMutationListeners =
      <void Function(String profile, Set<ProfileHealthMutation> domains)>[];
  final _providerAccessListeners =
      <void Function(String profile, Map<String, dynamic> data, DateTime at)>[];

  void addProfileMutationListener(
    void Function(String profile, Set<ProfileHealthMutation> domains) listener,
  ) => _profileMutationListeners.add(listener);

  void removeProfileMutationListener(
    void Function(String profile, Set<ProfileHealthMutation> domains) listener,
  ) => _profileMutationListeners.remove(listener);

  void addProviderAccessListener(
    void Function(String profile, Map<String, dynamic> data, DateTime at)
    listener,
  ) => _providerAccessListeners.add(listener);

  void removeProviderAccessListener(
    void Function(String profile, Map<String, dynamic> data, DateTime at)
    listener,
  ) => _providerAccessListeners.remove(listener);

  void _notifyProviderAccess(
    String profile,
    Map<String, dynamic> data,
    DateTime at,
  ) {
    if (_closed) return;
    for (final listener in List.of(_providerAccessListeners)) {
      listener(profile, data, at);
    }
  }

  void notifyProfileMutation(
    String profile,
    Set<ProfileHealthMutation> domains,
  ) {
    if (_closed || domains.isEmpty) return;
    final inventory = _inventories[profile];
    if (domains.contains(ProfileHealthMutation.providerAccess)) {
      inventory?.providers.invalidate();
      inventory?.quota.invalidate();
    }
    if (domains.contains(ProfileHealthMutation.modelSelection)) {
      inventory?.model.invalidate();
    }
    if (domains.contains(ProfileHealthMutation.toolSetup)) {
      inventory?.tools.invalidate();
    }
    for (final listener in List.of(_profileMutationListeners)) {
      listener(profile, domains);
    }
  }

  final _inventories = <String, ProfileInventory>{};
  final _providerCliExtras =
      <String, Map<String, Map<String, Object?>>>{};
  final _hostedConnectorStatuses =
      <String, Map<String, HostedConnectorStatus>>{};
  final _hostedConnectorPolicies = <String, HostedConnectorPolicy>{};
  final _hostedConnectorListGenerations = <String, int>{};
  final _hostedConnectorPolicyGenerations = <String, int>{};
  final DateTime Function() _inventoryClock;
  ConnectorInventory? _connectorInventory;
  ConnectorInventory get connectorInventory =>
      _connectorInventory ??= ConnectorInventory(
        (name) => profile(name).read('mcp/servers'),
        (name) => profile(name).rpc('mcp.servers.status'),
      );
  late final _skillReader = SkillReaderRepository(
    (endpoint, query) => read(endpoint, query),
  );
  SkillReaderSession skillReader(SkillReaderTarget document, String profile) =>
      SkillReaderSession(
        repository: _skillReader,
        document: document,
        profile: profile,
        retain: retain,
        release: release,
      );
  final _modelCatalogs = <String, ProfileModelCatalog>{};
  UsageAnalyticsRepository? _usageAnalytics;
  UsageAnalyticsRepository get usageAnalytics {
    if (_closed) throw StateError('Administration connection is closed');
    return _usageAnalytics ??= UsageAnalyticsRepository(
      read: (name, endpoint, query) => profile(name).read(endpoint, query),
      apiPricing: _apiPricing ?? ModelsDevPricing.shared.load,
    );
  }

  ProfileModelCatalog _modelCatalog(String name) {
    if (_closed) {
      throw StateError('Administration connection is closed');
    }
    return _modelCatalogs.putIfAbsent(
      name,
      () => ProfileModelCatalog(
        scope: profile(name).scope,
        apiPricing: _apiPricing,
        read: ({required refresh, required explicitOnly}) async {
          final payload = await read('model/options', {
            'profile': name,
            if (refresh) 'refresh': '1',
            if (explicitOnly) 'explicit_only': '1',
          });
          if (!ProviderQuotaSnapshot.hasOnDemandProviders(payload)) {
            return payload;
          }
          final onDemand = await optionalRead('model/options', {
            'profile': name,
            'picker_usage': '1',
          }).timeout(const Duration(seconds: 5), onTimeout: () => null);
          return ProviderQuotaSnapshot.mergeOnDemandPayload(payload, onDemand);
        },
      ),
    );
  }

  void _closeModelCatalogs() {
    for (final owner in _modelCatalogs.values) {
      owner.close();
    }
    _modelCatalogs.clear();
  }

  final ApiPricingRead? _apiPricing;
  final String connectionId;
  final String connectionIdentity;
  final String connectionLabel;
  final AdministrationRequest request;
  final AdministrationSettingsWrite _settingsWrite;
  final AdministrationMutation ownedMutation;
  final ProfileGateway Function(String name) gateway;
  final ProviderConsoleCommand? providerCommand;
  final Future<BotDisplayClient> Function(String ticket)? displayConnect;
  final AdministrationBinaryDownload? downloadBytes;
  final AdministrationMultipartUpload? uploadMultipart;
  final void Function() _close;
  int _leases = 0;
  bool _closing = false;
  bool _closed = false;

  AdministrationRepository({
    ApiPricingRead? apiPricing,
    DateTime Function()? inventoryClock,
    Duration coldQuotaWarmupDelay = const Duration(milliseconds: 1400),
    required this.connectionId,
    required this.connectionIdentity,
    required this.connectionLabel,
    required this.request,
    required AdministrationSettingsWrite settingsWrite,
    required this.ownedMutation,
    required this.gateway,
    this.providerCommand,
    this.displayConnect,
    this.downloadBytes,
    this.uploadMultipart,
    void Function()? close,
  }) : // The named dependency is an injectable public seam.
       _inventoryClock = inventoryClock ?? DateTime.now,
       // ignore: prefer_initializing_formals
       _coldQuotaWarmupDelay = coldQuotaWarmupDelay,
       // ignore: prefer_initializing_formals
       _apiPricing = apiPricing,
       // ignore: prefer_initializing_formals
       _settingsWrite = settingsWrite,
       _close = close ?? _noop;
  final Duration _coldQuotaWarmupDelay;
  static void _noop() {}

  /// Only the write response can establish a definite rejection. A later
  /// readback refusal cannot undo an acknowledged write. All settings consumers
  /// share this classification while retaining their own edit/receipt lifetime.
  Future<Map<String, dynamic>> settingsWrite(
    String profile,
    Map<String, dynamic> patch,
    bool Function() canDispatch,
    void Function() onDispatched,
  ) async {
    try {
      return await _settingsWrite(profile, patch, canDispatch, onDispatched);
    } catch (error) {
      final refusal = SettingsWriteRejected.fromFailure(error);
      if (refusal != null) throw refusal;
      rethrow;
    }
  }

  factory AdministrationRepository.forConnection(
    ConnectionAccess access,
    String identity, {
    required ServerConnectionStatus connectionStatus,
    ProfileGatewayConnection? gatewayConnection,
    WingClientIdentityLoader loadClientIdentity =
        loadInstalledWingClientIdentity,
  }) {
    final connection = access.connection;
    final dashboard =
        gatewayConnection?.createDashboardReadClient() ??
        DashboardClient(
          host: connection.host,
          port: connection.dashboardPort,
          useHttps: connection.useHttps,
          pathPrefix: connection.dashboardPrefix ?? '',
          proxied: connection.dashboardProxied,
          username: connection.dashboardUsername,
          password: connection.dashboardPassword,
          dashboardOAuth: access.dashboardOAuth,
          requiresOAuth: connection.isCloud,
          gatewayHeaders: connection.gatewayHeaders,
          authentication: access.dashboardAuthentication,
        );
    final gateways = <String, ProfileGateway>{};
    final console = ProviderConsole.dashboard(
      dashboard,
      connection.gatewayHeaders,
    );
    return AdministrationRepository(
      apiPricing: ModelsDevPricing.shared.load,
      connectionId: connection.id,
      connectionIdentity: identity,
      connectionLabel: connection.label,
      providerCommand: console.run,
      displayConnect: (ticket) => BotDisplayClient.connect(
        connection.desktopGatewayUrl ?? dashboard.baseUrl,
        ticket,
        connection.gatewayHeaders,
      ),
      downloadBytes: (endpoint, query) async {
        final response = await connectionStatus.observeAccess(
          () => dashboard
              .apiGetBytes(
                endpoint,
                queryParameters: query.isEmpty ? null : query,
              )
              .timeout(const Duration(seconds: 90)),
        );
        return (
          bytes: response.bodyBytes,
          contentDisposition: response.headers['content-disposition'],
        );
      },
      uploadMultipart:
          (
            endpoint,
            query, {
            required fieldName,
            required bytes,
            required filename,
            fields = const {},
          }) => connectionStatus.observeAccess(
            () => dashboard.apiPostMultipart(
              endpoint,
              queryParameters: query.isEmpty ? null : query,
              fieldName: fieldName,
              bytes: bytes,
              filename: filename,
              fields: fields,
              timeout: const Duration(seconds: 90),
            ),
          ),
      ownedMutation:
          (method, endpoint, query, body, canDispatch, onDispatched) async {
            var dispatchAllowed = true;
            bool active() => dispatchAllowed && canDispatch();
            try {
              return await connectionStatus.observeAccess(
                () => dashboard.apiWriteOwned(
                  method,
                  Uri.parse(
                    endpoint,
                  ).replace(queryParameters: query).toString(),
                  body: body,
                  canDispatch: active,
                  onDispatched: onDispatched,
                  timeout: const Duration(seconds: 45),
                ),
              );
            } finally {
              // A timed-out authentication future may still finish. Its command
              // loses physical dispatch authority as soon as this call settles.
              dispatchAllowed = false;
            }
          },
      settingsWrite: (profile, patch, canDispatch, onDispatched) {
        final path = Uri(
          path: 'config',
          queryParameters: {'profile': profile},
        ).toString();
        var dispatchAllowed = true;
        bool active() => dispatchAllowed && canDispatch();
        return connectionStatus
            .observeAccess(
              () => dashboard.apiWriteOwned(
                'PUT',
                path,
                body: {'profile': profile, 'config': patch},
                canDispatch: active,
                onDispatched: onDispatched,
                timeout: const Duration(seconds: 45),
              ),
            )
            .whenComplete(() => dispatchAllowed = false);
      },
      request: (method, endpoint, query, body) async {
        if (endpoint.startsWith('cron/')) {
          return connectionStatus.observeAccess(
            () => dashboard.cronRequest(method, endpoint, query, body),
          );
        }
        final path = Uri.parse(
          endpoint,
        ).replace(queryParameters: query.isEmpty ? null : query).toString();
        const writeTimeout = Duration(seconds: 45);
        final Future<Map<String, dynamic>> response = switch (method) {
          'GET' =>
            dashboard
                .apiGet(endpoint, queryParameters: query)
                .timeout(dashboard.readTimeoutFor(endpoint)),
          'POST' => dashboard.apiPost(path, body: body, timeout: writeTimeout),
          'PUT' => dashboard.apiPut(path, body: body, timeout: writeTimeout),
          'PATCH' => dashboard.apiPatch(
            path,
            body: body ?? {},
            timeout: writeTimeout,
          ),
          'DELETE' => dashboard.apiDeleteResult(
            path,
            body: body,
            timeout: writeTimeout,
          ),
          _ => throw ArgumentError('Unsupported administration request'),
        };
        return connectionStatus.observeAccess(() => response);
      },
      gateway: (name) => gateways.putIfAbsent(name, () {
        final scope = WorkspaceScope(
          connectionId: connection.id,
          connectionIdentity: identity,
          profileName: name,
        );
        final gateway = gatewayConnection != null
            ? gatewayConnection.createSharedRpc(scope)
            : ProfileGateway.forConnection(
                access,
                scope,
                loadClientIdentity: loadClientIdentity,
              );
        return gateway
          ..connectionStatus = connectionStatus
          ..reportsLiveChat = false;
      }),
      close: () {
        for (final gateway in gateways.values) {
          gateway.close();
        }
        dashboard.close();
        console.close();
      },
    );
  }

  void retain() {
    if (_closed) {
      throw StateError('Administration connection is closed');
    }
    _leases++;
  }

  void release() {
    _leases--;
    if (_closing && _leases == 0) {
      close();
    }
  }

  void close() {
    _closing = true;
    if (_leases == 0 && !_closed) {
      _closed = true;
      _profileMutationListeners.clear();
      _providerAccessListeners.clear();
      for (final inventory in _inventories.values) {
        inventory._dispose();
      }
      _inventories.clear();
      _providerCliExtras.clear();
      _hostedConnectorStatuses.clear();
      _hostedConnectorPolicies.clear();
      _hostedConnectorListGenerations.clear();
      _hostedConnectorPolicyGenerations.clear();
      _usageAnalytics?.close();
      _connectorInventory?.dispose();
      _closeModelCatalogs();
      _close();
    }
  }

  Future<Map<String, dynamic>> read(
    String endpoint, [
    Map<String, String> query = const {},
  ]) => _retry(
    () => request('GET', endpoint, query, null),
    isTemporaryWorkspaceFailure,
  );

  /// Optional single-attempt read for progressive-enhancement plugin routes.
  /// Returns `null` when unavailable (for example HTTP 404/405 when the
  /// optional plugin is not installed) without retries or surfaced errors.
  Future<Map<String, dynamic>?> optionalRead(
    String endpoint, [
    Map<String, String> query = const {},
  ]) async {
    if (_closed) return null;
    try {
      return await request('GET', endpoint, query, null);
    } catch (_) {
      return null;
    }
  }

  /// Diagnostic starts have no idempotency key in stock Hermes. Only retry
  /// failures known to precede delivery; a timeout/reset may hide a real run.
  Future<AdministrationAction> startDiagnostic(
    String endpoint, {
    required bool Function() isActive,
  }) async {
    if (!{'ops/doctor', 'ops/security-audit'}.contains(endpoint)) {
      throw ArgumentError('Unknown diagnostic');
    }
    retain();
    var authority = true;
    bool active() => authority && !_closed && isActive();
    try {
      final receipt = await _retry(
        () async {
          if (!active()) {
            throw const AdministrationFailure('Diagnostic start canceled.');
          }
          return ownedMutation(
            'POST',
            endpoint,
            const {},
            const {},
            active,
            _noop,
          );
        },
        _diagnosticWasNotSent,
        isActive: active,
      );
      try {
        if (receipt['ok'] != true) {
          throw const FormatException('Unacknowledged diagnostic');
        }
        return AdministrationAction.fromJson(receipt);
      } on FormatException {
        throw const AdministrationFailure(
          'Operation started, but tracking is unavailable. Refresh its result.',
        );
      }
    } finally {
      authority = false;
      release();
    }
  }

  Future<T> _retry<T>(
    Future<T> Function() operation,
    bool Function(Object) retryable, {
    bool Function()? isActive,
  }) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await operation();
      } catch (error) {
        if (attempt == 2 ||
            !retryable(error) ||
            _closed ||
            isActive?.call() == false) {
          rethrow;
        }
        await Future<void>.delayed(Duration(seconds: 1 << attempt));
        if (_closed || isActive?.call() == false) {
          rethrow;
        }
      }
    }
  }

  Future<ProfileDiscovery> discover() =>
      ProfilesRepository((endpoint) => read(endpoint)).discover();

  ProfileAdministration profile(String name) {
    if (!HermesProfile.isCanonicalName(name) || name == 'current') {
      throw ArgumentError('An explicit canonical profile is required');
    }
    return ProfileAdministration._(this, name);
  }
}

class ProfileAdministration {
  final AdministrationRepository server;
  final String name;
  ProfileAdministration._(this.server, this.name);
  String get label => '${server.connectionLabel} / $name';
  WorkspaceScope get scope => WorkspaceScope(
    connectionId: server.connectionId,
    connectionIdentity: server.connectionIdentity,
    profileName: name,
  );
  ProfileGateway get gateway => server.gateway(name);
  ProfileInventory get inventory {
    if (server._closed) throw StateError('Administration connection is closed');
    return server._inventories.putIfAbsent(
      name,
      () => ProfileInventory._(this),
    );
  }

  ProfileInventory? get maybeInventory => server._closed ? null : inventory;

  ProfileModelCatalog get modelCatalog => server._modelCatalog(name);

  Future<Map<String, dynamic>> read(
    String endpoint, [
    Map<String, String> query = const {},
  ]) async {
    final result = await server.read(endpoint, {...query, 'profile': name});
    if (endpoint == 'providers/oauth') {
      _captureProviderCliExtras(result);
    }
    return result;
  }

  void _captureProviderCliExtras(Map<String, dynamic> response) {
    final raw = response['providers'];
    if (raw is! List) return;
    final byId = <String, Map<String, Object?>>{};
    for (final row in raw) {
      if (row is! Map) continue;
      final id = row['id'];
      if (id is! String || id.trim().isEmpty) continue;
      final extras = <String, Object?>{};
      if (row['cli_missing'] is String &&
          (row['cli_missing'] as String).trim().isNotEmpty) {
        extras['cli_missing'] = (row['cli_missing'] as String).trim();
      }
      if (row['cli_login'] is Map) {
        extras['cli_login'] = Map<String, Object?>.unmodifiable({
          'accounts': (row['cli_login'] as Map)['accounts'] == true,
        });
      }
      if (extras.isNotEmpty) {
        byId[id] = Map<String, Object?>.unmodifiable(extras);
      }
    }
    if (!server._closed) {
      server._providerCliExtras[name] = Map.unmodifiable(byId);
    }
  }

  Map<String, Object?>? providerCliExtrasFor(String providerId) =>
      server._providerCliExtras[name]?[providerId];

  Map<String, HostedConnectorStatus>? get cachedHostedConnectorStatuses =>
      server._hostedConnectorStatuses[name];

  HostedConnectorPolicy? get cachedHostedConnectorPolicy =>
      server._hostedConnectorPolicies[name];

  Future<Map<String, dynamic>?> optionalRead(
    String endpoint, [
    Map<String, String> query = const {},
  ]) => server.optionalRead(endpoint, {...query, 'profile': name});

  Future<
    ({List<HostedConnector> catalog, List<HostedConnectorAccount> accounts})
  >
  readHostedAccounts({bool includePolicy = true}) async {
    final values = await Future.wait([
      rpc('connectors.catalog'),
      rpc('connectors.accounts'),
    ]);
    final catalog = HostedConnector.decode(values[0]);
    final accounts = HostedConnectorAccount.decode(values[1]);
    if (includePolicy && accounts.any((row) => !row.disabled && row.active)) {
      await _readHostedPolicyBestEffort();
    }
    return (catalog: catalog, accounts: accounts);
  }

  int _nextConnectorListGeneration() =>
      server._hostedConnectorListGenerations[name] =
          (server._hostedConnectorListGenerations[name] ?? 0) + 1;

  int _nextConnectorPolicyGeneration() =>
      server._hostedConnectorPolicyGenerations[name] =
          (server._hostedConnectorPolicyGenerations[name] ?? 0) + 1;

  Future<void> _readHostedPolicyBestEffort() async {
    try {
      await Future.wait<Object>([
        readHostedConnectorList(),
        readHostedConnectorPolicy(),
      ]);
    } catch (_) {
      // Pre-v1.1.0 servers or profiles without connector policy stay usable.
    }
  }

  Future<HostedConnectorList> readHostedConnectorList() async {
    final generation = _nextConnectorListGeneration();
    final result = await rpc('connectors.list', {
      'owner': {'type': 'account'},
    });
    final list = HostedConnectorList.decode(result);
    if (!server._closed &&
        list.available &&
        server._hostedConnectorListGenerations[name] == generation) {
      server._hostedConnectorStatuses[name] = list.bySlug;
    }
    return list;
  }

  Future<HostedConnectorPolicy> readHostedConnectorPolicy() async {
    final generation = _nextConnectorPolicyGeneration();
    final result = await rpc('connectors.policy.get');
    final policy = HostedConnectorPolicy.decode(result);
    if (!server._closed &&
        server._hostedConnectorPolicyGenerations[name] == generation) {
      server._hostedConnectorPolicies[name] = policy;
    }
    return policy;
  }

  Future<HostedConnectorPolicyUpdate> setHostedConnectorEnabled(
    String connector, {
    required bool enabled,
    required String expectedRevision,
  }) async {
    final generation = _nextConnectorPolicyGeneration();
    _nextConnectorListGeneration();
    final result = await rpc('connectors.policy.set', {
      'change': {
        'type': 'connector',
        'connector': connector,
        'enabled': enabled,
      },
      'expected_revision': expectedRevision,
    }, true);
    final updated = HostedConnectorPolicyUpdate.decode(result);
    if (!server._closed &&
        server._hostedConnectorPolicyGenerations[name] == generation) {
      server._hostedConnectorPolicies[name] = HostedConnectorPolicy(
        revision: updated.revision,
        effectiveMode: updated.effectiveMode,
      );
    }
    return updated;
  }

  /// Single profile-scoped owner for per-agent hosted connector policy toggles
  /// (`connectors.policy.set`) and `POLICY_CONFLICT` reconciliation.
  ///
  /// Generation counters fence overlapping full-list/policy reads so an older
  /// read cannot overwrite newer reconciled state. State is marked verified on
  /// conflict only when both authoritative reconciliation reads succeed.
  Future<HostedConnectorPolicyToggleResult> toggleHostedConnectorWithReconcile(
    String connector, {
    required bool enabled,
    HostedConnectorPolicy? currentPolicy,
    bool Function()? canDispatch,
  }) async {
    bool active() => !server._closed && (canDispatch?.call() ?? true);
    server.retain();
    var dispatched = false, acknowledged = false;
    try {
      var policy = currentPolicy ?? cachedHostedConnectorPolicy;
      if (policy == null) {
        policy = await readHostedConnectorPolicy();
        if (!active()) {
          return const HostedConnectorPolicyToggleResult.retired();
        }
      }
      await requireProfile();
      if (!active()) {
        return const HostedConnectorPolicyToggleResult.retired();
      }
      await gateway.connect();
      if (!active()) {
        return const HostedConnectorPolicyToggleResult.retired();
      }
      // Fence any earlier overlapping list/policy reads before dispatch.
      final policyGeneration = _nextConnectorPolicyGeneration();
      _nextConnectorListGeneration();
      dispatched = true;
      final result = await gateway.call('connectors.policy.set', {
        'change': {
          'type': 'connector',
          'connector': connector,
          'enabled': enabled,
        },
        'expected_revision': policy.revision,
      });
      if (result['ok'] == false) {
        throw AdministrationFailure.rejected(result);
      }
      final updated = HostedConnectorPolicyUpdate.decode(result);
      acknowledged = true;
      final nextPolicy = HostedConnectorPolicy(
        revision: updated.revision,
        effectiveMode: updated.effectiveMode,
      );
      if (!server._closed &&
          server._hostedConnectorPolicyGenerations[name] == policyGeneration) {
        server._hostedConnectorPolicies[name] = nextPolicy;
      }
      final list = await readHostedConnectorList();
      return HostedConnectorPolicyToggleResult(
        succeeded: true,
        verified: true,
        conflict: false,
        reconciled: false,
        policy: cachedHostedConnectorPolicy ?? nextPolicy,
        connectorStatuses: list.available
            ? list.bySlug
            : cachedHostedConnectorStatuses,
      );
    } catch (failure) {
      final reason = failure is JsonRpcError ? failure.reason : null;
      if (!acknowledged && reason == 'POLICY_CONFLICT') {
        try {
          final refreshed = await Future.wait<Object>([
            readHostedConnectorPolicy(),
            readHostedConnectorList(),
          ]);
          final latestPolicy = refreshed[0] as HostedConnectorPolicy;
          final latestList = refreshed[1] as HostedConnectorList;
          if (!latestList.available) {
            throw const FormatException('Hosted connector list unavailable');
          }
          return HostedConnectorPolicyToggleResult(
            succeeded: false,
            verified: true,
            conflict: true,
            reconciled: true,
            policy: latestPolicy,
            connectorStatuses: latestList.bySlug,
            error:
                'App access changed elsewhere. The latest state is loaded — try again.',
          );
        } catch (_) {
          return const HostedConnectorPolicyToggleResult(
            succeeded: false,
            verified: false,
            conflict: true,
            reconciled: false,
            error:
                'App access changed elsewhere, and refreshing the latest state failed. Refresh before trying again.',
          );
        }
      }
      final rejected =
          !acknowledged &&
          failure is JsonRpcError &&
          const {
            'INVALID_PARAMS',
            'INVALID_POLICY',
            'NEEDS_NOUS_AUTH',
            'NOT_OWNER',
            'CONNECTOR_NOT_FOUND',
            'FORBIDDEN_SCOPE',
            'ORG_REQUIRED',
            'ORG_ACCESS_DENIED',
            'POLICY_UNAVAILABLE',
          }.contains(reason);
      final verified = !dispatched || rejected;
      final error = switch (reason) {
        'NEEDS_NOUS_AUTH' => 'Sign in to Nous for this profile, then retry.',
        'NOT_OWNER' || 'FORBIDDEN_SCOPE' || 'ORG_ACCESS_DENIED' =>
          'This profile cannot change app access for this organization.',
        'ORG_REQUIRED' =>
          'Select an organization in your Nous account before continuing.',
        _ =>
          verified
              ? administrationError(failure)
              : 'The result could not be confirmed. Refresh before trying again.',
      };
      return HostedConnectorPolicyToggleResult(
        succeeded: false,
        verified: verified,
        conflict: false,
        reconciled: false,
        error: error,
      );
    } finally {
      server.release();
    }
  }

  Future<List<ProviderCliAccount>> readCliLoginAccounts(
    String providerId,
  ) async {
    final result = await read(
      'providers/oauth/${Uri.encodeComponent(providerId)}/accounts',
    );
    return ProviderCliAccount.decode(result);
  }

  Future<void> removeCliLoginAccount(
    String providerId,
    String entryId, {
    required bool Function() canDispatch,
    required void Function() onDispatched,
  }) async {
    await requireProfile();
    final result = await server.ownedMutation(
      'DELETE',
      'providers/oauth/${Uri.encodeComponent(providerId)}/accounts/${Uri.encodeComponent(entryId)}',
      {'profile': name},
      {'profile': name},
      canDispatch,
      onDispatched,
    );
    if (result['ok'] != true) {
      throw AdministrationFailure.rejected(result);
    }
    server.notifyProfileMutation(name, const {
      ProfileHealthMutation.providerAccess,
    });
  }

  Future<void> requireProfile() async {
    if ((await server.discover()).named(name) == null) {
      throw const AdministrationFailure(
        'This profile is no longer available. Your edits are kept.',
      );
    }
  }

  /// A probe does not edit configuration. Keep `ok: false` as an observation
  /// instead of treating it as a rejected settings write.
  Future<Map<String, dynamic>> probeConnector(
    String connector, {
    required bool refresh,
    required bool Function() canDispatch,
    required void Function() onDispatched,
  }) => server.ownedMutation(
    'POST',
    'mcp/servers/${Uri.encodeComponent(connector)}/test',
    {'profile': name, if (refresh) 'refresh': 'true'},
    const {},
    canDispatch,
    onDispatched,
  );

  Future<Map<String, dynamic>> write(
    String method,
    String endpoint, [
    Map<String, dynamic> body = const {},
  ]) async {
    await requireProfile();
    final result = await server.request(
      method,
      endpoint,
      {'profile': name},
      {...body, 'profile': name},
    );
    if (result['ok'] == false && result['confirm_required'] != true) {
      throw AdministrationFailure.rejected(result);
    }
    return result;
  }

  Future<Map<String, dynamic>> rpc(
    String method, [
    Map<String, dynamic> params = const {},
    bool mutation = false,
  ]) async {
    if (mutation) {
      await requireProfile();
    }
    Future<Map<String, dynamic>> call() async {
      await gateway.connect();
      return gateway.call(method, params);
    }

    final result = method == 'setup.status'
        ? await server._retry(call, isTemporaryWorkspaceFailure)
        : await call();
    if (result['ok'] == false) {
      throw AdministrationFailure.rejected(result);
    }
    return result;
  }

  Future<Map<String, dynamic>> config() => read('config');

  ProfileIdentityRepository get _identity => ProfileIdentityRepository(
    name: name,
    read: (endpoint, query) => server.read(endpoint, query),
    write: server.ownedMutation,
  );

  Future<ProfileIdentityObservation> loadIdentity() => _identity.load();

  Future<ProfileIdentitySaveResult> saveIdentity(
    ProfileIdentityEditIntent intent, {
    required bool Function() canDispatch,
    required void Function(ProfileIdentityField) onDispatched,
  }) async {
    server.retain();
    try {
      return await _identity.save(
        intent,
        canDispatch: () => !server._closed && canDispatch(),
        onDispatched: onDispatched,
      );
    } finally {
      server.release();
    }
  }

  /// A typed sparse intent is rechecked against fresh config and canonical
  /// model/info before membership/authority fencing and owned HTTP dispatch.
  /// Stock has no expected-version/model write precondition: concurrent writes
  /// after this preflight remain possible and require authoritative readback.
  Future<Map<String, dynamic>> saveSettings(
    SettingsEditIntent intent, {
    required bool Function() canDispatch,
    required void Function() onDispatched,
    ConfiguredModel? expectedModel,
  }) async {
    var dispatchAllowed = true;
    bool active() =>
        // Closing drains existing retained operations, including queued autosaves.
        // Physical closure and this command's authority still forbid dispatch.
        dispatchAllowed && !server._closed && canDispatch();
    void checkActive() {
      if (!active()) {
        throw const SettingsEditRetired();
      }
    }

    checkActive();
    final latest = await config();
    checkActive();
    if (expectedModel != null) {
      final current = ConfiguredModel.fromInfo(await read('model/info'));
      checkActive();
      if (current.provider != expectedModel.provider ||
          current.model != expectedModel.model) {
        throw const AdministrationFailure(
          'The default model changed elsewhere. Reopen its reasoning and speed settings. Your edits are kept.',
        );
      }
    }
    final resolution = intent.resolve(latest);
    if (resolution.conflicts.isNotEmpty) {
      throw SettingsEditConflict(resolution.conflicts);
    }
    if (resolution.updates.isEmpty) {
      return latest;
    }
    final patch = <String, dynamic>{};
    for (final entry in resolution.updates.entries) {
      setSetting(patch, entry.key, entry.value);
    }
    await requireProfile();
    checkActive();
    var dispatched = false;
    void markDispatched() {
      if (dispatched) {
        return;
      }
      dispatched = true;
      onDispatched();
    }

    try {
      final response = await server.settingsWrite(
        name,
        patch,
        active,
        markDispatched,
      );
      if (response['ok'] == false) {
        throw const SettingsWriteRejected('The server rejected this change.');
      }
      if (response['ok'] != true) {
        throw const SettingsSaveUnconfirmed();
      }
      final saved = await config();
      for (final entry in resolution.updates.entries) {
        if (!sameSetting(setting(saved, entry.key), entry.value)) {
          throw const SettingsSaveUnconfirmed();
        }
      }
      if (expectedModel != null) {
        final current = ConfiguredModel.fromInfo(await read('model/info'));
        if (current.provider != expectedModel.provider ||
            current.model != expectedModel.model) {
          throw const SettingsSaveUnconfirmed();
        }
      }
      return saved;
    } catch (error) {
      if (!dispatched) {
        if (!active()) {
          throw const SettingsEditRetired();
        }
        rethrow;
      }
      if (error is SettingsWriteRejected) {
        rethrow;
      }
      throw const SettingsSaveUnconfirmed();
    } finally {
      dispatchAllowed = false;
    }
  }
}

class HostedConnectorPolicyToggleResult {
  const HostedConnectorPolicyToggleResult({
    required this.succeeded,
    required this.verified,
    required this.conflict,
    required this.reconciled,
    this.retired = false,
    this.policy,
    this.connectorStatuses,
    this.error,
  });

  const HostedConnectorPolicyToggleResult.retired()
    : succeeded = false,
      verified = false,
      conflict = false,
      reconciled = false,
      retired = true,
      policy = null,
      connectorStatuses = null,
      error = null;

  final bool succeeded;
  final bool verified;
  final bool conflict;
  final bool reconciled;
  final bool retired;
  final HostedConnectorPolicy? policy;
  final Map<String, HostedConnectorStatus>? connectorStatuses;
  final String? error;
}

class SettingsEditRetired implements Exception {
  const SettingsEditRetired();
}

class SettingsWriteRejected extends AdministrationFailure {
  const SettingsWriteRejected(super.message);

  /// Stock config HTTP refusals deliberately expose safe path/lock information,
  /// never submitted values. HTTP auth/origin refusals share the same shape:
  /// preserve the explanation without inventing a managed-setting diagnosis.
  static SettingsWriteRejected? fromFailure(Object error) {
    if (error is DashboardHttpException &&
        Uri.tryParse(error.endpoint)?.path == 'config' &&
        const {400, 403, 409, 413}.contains(error.statusCode)) {
      return SettingsWriteRejected(
        error.serverMessage ?? 'Hermes refused this settings change.',
      );
    }
    if (error is JsonRpcError && error.reason == 'permission_denied') {
      final field = error.data['field'];
      final detail = error.data['detail'];
      return SettingsWriteRejected(
        [
          'Hermes refused this change.',
          if (field is String && field.trim().isNotEmpty) field.trim(),
          if (detail is String && detail.trim().isNotEmpty) detail.trim(),
        ].join(' '),
      );
    }
    return null;
  }
}

class SettingsSaveUnconfirmed implements Exception {
  const SettingsSaveUnconfirmed();
}

class SettingsEditConflict extends AdministrationFailure {
  SettingsEditConflict(Map<String, Object?> values)
    : values = Map.unmodifiable({
        for (final entry in values.entries)
          entry.key: immutableSetting(entry.value),
      }),
      super(
        'These settings changed elsewhere. Compare the values below, then save your choices.',
      );
  final Map<String, Object?> values;
}

bool _diagnosticWasNotSent(Object error) {
  if (error is DashboardRequestNotSentException) {
    return isTemporaryWorkspaceFailure(error.cause);
  }
  // Linux/Android connect and name-resolution errors. Deliberately exclude
  // timeouts, broken pipes and connection resets, which can follow delivery.
  if ((Platform.isAndroid || Platform.isLinux) && error is SocketException) {
    return {-2, -3, 7, 101, 111, 113}.contains(error.osError?.errorCode);
  }
  return false;
}

class AdministrationFailure implements Exception {
  final String message;
  // Only operation-specific presenters should display this, after redaction.
  final String? serverError;
  const AdministrationFailure(this.message, {this.serverError});
  factory AdministrationFailure.rejected(Map<String, dynamic> result) =>
      AdministrationFailure(
        'The server rejected this change.',
        serverError: result['error'] is String
            ? result['error'] as String
            : null,
      );
  @override
  String toString() => message;
}

String administrationError(Object error, {bool writing = false}) {
  if (error is AdministrationFailure) {
    return error.message;
  }
  if (error is DashboardHttpException &&
      {404, 405, 501}.contains(error.statusCode)) {
    return 'This information is unavailable on this server. Refresh or check the connection.';
  }
  return writing
      ? 'The result could not be confirmed. Your edits are kept. Refresh before retrying.'
      : 'Could not load this information. Check the connection and retry.';
}

List<Map<String, dynamic>> administrationRows(Object? value) {
  if (value is! List || value.any((row) => row is! Map)) {
    throw const FormatException('Invalid administration list');
  }
  return value.map((row) => Map<String, dynamic>.from(row as Map)).toList();
}

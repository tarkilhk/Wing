import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/remote_agent.dart';
import 'attachment_image_preflight.dart';
import 'attachment_image_worker.dart';
import 'bot_avatar_io.dart';
import 'connection_manager.dart';
import 'remote_agents_repository.dart';

/// Single state owner for Wing Companion Remote Agents configuration, avatars,
/// and live delegation polling. Mirrors [BotDeliveriesSession] discipline:
/// - Quiet automatic background polling every 5s while visible & connected.
/// - Stops polling on error until explicit refresh or reopen (`startPolling`).
/// - Preserves last received config & delegation rows on failure.
/// - Generation counters discard stale responses after dispose or newer calls.
class RemoteAgentsSession extends ChangeNotifier {
  RemoteAgentsSession({
    required this.repository,
    this.profile,
    BotAvatarIo? avatarIo,
  }) : _avatarIo = avatarIo ?? BotAvatarIo() {
    repository.retain();
  }

  /// Maximum avatar payload size enforced by Wing Companion's A2A avatar store.
  static const int maxAvatarBytes = 45 * 1024;

  final RemoteAgentsRepository repository;
  final String? profile;
  final BotAvatarIo _avatarIo;

  RemoteAgentsConfigSnapshot? _config;
  RemoteAgentsConfigSnapshot? get config => _config;

  bool _pluginUnavailable = false;
  bool get pluginUnavailable => _pluginUnavailable;

  bool _loadingConfig = false;
  bool get loadingConfig => _loadingConfig;

  String? _configError;
  String? get configError => _configError;

  final Map<String, Uint8List> _avatars = {};
  final Map<String, String?> _avatarHashes = {};
  Map<String, Uint8List> get avatars => Map<String, Uint8List>.unmodifiable(_avatars);
  Uint8List? avatarFor(String agent) => _avatars[agent];

  List<RemoteDelegation> _delegations = const [];
  List<RemoteDelegation> get delegations => _delegations;

  final Map<String, List<RemoteDelegation>> _agentDelegations = {};
  final Map<String, int> _agentDelegationsGeneration = {};
  final Set<String> _checkingDelegations = {};

  bool isCheckingDelegation(String requestId) =>
      _checkingDelegations.contains(requestId.trim());

  /// Looks up the freshest known live [RemoteDelegation] for [requestId] across
  /// host and per-agent caches.
  RemoteDelegation? delegationById(String requestId) {
    final key = requestId.trim();
    if (key.isEmpty) return null;
    for (final list in _agentDelegations.values) {
      for (final row in list) {
        if (row.id == key) return row;
      }
    }
    for (final row in _delegations) {
      if (row.id == key) return row;
    }
    return null;
  }

  /// Whether a dedicated per-agent delegations snapshot has been fetched for
  /// [agent] since the last unfiltered host refresh.
  bool hasAgentDelegations(String agent) =>
      _agentDelegations.containsKey(agent.trim());

  /// Returns known delegations for [agent], preferring a dedicated per-agent
  /// snapshot when present and falling back to filtering [delegations].
  List<RemoteDelegation> delegationsForAgent(String agent) {
    final key = agent.trim();
    if (key.isEmpty) return const [];
    final scoped = _agentDelegations[key];
    if (scoped != null) return scoped;
    return List<RemoteDelegation>.unmodifiable(
      _delegations.where((row) => row.agent == key),
    );
  }

  bool _loadingDelegations = false;
  bool get loadingDelegations => _loadingDelegations;

  String? _delegationsError;
  String? get delegationsError => _delegationsError;

  bool _saving = false;
  bool get saving => _saving;

  String? _saveError;
  String? get saveError => _saveError;

  bool _disposed = false;
  bool get disposed => _disposed;

  bool _pollingActive = false;
  bool get polling => _pollingActive && !_disposed;

  Duration _pollInterval = const Duration(seconds: 5);
  String? _pollOriginProfile;
  String? _pollSessionId;
  String? _pollAgent;
  bool _pollActiveOnly = false;
  int _pollLimit = 50;
  bool _pollConfig = false;

  Timer? _pollTimer;
  int _configGeneration = 0;
  int _delegationsGeneration = 0;
  int _avatarGeneration = 0;

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Starts quiet automatic polling for delegations (and optionally config).
  /// Safe to call when becoming visible or reconnecting; resets any prior
  /// stopped-on-error pause so reopening resumes polling cleanly.
  void startPolling({
    Duration interval = const Duration(seconds: 5),
    String? originProfile,
    String? sessionId,
    String? agent,
    bool activeOnly = false,
    int limit = 50,
    bool pollConfig = false,
    bool immediate = true,
  }) {
    if (_disposed || _pluginUnavailable) return;
    _pollTimer?.cancel();
    _pollTimer = null;
    _pollingActive = true;
    _pollInterval = interval;
    _pollOriginProfile = originProfile;
    _pollSessionId = sessionId;
    _pollAgent = agent;
    _pollActiveOnly = activeOnly;
    _pollLimit = limit;
    _pollConfig = pollConfig;

    if (immediate) {
      // Schedule asynchronously so calling startPolling during widget lifecycle
      // setup never notifies listeners synchronously during build.
      _pollTimer = Timer(Duration.zero, () {
        _pollTimer = null;
        if (!_pollingActive || _disposed) return;
        unawaited(_runQuietPollCycle());
      });
    } else {
      _scheduleNextPoll();
    }
  }

  /// Stops automatic polling (for hide, disconnect, or dispose).
  void stopPolling() {
    _pollingActive = false;
    _pollTimer?.cancel();
    _pollTimer = null;
    _pollOriginProfile = null;
    _pollSessionId = null;
    _pollAgent = null;
    _pollActiveOnly = false;
    _pollLimit = 50;
    _pollConfig = false;
  }

  void _scheduleNextPoll() {
    if (_disposed || !_pollingActive || _pluginUnavailable) return;
    if (_delegationsError != null || (_pollConfig && _configError != null)) {
      return;
    }
    _pollTimer?.cancel();
    _pollTimer = Timer(_pollInterval, () {
      _pollTimer = null;
      if (!_pollingActive || _disposed) return;
      unawaited(_runQuietPollCycle());
    });
  }

  Future<void> _runQuietPollCycle() async {
    if (_disposed || !_pollingActive) return;
    if (_pollConfig) {
      await refreshConfig(explicit: false);
      if (_disposed || !_pollingActive || _pluginUnavailable || _configError != null) {
        return;
      }
    }
    await refreshDelegations(explicit: false);
  }

  /// Explicitly or quietly refreshes Remote Agents configuration.
  Future<RemoteAgentsConfigSnapshot?> refreshConfig({
    String? profile,
    bool explicit = true,
    bool loadAvatars = true,
  }) async {
    if (_disposed) return _config;
    final generation = ++_configGeneration;
    if (explicit) {
      _loadingConfig = true;
      _configError = null;
      _notify();
    }
    try {
      final snapshot = await repository.fetchConfig(
        profile: profile ?? this.profile,
      );
      if (_disposed || generation != _configGeneration) return _config;
      if (snapshot == null) {
        _pluginUnavailable = true;
        _config = null;
        _configError = null;
        _loadingConfig = false;
        _avatars.clear();
        _avatarHashes.clear();
        stopPolling();
        _notify();
        return null;
      }
      _pluginUnavailable = false;
      _config = snapshot;
      _configError = null;
      _loadingConfig = false;
      _reconcileAvatars(snapshot, loadMissing: loadAvatars);
      _notify();
      return snapshot;
    } catch (error) {
      if (_disposed || generation != _configGeneration) return _config;
      _loadingConfig = false;
      _configError = _friendlyError(
        error,
        fallback: _config == null
            ? 'Remote agents could not be loaded.'
            : 'Remote agents could not be refreshed. Showing last received configuration.',
      );
      _pollTimer?.cancel();
      _pollTimer = null;
      _notify();
      return _config;
    }
  }

  /// Explicitly or quietly refreshes remote delegations.
  /// Preserves last received rows on failure and halts polling until an
  /// explicit refresh succeeds or polling is restarted.
  ///
  /// When [agent] (or the active poll's agent filter) is set, rows are stored
  /// in the per-agent cache read by [delegationsForAgent] without clobbering
  /// the unfiltered host [delegations] list for other agents.
  Future<List<RemoteDelegation>> refreshDelegations({
    String? originProfile,
    String? sessionId,
    String? agent,
    bool? activeOnly,
    int? limit,
    bool explicit = true,
  }) async {
    final effectiveOriginProfile = originProfile ?? _pollOriginProfile;
    final effectiveSessionId = sessionId ?? _pollSessionId;
    final rawAgent = (agent ?? _pollAgent)?.trim();
    final scopedAgent = (rawAgent != null && rawAgent.isNotEmpty)
        ? rawAgent
        : null;
    final effectiveActiveOnly = activeOnly ?? _pollActiveOnly;
    final effectiveLimit = limit ?? _pollLimit;

    if (_disposed) {
      return scopedAgent != null
          ? delegationsForAgent(scopedAgent)
          : _delegations;
    }
    _pollTimer?.cancel();
    _pollTimer = null;

    final int generation;
    if (scopedAgent != null) {
      generation = (_agentDelegationsGeneration[scopedAgent] ?? 0) + 1;
      _agentDelegationsGeneration[scopedAgent] = generation;
    } else {
      generation = ++_delegationsGeneration;
    }

    bool isCurrent() {
      if (_disposed) return false;
      if (scopedAgent != null) {
        return _agentDelegationsGeneration[scopedAgent] == generation;
      }
      return _delegationsGeneration == generation;
    }

    List<RemoteDelegation> currentRows() =>
        scopedAgent != null ? delegationsForAgent(scopedAgent) : _delegations;

    if (explicit) {
      _loadingDelegations = true;
      _delegationsError = null;
      _notify();
    }

    try {
      final rows = await repository.fetchRequests(
        originProfile: effectiveOriginProfile,
        sessionId: effectiveSessionId,
        agent: scopedAgent,
        activeOnly: effectiveActiveOnly,
        limit: effectiveLimit,
      );
      if (!isCurrent()) {
        return currentRows();
      }
      _pluginUnavailable = false;
      if (scopedAgent != null) {
        _agentDelegations[scopedAgent] = rows;
      } else {
        _delegations = rows;
        if (effectiveOriginProfile == null &&
            effectiveSessionId == null &&
            !effectiveActiveOnly) {
          _agentDelegations.clear();
        }
      }
      _delegationsError = null;
      _loadingDelegations = false;
      _notify();
      _scheduleNextPoll();
      return rows;
    } on DashboardHttpException catch (error) {
      if (!isCurrent()) {
        return currentRows();
      }
      if (error.statusCode == 404 || error.statusCode == 405) {
        _pluginUnavailable = true;
        _loadingDelegations = false;
        _delegationsError = null;
        stopPolling();
        _notify();
        return currentRows();
      }
      _loadingDelegations = false;
      _delegationsError = _friendlyError(
        error,
        fallback: currentRows().isEmpty
            ? 'Remote delegations could not be loaded.'
            : 'Remote delegations could not be refreshed. Showing last received status.',
      );
      _pollTimer?.cancel();
      _pollTimer = null;
      _notify();
      return currentRows();
    } catch (error) {
      if (!isCurrent()) {
        return currentRows();
      }
      _loadingDelegations = false;
      _delegationsError = _friendlyError(
        error,
        fallback: currentRows().isEmpty
            ? 'Remote delegations could not be loaded.'
            : 'Remote delegations could not be refreshed. Showing last received status.',
      );
      _pollTimer?.cancel();
      _pollTimer = null;
      _notify();
      return currentRows();
    }
  }

  /// Loads and caches the custom avatar bytes for [agent].
  Future<Uint8List?> loadAvatar(String agent, {bool force = false}) async {
    if (_disposed) return null;
    if (!force && _avatars.containsKey(agent)) {
      return _avatars[agent];
    }
    final generation = _avatarGeneration;
    try {
      final bytes = await repository.fetchAvatar(agent);
      if (_disposed || generation != _avatarGeneration) return null;
      if (bytes == null) {
        final removed = _avatars.remove(agent) != null;
        if (removed) _notify();
        return null;
      }
      _avatars[agent] = bytes;
      _notify();
      return bytes;
    } catch (_) {
      return null;
    }
  }

  void _reconcileAvatars(
    RemoteAgentsConfigSnapshot snapshot, {
    required bool loadMissing,
  }) {
    final validAgents = {for (final item in snapshot.agents) item.agent};
    _avatars.removeWhere((agent, _) => !validAgents.contains(agent));
    _avatarHashes.removeWhere((agent, _) => !validAgents.contains(agent));

    for (final item in snapshot.agents) {
      final hash = item.appearance.avatarHash;
      if (hash == null || hash.isEmpty) {
        _avatars.remove(item.agent);
        _avatarHashes.remove(item.agent);
        continue;
      }
      final cachedHash = _avatarHashes[item.agent];
      if (cachedHash != hash || !_avatars.containsKey(item.agent)) {
        _avatarHashes[item.agent] = hash;
        if (loadMissing) {
          unawaited(loadAvatar(item.agent, force: true));
        }
      }
    }
  }

  /// Runs one immediate on-demand A2A GetTask pull for [requestId] and
  /// refreshes delegation state.
  Future<({bool ok, bool delivered, String? error})> checkDelegation(
    String requestId, {
    String? agent,
    bool resumePolling = false,
  }) async {
    final key = requestId.trim();
    if (_disposed || key.isEmpty || _checkingDelegations.contains(key)) {
      return (ok: false, delivered: false, error: null);
    }
    _checkingDelegations.add(key);
    _saveError = null;
    _notify();
    try {
      final result = await repository.checkDelegation(
        key,
        profile: profile,
        resumePolling: resumePolling,
      );
      if (_disposed) {
        return (ok: false, delivered: false, error: null);
      }
      await refreshDelegations(agent: agent, explicit: false);
      return (
        ok: true,
        delivered: result['delivered'] == true,
        error: null,
      );
    } catch (error) {
      if (_disposed) {
        return (ok: false, delivered: false, error: null);
      }
      final friendly = _friendlyError(
        error,
        fallback: 'Could not check remote status.',
      );
      _saveError = friendly;
      _notify();
      return (ok: false, delivered: false, error: friendly);
    } finally {
      _checkingDelegations.remove(key);
      _notify();
    }
  }

  /// Cancels an active remote delegation and refreshes delegation status.
  Future<bool> cancelDelegation(
    String requestId, {
    String? agent,
  }) async {
    if (_disposed) return false;
    _saveError = null;
    try {
      await repository.cancelDelegation(requestId, profile: profile);
      if (_disposed) return false;
      await refreshDelegations(agent: agent, explicit: false);
      return true;
    } catch (error) {
      if (_disposed) return false;
      _saveError = _friendlyError(
        error,
        fallback: 'Delegation could not be canceled.',
      );
      _notify();
      return false;
    }
  }

  /// Saves host-scoped Remote Agents configuration with CAS revision checking.
  Future<RemoteAgentsConfigSnapshot?> saveConfig({
    required String revision,
    required String callbackBaseUrl,
    required List<Map<String, dynamic>> agents,
  }) async {
    if (_disposed) return null;
    final generation = ++_configGeneration;
    _saving = true;
    _saveError = null;
    _notify();
    try {
      final updated = await repository.saveConfig(
        revision: revision,
        callbackBaseUrl: callbackBaseUrl,
        agents: agents,
      );
      if (_disposed || generation != _configGeneration) return null;
      _pluginUnavailable = false;
      _config = updated;
      _configError = null;
      _saving = false;
      _saveError = null;
      _reconcileAvatars(updated, loadMissing: true);
      _notify();
      return updated;
    } catch (error) {
      if (_disposed || generation != _configGeneration) return null;
      _saving = false;
      _saveError = _friendlyError(
        error,
        fallback: 'Remote agent settings could not be saved.',
      );
      _notify();
      if (error is DashboardHttpException && error.statusCode == 409) {
        await refreshConfig(explicit: false);
      }
      return null;
    }
  }

  /// Atomically renames a configured remote agent on `default` with CAS revision
  /// checking, preserving its avatar, card, secret, and delegation caches.
  Future<RemoteAgentsConfigSnapshot?> renameAgent({
    required String agent,
    required String newName,
    required String revision,
  }) async {
    if (_disposed) return null;
    final oldKey = agent.trim();
    final nextKey = newName.trim();
    final generation = ++_configGeneration;
    _saving = true;
    _saveError = null;
    _notify();
    try {
      final updated = await repository.renameAgent(
        agent: oldKey,
        newName: nextKey,
        revision: revision,
      );
      if (_disposed || generation != _configGeneration) return null;
      _pluginUnavailable = false;
      _config = updated;
      _configError = null;
      _saving = false;
      _saveError = null;
      final cachedAvatar = _avatars.remove(oldKey);
      if (cachedAvatar != null) {
        _avatars[nextKey] = cachedAvatar;
      }
      final cachedHash = _avatarHashes.remove(oldKey);
      if (cachedHash != null) {
        _avatarHashes[nextKey] = cachedHash;
      }
      final cachedDelegations = _agentDelegations.remove(oldKey);
      if (cachedDelegations != null) {
        _agentDelegations[nextKey] = cachedDelegations;
      }
      if (_pollAgent == oldKey) {
        _pollAgent = nextKey;
      }
      _reconcileAvatars(updated, loadMissing: true);
      _notify();
      return updated;
    } catch (error) {
      if (_disposed || generation != _configGeneration) return null;
      _saving = false;
      if (error is DashboardHttpException &&
          (error.statusCode == 404 || error.statusCode == 405)) {
        _saveError =
            'Update Wing Companion on default to rename remote agents.';
      } else {
        _saveError = _friendlyError(
          error,
          fallback: 'Remote agent could not be renamed.',
        );
      }
      _notify();
      if (error is DashboardHttpException && error.statusCode == 409) {
        await refreshConfig(explicit: false);
      }
      return null;
    }
  }

  /// Tests connectivity to a remote agent. Does not mutate saved state except
  /// refreshing cached Agent Card metadata in memory when the tested agent
  /// matches an existing saved config entry.
  Future<({bool ok, String message, RemoteAgentCard? card})> testConnection({
    required String agent,
    required String url,
    String token = '',
  }) async {
    final result = await repository.testConnection(
      agent: agent,
      url: url,
      token: token,
    );
    if (!_disposed && result.ok && result.card != null && _config != null) {
      final current = _config!;
      final index = current.agents.indexWhere(
        (item) => item.agent == agent && item.url == url,
      );
      if (index != -1) {
        final existing = current.agents[index];
        final updatedAgents = List<RemoteAgentConfig>.of(current.agents);
        updatedAgents[index] = RemoteAgentConfig(
          agent: existing.agent,
          url: existing.url,
          hasSecret: existing.hasSecret,
          allowedProfiles: existing.allowedProfiles,
          appearance: existing.appearance,
          card: result.card,
        );
        _config = RemoteAgentsConfigSnapshot(
          revision: current.revision,
          scope: current.scope,
          profile: current.profile,
          writable: current.writable,
          callbackBaseUrl: current.callbackBaseUrl,
          receiver: current.receiver,
          profiles: current.profiles,
          agents: List<RemoteAgentConfig>.unmodifiable(updatedAgents),
        );
        _notify();
      }
    }
    return result;
  }

  /// Detects PNG, JPEG, or WebP MIME type from image magic headers.
  static String? detectAvatarMimeType(Uint8List bytes) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    return null;
  }

  /// Crops, strips metadata, and compresses [rawBytes] into a <= 256 px and
  /// <= 45 KB PNG or JPEG ready for Wing Companion's A2A avatar store.
  Future<({String contentType, Uint8List bytes})> prepareAvatar(
    Uint8List rawBytes,
  ) async {
    final encoded = await compute(encodeRoomThumbnail, (
      rawBytes,
      maxAvatarBytes,
    ));
    final contentType = detectAvatarMimeType(encoded);
    if (contentType == null) {
      throw const FormatException(
        'Prepared avatar image format is unsupported.',
      );
    }
    return (contentType: contentType, bytes: encoded);
  }

  /// Opens the native file picker for PNG, JPEG, or WebP and prepares a
  /// server-ready <= 256 px / <= 45 KB avatar payload.
  Future<({String contentType, Uint8List bytes})?> pickAvatar() async {
    final rawBytes = await _avatarIo.pick(maxBytes: maxRoomPictureInputBytes);
    if (rawBytes == null || _disposed) return null;
    return prepareAvatar(rawBytes);
  }

  /// Uploads a custom avatar for [agent] using CAS revision checking, then
  /// refreshes authoritative host config instead of stamping a new revision
  /// onto a potentially stale local snapshot.
  Future<({String avatarHash, String revision})?> uploadAvatar(
    String agent, {
    required String contentType,
    required Uint8List bytes,
  }) async {
    if (_disposed) return null;
    final generation = ++_avatarGeneration;
    final expectedRevision = _config?.revision;
    _saving = true;
    _saveError = null;
    _notify();
    try {
      final result = await repository.uploadAvatar(
        agent,
        contentType: contentType,
        bytes: bytes,
        revision: expectedRevision,
      );
      if (_disposed || generation != _avatarGeneration) return null;
      _avatars[agent] = bytes;
      _avatarHashes[agent] = result.avatarHash;
      await refreshConfig(explicit: false);
      if (_disposed || generation != _avatarGeneration) return null;
      _saving = false;
      _saveError = null;
      _notify();
      return result;
    } catch (error) {
      if (_disposed || generation != _avatarGeneration) return null;
      _saving = false;
      _saveError = _friendlyError(
        error,
        fallback: 'Avatar could not be uploaded.',
      );
      _notify();
      return null;
    }
  }

  /// Deletes the custom avatar for [agent] using CAS revision checking, then
  /// refreshes authoritative host config.
  Future<String?> deleteAvatar(String agent) async {
    if (_disposed) return null;
    final generation = ++_avatarGeneration;
    final expectedRevision = _config?.revision;
    _saving = true;
    _saveError = null;
    _notify();
    try {
      final revision = await repository.deleteAvatar(
        agent,
        revision: expectedRevision,
      );
      if (_disposed || generation != _avatarGeneration) return null;
      _avatars.remove(agent);
      _avatarHashes.remove(agent);
      await refreshConfig(explicit: false);
      if (_disposed || generation != _avatarGeneration) return null;
      _saving = false;
      _saveError = null;
      _notify();
      return revision;
    } catch (error) {
      if (_disposed || generation != _avatarGeneration) return null;
      _saving = false;
      _saveError = _friendlyError(
        error,
        fallback: 'Avatar could not be removed.',
      );
      _notify();
      return null;
    }
  }

  String _friendlyError(Object error, {required String fallback}) {
    if (error is DashboardHttpException) {
      final serverMessage = error.serverMessage;
      if (serverMessage != null && serverMessage.isNotEmpty) {
        return serverMessage;
      }
    }
    return fallback;
  }

  @override
  void dispose() {
    _disposed = true;
    _configGeneration++;
    _delegationsGeneration++;
    _avatarGeneration++;
    stopPolling();
    repository.release();
    super.dispose();
  }
}

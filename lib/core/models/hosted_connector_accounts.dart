/// Hosted application accounts and full operation snapshots from stock Hermes.
/// Names identify catalog entries; connection IDs identify individual accounts.
final class HostedConnector {
  const HostedConnector(this.slug, this.name, this.description, this.category);
  final String slug, name, description, category;
  static List<HostedConnector> decode(Map<String, dynamic> response) =>
      List.unmodifiable(
        _rows(response, 'connectors').map(
          (row) => HostedConnector(
            _text(row, 'slug'),
            _text(row, 'name'),
            _text(row, 'description'),
            _text(row, 'category'),
          ),
        ),
      );
  bool matches(String query) => '$name $description $category $slug'
      .toLowerCase()
      .contains(query.toLowerCase());
}

final class HostedConnectorAccount {
  const HostedConnectorAccount({
    required this.id,
    required this.connector,
    required this.label,
    required this.alias,
    required this.status,
    required this.statusReason,
    required this.active,
    required this.disabled,
  });
  final String id, connector, label, status;
  final String? alias, statusReason;
  final bool active, disabled;
  String get title => alias?.isNotEmpty == true
      ? alias!
      : label.isEmpty
      ? 'Unnamed account'
      : label;
  String get statusLabel => disabled
      ? 'Replaced account'
      : active
      ? 'Connected'
      : switch (status) {
          'pending' => 'Authorization pending',
          'expired' => 'Authorization expired',
          'revoked' => 'Access revoked',
          'failed' => 'Connection failed',
          _ => 'Not connected',
        };
  static HostedConnectorAccount fromJson(Map row) => HostedConnectorAccount(
    id: _text(row, 'connection_id'),
    connector: _text(row, 'connector'),
    label: _text(row, 'label'),
    alias: _optionalText(row, 'alias'),
    status: _text(row, 'status'),
    statusReason: _optionalText(row, 'status_reason'),
    active: _boolean(row, 'active'),
    disabled: _boolean(row, 'disabled'),
  );
  static List<HostedConnectorAccount> decode(Map<String, dynamic> response) =>
      List.unmodifiable(_rows(response, 'accounts').map(fromJson));
}

/// Per-agent connector state from `connectors.list`.
final class HostedConnectorStatus {
  const HostedConnectorStatus({
    required this.connector,
    required this.enabled,
    required this.connected,
  });

  final String connector;
  final bool enabled;
  final bool connected;

  static HostedConnectorStatus fromJson(Map row) {
    final disabledTools = row['gateway_disabled_tools'];
    if (disabledTools != null &&
        (disabledTools is! List ||
            disabledTools.any((item) => item is! String))) {
      throw const FormatException('Invalid connector gateway_disabled_tools');
    }
    _optionalText(row, 'connection_status');
    _optionalText(row, 'status_reason');
    return HostedConnectorStatus(
      connector: _text(row, 'connector'),
      enabled: _boolean(row, 'enabled'),
      connected: _boolean(row, 'connected'),
    );
  }
}

/// Snapshot from `connectors.list`.
final class HostedConnectorList {
  HostedConnectorList({
    required this.available,
    required Iterable<HostedConnectorStatus> connectors,
  }) : connectors = List.unmodifiable(connectors);

  final bool available;
  final List<HostedConnectorStatus> connectors;

  late final Map<String, HostedConnectorStatus> bySlug = Map.unmodifiable({
    for (final row in connectors) row.connector: row,
  });

  static HostedConnectorList decode(Map<String, dynamic> response) =>
      HostedConnectorList(
        available: _boolean(response, 'available'),
        connectors: _rows(response, 'connectors')
            .map(HostedConnectorStatus.fromJson),
      );
}

/// Scoped member connector policy snapshot from `connectors.policy.get`.
final class HostedConnectorPolicy {
  HostedConnectorPolicy({
    required this.revision,
    required this.effectiveMode,
  });

  final String revision;
  final String effectiveMode;

  static HostedConnectorPolicy decode(Map<String, dynamic> response) {
    final effective = response['effective'];
    if (effective is! Map) {
      throw const FormatException('Invalid connector policy effective');
    }
    String? memberRevision;
    if (response['layers'] != null) {
      for (final layer in _rows(response, 'layers')) {
        if (layer['kind'] == 'member') {
          memberRevision = _text(layer, 'revision');
        }
      }
    }
    final revision = memberRevision ?? _text(effective, 'revision');
    final mode = _text(effective, 'mode');
    final disabled = effective['disabled_connectors'];
    if (disabled != null &&
        (disabled is! List || disabled.any((item) => item is! String))) {
      throw const FormatException('Invalid connector policy disabled list');
    }
    return HostedConnectorPolicy(
      revision: revision,
      effectiveMode: mode,
    );
  }
}

/// Policy mutation confirmation from `connectors.policy.set`.
final class HostedConnectorPolicyUpdate {
  const HostedConnectorPolicyUpdate({
    required this.revision,
    required this.effectiveMode,
  });

  final String revision;
  final String effectiveMode;

  static HostedConnectorPolicyUpdate decode(Map<String, dynamic> response) {
    final effective = response['effective'];
    if (effective is! Map) {
      throw const FormatException('Invalid connector policy update');
    }
    return HostedConnectorPolicyUpdate(
      revision: _text(response, 'revision'),
      effectiveMode: _text(effective, 'mode'),
    );
  }
}

/// Read-only security scan verdict attached to an in-chat catalog row.
final class HostedCatalogScan {
  const HostedCatalogScan({required this.status, required this.summary});

  final String status;
  final String summary;

  String get label => switch (status) {
    'passed' => 'Scan passed',
    'warnings' => 'Scan warnings',
    'failed' => 'Scan failed',
    _ => status,
  };

  static HostedCatalogScan? parse(Object? value) {
    if (value == null) return null;
    if (value is! Map) {
      throw const FormatException('Invalid catalog scan');
    }
    return HostedCatalogScan(
      status: _text(value, 'status'),
      summary: _text(value, 'summary'),
    );
  }
}

/// Scrubbed display facts supplied by Hermes, never executable configuration.
final class HostedConnectionLaunch {
  HostedConnectionLaunch({
    required this.kind,
    required this.target,
    required Iterable<String> environmentNames,
    this.cwd,
    this.previousTarget,
  }) : environmentNames = List.unmodifiable(environmentNames);
  final String kind, target;
  final List<String> environmentNames;
  final String? cwd;
  final String? previousTarget;
  String get label => kind == 'stdio' ? 'Runs on server' : 'Connects to';

  static HostedConnectionLaunch? parse(Object? value) {
    if (value == null) return null;
    if (value is! Map ||
        !{'remote', 'stdio'}.contains(value['kind']) ||
        value['target'] is! String ||
        (value['target'] as String).isEmpty ||
        (value['env'] != null &&
            (value['env'] is! List ||
                (value['env'] as List).any((name) => name is! String)))) {
      throw const FormatException('Invalid connector launch facts');
    }
    return HostedConnectionLaunch(
      kind: value['kind'] as String,
      target: value['target'] as String,
      environmentNames: (value['env'] as List?)?.cast<String>() ?? const [],
      cwd: _optionalText(value, 'cwd'),
      previousTarget: _optionalText(value, 'previous_target'),
    );
  }
}

enum HostedConnectionStep { signIn, enable, install, retry, working }

final class ConnectionSignInFailure implements Exception {
  const ConnectionSignInFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

final class HostedConnectionField {
  const HostedConnectionField({
    required this.name,
    required this.required,
    required this.secret,
    required this.defaultValue,
    this.prompt,
  });

  final String name, defaultValue;
  final bool required, secret;
  final String? prompt;

  factory HostedConnectionField.fromJson(Map row) => HostedConnectionField(
    name: _text(row, 'name'),
    required: _boolean(row, 'required'),
    secret: _boolean(row, 'secret'),
    defaultValue: _text(row, 'default'),
    prompt: _optionalText(row, 'prompt'),
  );
}

final class HostedConnectionTarget {
  HostedConnectionTarget({
    required this.name,
    required this.kind,
    required this.action,
    required this.state,
    required this.detail,
    required this.alias,
    required this.connectUrl,
    this.connectionId,
    this.instructions,
    this.discoveryError,
    this.launch,
    Iterable<HostedConnectionField> fields = const [],
    this.update = false,
    this.toolCount,
    this.disabled = false,
    this.removed = false,
    this.hint,
    this.display,
    this.description,
    this.tier,
    this.scan,
    this.requiresHermes,
    this.alreadyInstalled = false,
    this.resolved,
  }) : fields = List.unmodifiable(fields);

  final String name, kind, action, state;
  final String? detail, alias, connectionId, instructions, discoveryError;
  final Uri? connectUrl;
  final HostedConnectionLaunch? launch;
  final List<HostedConnectionField> fields;
  final bool update;
  final int? toolCount;
  final bool disabled;
  final bool removed;
  final String? hint;
  final String? display;
  final String? description;
  final String? tier;
  final HostedCatalogScan? scan;
  final String? requiresHermes;
  final bool alreadyInstalled;
  final bool? resolved;

  bool get connected => state == 'connected';
  bool get isCatalog => kind == 'plugin' || kind == 'skill';
  bool get isDestructiveAction => action == 'remove';
  bool get canSkip => switch (kind) {
    'connector' => const {
      'pending',
      'initiated',
      'failed',
      'expired',
    }.contains(state),
    'mcp' => const {'pending', 'initiated', 'failed'}.contains(state),
    'plugin' || 'skill' =>
      const {'pending', 'initiated', 'failed'}.contains(state) &&
          resolved != true,
    _ => false,
  };

  HostedConnectionStep? get step => switch ((kind, state)) {
    ('connector', 'failed' || 'expired') ||
    ('mcp', 'failed' || 'expired') => HostedConnectionStep.retry,
    ('plugin' || 'skill', 'failed' || 'expired') when resolved != true =>
      HostedConnectionStep.retry,
    ('mcp', 'pending')
        when action == 'enable' ||
            action == 'disable' ||
            action == 'remove' =>
      HostedConnectionStep.enable,
    ('mcp', 'pending') when action == 'install' => HostedConnectionStep.install,
    ('plugin' || 'skill', 'pending') => HostedConnectionStep.install,
    ('mcp', 'initiated')
        when connectUrl != null ||
            !const {'enable', 'disable', 'remove', 'install'}.contains(action) =>
      HostedConnectionStep.signIn,
    ('connector', 'pending' || 'initiated') when connectUrl != null =>
      HostedConnectionStep.signIn,
    ('mcp' || 'plugin' || 'skill', 'initiated') => HostedConnectionStep.working,
    _ => null,
  };
  bool get needsAuthorization => step == HostedConnectionStep.signIn;
  bool hasRequiredCredentials(Map<String, String> values) => fields.every(
    (field) => !field.required || values[field.name]?.isNotEmpty == true,
  );
  String get title {
    if (isCatalog && display?.isNotEmpty == true) return display!;
    return alias == null ? name : '$name · $alias';
  }

  String _withTools(String base) {
    final count = toolCount;
    if (count == null) return base;
    return '$base · $count ${count == 1 ? 'tool' : 'tools'}';
  }

  String get statusLabel => switch (step) {
    HostedConnectionStep.enable => switch (action) {
      'disable' => 'Approval required to disable',
      'remove' => 'Approval required to remove',
      _ => 'Approval required to enable',
    },
    HostedConnectionStep.install =>
      update ? 'Approval required to update' : 'Approval required to install',
    HostedConnectionStep.signIn => 'Browser sign-in ready',
    HostedConnectionStep.working => switch (action) {
      'enable' => 'Enabling…',
      'disable' => 'Disabling…',
      'remove' => 'Removing…',
      'install' when update => 'Updating…',
      'install' => 'Installing…',
      _ => 'Preparing browser sign-in…',
    },
    _ => switch (state) {
      'connected' when discoveryError?.isNotEmpty == true =>
        'Connected · tools unavailable',
      'connected' when kind == 'mcp' && (removed || action == 'remove') =>
        'Removed',
      'connected' when kind == 'mcp' && (disabled || action == 'disable') =>
        'Disabled',
      'connected' when kind == 'mcp' && update => _withTools('Updated'),
      'connected' when kind == 'mcp' && action == 'enable' =>
        _withTools('Enabled'),
      'connected' when kind == 'mcp' && action == 'install' =>
        _withTools('Installed'),
      'connected' when kind == 'mcp' => _withTools('Connected'),
      'connected' when isCatalog && alreadyInstalled => 'Already installed',
      'connected' when isCatalog => _withTools('Installed'),
      'connected' => 'Connected',
      'pending' => 'Waiting for connection',
      'initiated' => 'Authorization pending',
      'failed' when isCatalog => 'Install failed',
      'failed' => 'Connection failed',
      'expired' => 'Authorization expired',
      'skipped' => 'Skipped',
      'not_connected' => 'Not connected',
      _ => state,
    },
  };
  static HostedConnectionTarget fromJson(Map row) {
    final url = _optionalText(row, 'connect_url');
    final uri = url == null ? null : Uri.tryParse(url);
    return HostedConnectionTarget(
      name: _text(row, 'name'),
      kind: _text(row, 'kind'),
      action: _text(row, 'action'),
      state: _text(row, 'state'),
      detail: _optionalText(row, 'detail'),
      alias: _optionalText(row, 'alias'),
      connectionId: _optionalText(row, 'connection_id'),
      instructions: _optionalText(row, 'instructions'),
      discoveryError: _optionalText(row, 'discovery_error'),
      launch: HostedConnectionLaunch.parse(row['launch']),
      fields: row['required_env'] == null
          ? const []
          : _rows(row, 'required_env').map(HostedConnectionField.fromJson),
      connectUrl:
          uri != null &&
              {'http', 'https'}.contains(uri.scheme) &&
              uri.host.isNotEmpty
          ? uri
          : null,
      update: _optionalBool(row, 'update') ?? false,
      toolCount: _optionalInt(row, 'tool_count'),
      disabled: _optionalBool(row, 'disabled') ?? false,
      removed: _optionalBool(row, 'removed') ?? false,
      hint: _optionalText(row, 'hint'),
      display: _optionalText(row, 'display'),
      description: _optionalText(row, 'description'),
      tier: _optionalText(row, 'tier'),
      scan: HostedCatalogScan.parse(row['scan']),
      requiresHermes: _optionalText(row, 'requires_hermes'),
      alreadyInstalled: _optionalBool(row, 'already_installed') ?? false,
      resolved: _optionalBool(row, 'resolved'),
    );
  }
}

enum HostedOperationOutcome {
  inProgress,
  complete,
  attention,
  failed,
  cancelled,
}

final class HostedConnectionOperation {
  HostedConnectionOperation({
    required this.id,
    required this.sequence,
    required this.settled,
    required this.deadline,
    required Iterable<HostedConnectionTarget> targets,
    required Iterable<String> suggested,
    required this.isDirectory,
    this.toolCallId,
  }) : targets = List.unmodifiable(targets),
       suggested = List.unmodifiable(suggested);
  final String id;
  final int sequence;
  final bool settled;
  final DateTime deadline;
  final List<HostedConnectionTarget> targets;
  final List<String> suggested;
  final String? toolCallId;
  final bool isDirectory;

  /// True while at least one target still awaits sign-in or server progress.
  bool get hasInFlightTarget =>
      !settled &&
      targets.any(
        (target) =>
            target.needsAuthorization ||
            target.state == 'pending' ||
            target.state == 'initiated',
      );

  /// Only poll Hermes while the operation still has in-flight work.
  bool get needsPolling => !settled && (targets.isEmpty || hasInFlightTarget);

  HostedOperationOutcome get outcome {
    if (needsPolling) return HostedOperationOutcome.inProgress;
    if (targets.any((target) => target.state == 'failed')) {
      return HostedOperationOutcome.failed;
    }
    if (targets.any(
      (target) =>
          target.state == 'not_connected' || target.state == 'expired',
    )) {
      return HostedOperationOutcome.attention;
    }
    if (targets.isNotEmpty && targets.every((target) => target.connected)) {
      return HostedOperationOutcome.complete;
    }
    if (targets.isNotEmpty &&
        targets.every((target) => target.state == 'skipped')) {
      return HostedOperationOutcome.cancelled;
    }
    return settled
        ? HostedOperationOutcome.complete
        : HostedOperationOutcome.attention;
  }

  String get accountCardTitle => switch (outcome) {
    HostedOperationOutcome.inProgress => 'Authorization in progress',
    HostedOperationOutcome.complete => 'Authorization complete',
    HostedOperationOutcome.failed => 'Authorization failed',
    HostedOperationOutcome.cancelled => 'Authorization cancelled',
    HostedOperationOutcome.attention =>
      targets.any((target) => target.state == 'not_connected')
          ? 'Could not authorize'
          : 'Authorization expired',
  };

  /// Concise recovery step when no browser sign-in link was produced.
  String? get accountRecoveryGuidance => switch (outcome) {
    HostedOperationOutcome.attention
        when targets.any((target) => target.state == 'not_connected') =>
      'Remove the old entry below and connect a new account.',
    HostedOperationOutcome.attention =>
      'Reconnect the account below to start a new sign-in.',
    HostedOperationOutcome.failed =>
      'Try reconnecting again, or remove the entry and connect a new account.',
    _ => null,
  };

  /// Status events deliberately omit the original tool and directory metadata.
  /// Only this operation's newer full status can replace its observed targets.
  HostedConnectionOperation applyStatus(Map<String, dynamic> row) {
    if (settled || row['op_id'] != id) return this;
    final next = HostedConnectionOperation.fromJson(row);
    if (next.sequence <= sequence) return this;
    return HostedConnectionOperation(
      id: id,
      sequence: next.sequence,
      settled: next.settled,
      deadline: next.deadline,
      targets: next.targets,
      suggested: suggested,
      isDirectory: isDirectory,
      toolCallId: toolCallId,
    );
  }

  static HostedConnectionOperation fromJson(Map row) {
    final seq = row['seq'], deadline = row['deadline_at'];
    if (seq is! int || seq < 0 || deadline is! num || !deadline.isFinite) {
      throw const FormatException('Invalid connector operation identity');
    }
    final display = row['display'];
    final suggested = display is Map ? display['suggested'] : const <String>[];
    if (suggested is! List || suggested.any((value) => value is! String)) {
      throw const FormatException('Invalid connector suggestions');
    }
    return HostedConnectionOperation(
      id: _text(row, 'op_id'),
      sequence: seq,
      settled: row['settled'] == true,
      deadline: DateTime.fromMillisecondsSinceEpoch((deadline * 1000).round()),
      targets: _rows(row, 'targets').map(HostedConnectionTarget.fromJson),
      suggested: suggested.cast<String>(),
      isDirectory: display is Map,
      toolCallId: _optionalText(row, 'tool_call_id'),
    );
  }
}

List<Map> _rows(Map response, String key) {
  final rows = response[key];
  if (rows is! List || rows.any((row) => row is! Map)) {
    throw FormatException('Invalid hosted connector $key');
  }
  return rows.cast<Map>();
}

String _text(Map row, String key) {
  final value = row[key];
  if (value is! String) throw FormatException('Invalid connector $key');
  return value;
}

String? _optionalText(Map row, String key) =>
    row[key] == null ? null : _text(row, key);
bool _boolean(Map row, String key) {
  final value = row[key];
  if (value is! bool) throw FormatException('Invalid connector $key');
  return value;
}

bool? _optionalBool(Map row, String key) =>
    row[key] == null ? null : _boolean(row, key);

int? _optionalInt(Map row, String key) {
  final value = row[key];
  if (value == null) return null;
  if (value is! int || value < 0) {
    throw FormatException('Invalid connector $key');
  }
  return value;
}

bool validHostedAccountAlias(String value) =>
    RegExp(r'^[a-z0-9][a-z0-9-]{0,31}$').hasMatch(value);

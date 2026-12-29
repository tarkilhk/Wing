enum GatewayApprovalChoice {
  once('once'),
  session('session'),
  always('always'),
  deny('deny');

  final String wireValue;

  const GatewayApprovalChoice(this.wireValue);

  static GatewayApprovalChoice? fromWireValue(String value) {
    for (final choice in values) {
      if (choice.wireValue == value) return choice;
    }
    return null;
  }
}

/// Ordered, request-correlated approvals for one runtime session. Replays update
/// an existing entry rather than replacing whichever command is being reviewed.
class GatewayApprovalQueue {
  final List<Map<String, dynamic>> _requests = [];
  int total = 0;
  int revision = 0;

  List<Map<String, dynamic>> get requests => List.unmodifiable(_requests);
  int get position => total - _requests.length + 1;

  bool add(Map<String, dynamic> request) {
    final id = request['request_id'];
    if (id is! String || id.isEmpty) return false;
    final index = _requests.indexWhere((item) => item['request_id'] == id);
    revision++;
    if (index >= 0) {
      _requests[index] = {..._requests[index], ...request};
      return false;
    }
    if (_requests.isEmpty) total = 0;
    _requests.add(Map.of(request));
    total++;
    return true;
  }

  void remove(String id) {
    _requests.removeWhere((item) => item['request_id'] == id);
    revision++;
    if (_requests.isEmpty) total = 0;
  }

  void clear() {
    _requests.clear();
    total = 0;
    revision++;
  }

  void reconcile(List<Map<String, dynamic>> requests) {
    final ids = requests.map((request) => request['request_id']).toSet();
    _requests.removeWhere((request) => !ids.contains(request['request_id']));
    for (final request in requests) {
      add(request);
    }
    if (_requests.isEmpty) total = 0;
    revision++;
  }
}

enum GatewayApprovalKind {
  command('command'),
  access('access'),
  network('network'),
  schedule('schedule'),
  scheduleEdit('schedule_edit'),
  invalid('invalid');

  final String wireValue;

  const GatewayApprovalKind(this.wireValue);
}

enum GatewayApprovalAccess { read, readWrite, invalid }

/// One proposed routine in a batched `schedule` approval card.
/// [index] is the 1-based identifier sent back in `include`.
class GatewayApprovalJob {
  final int index;
  final String name;
  final String summary;
  final String? schedule;
  final String? prompt;
  final String? delivery;

  const GatewayApprovalJob({
    required this.index,
    required this.name,
    required this.summary,
    this.schedule,
    this.prompt,
    this.delivery,
  });

  static GatewayApprovalJob? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final index = raw['index'];
    if (index is! int || index < 1) return null;
    String? opt(String key) {
      final value = raw[key];
      if (value is! String) return null;
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    return GatewayApprovalJob(
      index: index,
      name: raw['name'] is String ? (raw['name'] as String).trim() : '',
      summary: raw['summary'] is String
          ? (raw['summary'] as String).trim()
          : '',
      schedule: opt('schedule'),
      prompt: opt('prompt'),
      delivery: opt('delivery'),
    );
  }

  Map<String, dynamic> toJson() => {
    'index': index,
    'name': name,
    'summary': summary,
    if (schedule != null) 'schedule': schedule,
    if (prompt != null) 'prompt': prompt,
    if (delivery != null) 'delivery': delivery,
  };
}

class GatewayApprovalBoundaryMounts {
  final String scope;
  final String source;
  final List<String>? paths;
  final bool? hostAccess;
  final int? moreCount;

  GatewayApprovalBoundaryMounts({
    required this.scope,
    required this.source,
    Iterable<String>? paths,
    this.hostAccess,
    this.moreCount,
  }) : paths = paths == null ? null : List.unmodifiable(paths);

  static GatewayApprovalBoundaryMounts? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final scope = raw['scope'];
    final source = raw['source'];
    if (scope is! String || scope.isEmpty || source is! String || source.isEmpty) {
      return null;
    }
    final rawPaths = raw['paths'];
    final paths = rawPaths is List
        ? rawPaths.whereType<String>().toList(growable: false)
        : null;
    final hostAccess = raw['host_access'] is bool
        ? raw['host_access'] as bool
        : null;
    final moreCount = raw['more_count'] is int
        ? raw['more_count'] as int
        : null;
    return GatewayApprovalBoundaryMounts(
      scope: scope,
      source: source,
      paths: paths,
      hostAccess: hostAccess,
      moreCount: moreCount,
    );
  }

  Map<String, dynamic> toJson() => {
    'scope': scope,
    'source': source,
    if (paths != null) 'paths': paths,
    if (hostAccess != null) 'host_access': hostAccess,
    if (moreCount != null) 'more_count': moreCount,
  };
}

class GatewayApprovalBoundaryNetwork {
  final String policy;
  final String source;

  const GatewayApprovalBoundaryNetwork({
    required this.policy,
    required this.source,
  });

  static GatewayApprovalBoundaryNetwork? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final policy = raw['policy'];
    final source = raw['source'];
    if (policy is! String ||
        policy.isEmpty ||
        source is! String ||
        source.isEmpty) {
      return null;
    }
    return GatewayApprovalBoundaryNetwork(policy: policy, source: source);
  }

  Map<String, dynamic> toJson() => {'policy': policy, 'source': source};
}

/// Execution boundary facts for where a command runs and how Hermes verified it.
class GatewayApprovalBoundary {
  final String host;
  final String availability;
  final GatewayApprovalBoundaryMounts mounts;
  final GatewayApprovalBoundaryNetwork network;

  const GatewayApprovalBoundary({
    required this.host,
    required this.availability,
    required this.mounts,
    required this.network,
  });

  bool get unavailable => availability == 'unavailable';

  static GatewayApprovalBoundary? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final host = raw['host'];
    final availability = raw['availability'];
    final mounts = GatewayApprovalBoundaryMounts.fromJson(raw['mounts']);
    final network = GatewayApprovalBoundaryNetwork.fromJson(raw['network']);
    if (host is! String ||
        host.isEmpty ||
        availability is! String ||
        availability.isEmpty ||
        mounts == null ||
        network == null) {
      return null;
    }
    return GatewayApprovalBoundary(
      host: host,
      availability: availability,
      mounts: mounts,
      network: network,
    );
  }

  Map<String, dynamic> toJson() => {
    'host': host,
    'availability': availability,
    'mounts': mounts.toJson(),
    'network': network.toJson(),
  };
}

/// Connector side-effect summary parsed from backend argument inspection.
class GatewayApprovalEffect {
  final String action;
  final List<String> recipients;
  final String? account;
  final bool? reversible;
  final List<String> unreadable;

  GatewayApprovalEffect({
    required this.action,
    Iterable<String> recipients = const [],
    this.account,
    this.reversible,
    Iterable<String> unreadable = const [],
  }) : recipients = List.unmodifiable(recipients),
       unreadable = List.unmodifiable(unreadable);

  static GatewayApprovalEffect? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final action = raw['action'];
    if (action is! String ||
        !const {'send', 'draft', 'delete'}.contains(action)) {
      return null;
    }
    final recipients = raw['recipients'] is List
        ? (raw['recipients'] as List)
              .whereType<String>()
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList(growable: false)
        : const <String>[];
    final unreadable = raw['unreadable'] is List
        ? (raw['unreadable'] as List)
              .whereType<String>()
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList(growable: false)
        : const <String>[];
    final rawAccount = raw['account'];
    final account = rawAccount is String && rawAccount.trim().isNotEmpty
        ? rawAccount.trim()
        : null;
    final reversible = raw['reversible'] is bool
        ? raw['reversible'] as bool
        : null;
    return GatewayApprovalEffect(
      action: action,
      recipients: recipients,
      account: account,
      reversible: reversible,
      unreadable: unreadable,
    );
  }

  Map<String, dynamic> toJson() => {
    'action': action,
    'recipients': recipients,
    if (account != null) 'account': account,
    if (reversible != null) 'reversible': reversible,
    'unreadable': unreadable,
  };
}

/// Narrow profile rule that may still be saved after a command approval expires.
class GatewayApprovalRuleProposal {
  final String kind;
  final String scope;
  final List<String> patternKeys;

  GatewayApprovalRuleProposal({
    required this.kind,
    required this.scope,
    Iterable<String> patternKeys = const [],
  }) : patternKeys = List.unmodifiable(patternKeys);

  static GatewayApprovalRuleProposal? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = raw['kind'];
    final scope = raw['scope'];
    final rawKeys = raw['pattern_keys'];
    if (kind is! String ||
        kind.isEmpty ||
        scope is! String ||
        scope.isEmpty ||
        rawKeys is! List) {
      return null;
    }
    final keys = rawKeys
        .whereType<String>()
        .where((key) => key.isNotEmpty)
        .toList(growable: false);
    if (keys.isEmpty) return null;
    return GatewayApprovalRuleProposal(
      kind: kind,
      scope: scope,
      patternKeys: keys,
    );
  }

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'scope': scope,
    'pattern_keys': patternKeys,
  };
}

/// Bounded notice retained when an approval carrying a [ruleProposal] times out.
class ExpiredApprovalRule {
  final String requestId;
  final String command;
  final String description;
  final GatewayApprovalRuleProposal proposal;
  final DateTime expiredAt;

  const ExpiredApprovalRule({
    required this.requestId,
    required this.command,
    required this.description,
    required this.proposal,
    required this.expiredAt,
  });
}

/// The comparison supplied by the guard, including any server masking.
final class ApprovalFileDiff {
  const ApprovalFileDiff(this.path, this.diff, this.partial);
  final String path, diff;
  final bool partial;

  static ApprovalFileDiff? parse(Object? value) {
    if (value case {'path': final String path, 'diff': final String diff}) {
      final partial = (value as Map)['partial'];
      if (path.trim().isNotEmpty &&
          diff.trim().isNotEmpty &&
          (partial == null || partial is bool)) {
        return ApprovalFileDiff(path, diff, partial == true);
      }
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'path': path,
    'diff': diff,
    'partial': partial,
  };
}

/// One decoded consent subject. Raw names retain exact bytes; display names
/// expose invisible characters without changing the target being authorized.
class GatewayApprovalRequest {
  final String command;
  final String description;
  final bool allowPermanent;
  final bool smartDenied;
  final List<GatewayApprovalChoice> choices;
  final GatewayApprovalKind kind;
  final String? path, host, label, risk;
  final GatewayApprovalAccess? access;
  final List<GatewayApprovalJob> jobs;
  final Map<String, dynamic>? edit;
  final String? why;
  final String? patternKey;
  final String? runsOn;
  final GatewayApprovalBoundary? boundary;
  final GatewayApprovalEffect? effect;
  final GatewayApprovalRuleProposal? ruleProposal;
  final ApprovalFileDiff? fileDiff;

  GatewayApprovalRequest._({
    required this.command,
    required this.description,
    required this.allowPermanent,
    required this.smartDenied,
    required Iterable<GatewayApprovalChoice> choices,
    this.kind = GatewayApprovalKind.command,
    this.path,
    this.host,
    this.label,
    this.risk,
    this.access,
    Iterable<GatewayApprovalJob> jobs = const [],
    this.edit,
    this.why,
    this.patternKey,
    this.runsOn,
    this.boundary,
    this.effect,
    this.ruleProposal,
    this.fileDiff,
  }) : choices = List.unmodifiable(choices),
       jobs = List.unmodifiable(jobs);

  bool get isSandbox =>
      kind == GatewayApprovalKind.access || kind == GatewayApprovalKind.network;
  bool get isSchedule =>
      kind == GatewayApprovalKind.schedule ||
      kind == GatewayApprovalKind.scheduleEdit;
  bool get hasJobs => jobs.isNotEmpty;
  bool get hasNonLocalRunsOn =>
      runsOn != null && runsOn!.isNotEmpty && runsOn != 'local';
  bool get valid => switch (kind) {
    GatewayApprovalKind.command => true,
    GatewayApprovalKind.schedule => true,
    GatewayApprovalKind.scheduleEdit => true,
    GatewayApprovalKind.access =>
      path != null &&
          path!.trim().isNotEmpty &&
          access != GatewayApprovalAccess.invalid,
    GatewayApprovalKind.network => host != null && host!.trim().isNotEmpty,
    GatewayApprovalKind.invalid => false,
  };
  String get title => switch (kind) {
    GatewayApprovalKind.command => 'Review command',
    GatewayApprovalKind.access => 'Review folder access',
    GatewayApprovalKind.network => 'Review website access',
    GatewayApprovalKind.schedule =>
      jobs.length > 1 ? 'Schedule these routines?' : 'Schedule this routine?',
    GatewayApprovalKind.scheduleEdit => 'Change this routine?',
    GatewayApprovalKind.invalid => 'Invalid approval request',
  };
  String get subject => switch (kind) {
    GatewayApprovalKind.access => path ?? '',
    GatewayApprovalKind.network => host ?? '',
    GatewayApprovalKind.schedule || GatewayApprovalKind.scheduleEdit =>
      description.trim().isNotEmpty ? description.trim() : command,
    _ => command,
  };
  String get displaySubject => isSandbox ? displayName(subject) : subject;
  String? get accessLabel => switch (access) {
    GatewayApprovalAccess.read => 'Read only',
    GatewayApprovalAccess.readWrite => 'Read and write',
    null || GatewayApprovalAccess.invalid => null,
  };
  String get scopeDescription =>
      'Access lasts until the sandbox is switched off.';
  String get notificationPreview => isSandbox
      ? '$title\n$displaySubject${accessLabel == null ? '' : ' · $accessLabel'}'
      : isSchedule
      ? '$title\n${subject.isNotEmpty ? subject : description}'
      : command;
  String choiceLabel(GatewayApprovalChoice choice) => switch (choice) {
    GatewayApprovalChoice.once =>
      isSandbox
          ? 'Allow until sandbox is switched off'
          : isSchedule
          ? 'Allow'
          : 'Approve once',
    GatewayApprovalChoice.session =>
      isSchedule ? 'Allow for this chat' : 'Approve for session',
    GatewayApprovalChoice.always =>
      isSandbox
          ? 'Save access rule'
          : isSchedule
          ? 'Always allow new routines'
          : 'Always approve',
    GatewayApprovalChoice.deny => 'Reject',
  };
  String choiceScope(GatewayApprovalChoice choice) => switch (choice) {
    GatewayApprovalChoice.once =>
      isSandbox
          ? scopeDescription
          : isSchedule
          ? 'Allow this routine change once.'
          : 'Allow this request once.',
    GatewayApprovalChoice.session =>
      isSchedule
          ? 'Allow suggested routines in this chat.'
          : 'Allow matching commands for this session.',
    GatewayApprovalChoice.always =>
      isSandbox
          ? 'Save this access rule for future use.'
          : isSchedule
          ? 'Allow suggested routines without asking again.'
          : 'Permanently allow matching commands, including in future chats.',
    GatewayApprovalChoice.deny =>
      isSandbox
          ? 'Reject this access request.'
          : isSchedule
          ? 'Reject this routine request.'
          : 'Reject this request. The command will not run.',
  };

  /// Only the server-request access/network protocol accepts a denial reason.
  /// Batched schedule approvals carry 1-based [include] indices on allow.
  Map<String, dynamic> answer(
    String choice, {
    String? reason,
    List<int>? include,
  }) {
    if (!choices.any((item) => item.wireValue == choice) ||
        (!valid && choice != 'deny')) {
      throw ArgumentError('Approval choice is unavailable');
    }
    List<int>? selected;
    if (hasJobs && choice != 'deny' && include != null) {
      final validIndices = {for (final job in jobs) job.index};
      final normalized = include.where(validIndices.contains).toSet().toList()
        ..sort();
      if (normalized.isEmpty) {
        throw ArgumentError('Select at least one job to allow');
      }
      selected = normalized;
    }
    return {
      'choice': choice,
      if (isSandbox &&
          choice == 'deny' &&
          reason != null &&
          reason.trim().isNotEmpty)
        'reason': reason.trim(),
      'include': ?selected,
    };
  }

  Map<String, dynamic> get subjectFields => {
    'kind': kind.wireValue,
    'approval_kind': kind.wireValue,
    'path': path,
    'host': host,
    'label': label,
    'risk': risk,
    'access': switch (access) {
      GatewayApprovalAccess.read => 'read',
      GatewayApprovalAccess.readWrite => 'read_write',
      GatewayApprovalAccess.invalid => 'invalid',
      null => null,
    },
    'jobs': jobs.isEmpty ? null : [for (final job in jobs) job.toJson()],
    'edit': edit,
    'why': why,
    'pattern_key': patternKey,
    'runs_on': runsOn,
    'boundary': boundary?.toJson(),
    'effect': effect?.toJson(),
    'file_diff': fileDiff?.toJson(),
    'rule_proposal': ruleProposal?.toJson(),
  };

  factory GatewayApprovalRequest.fromEventData(Map<String, dynamic> data) {
    final rawKind =
        data['approval_kind'] ??
        (data['kind'] == 'approval' ? null : data['kind']);
    final kind = switch (rawKind) {
      null || 'command' => GatewayApprovalKind.command,
      'access' => GatewayApprovalKind.access,
      'network' => GatewayApprovalKind.network,
      'schedule' => GatewayApprovalKind.schedule,
      'schedule_edit' => GatewayApprovalKind.scheduleEdit,
      _ => GatewayApprovalKind.invalid,
    };
    final smartDenied = data['smart_denied'] == true;
    final allowSession = data['allow_session'] != false && !smartDenied;
    final allowPermanent =
        data['allow_permanent'] != false &&
        !smartDenied &&
        (kind == GatewayApprovalKind.access ||
            kind == GatewayApprovalKind.network ||
            allowSession);
    String? string(String key) =>
        data[key] is String ? data[key] as String : null;
    String? trimmedString(String key) {
      final raw = string(key)?.trim();
      return raw == null || raw.isEmpty ? null : raw;
    }

    final jobs = <GatewayApprovalJob>[];
    if (data['jobs'] is List) {
      for (final rawJob in data['jobs'] as List) {
        final job = GatewayApprovalJob.fromJson(rawJob);
        if (job != null) jobs.add(job);
      }
    }
    final edit = data['edit'] is Map
        ? Map<String, dynamic>.unmodifiable(
            Map<String, dynamic>.from(data['edit'] as Map),
          )
        : null;
    final why = trimmedString('why');
    final patternKey = trimmedString('pattern_key');
    final runsOn = trimmedString('runs_on');
    final boundary = GatewayApprovalBoundary.fromJson(data['boundary']);
    final effect = GatewayApprovalEffect.fromJson(data['effect']);
    final fileDiff = kind == GatewayApprovalKind.command
        ? ApprovalFileDiff.parse(data['file_diff'])
        : null;
    final ruleProposal = GatewayApprovalRuleProposal.fromJson(
      data['rule_proposal'],
    );
    final request = GatewayApprovalRequest._(
      kind: kind,
      command: string('command') ?? '',
      description: string('description') ?? '',
      path: string('path'),
      host: string('host'),
      label: string('label'),
      risk: string('risk'),
      access: switch (data['access']) {
        'read' => GatewayApprovalAccess.read,
        'read_write' => GatewayApprovalAccess.readWrite,
        null => null,
        _ => GatewayApprovalAccess.invalid,
      },
      jobs: jobs,
      edit: edit,
      why: why,
      patternKey: patternKey,
      runsOn: runsOn,
      boundary: boundary,
      effect: effect,
      ruleProposal: ruleProposal,
      fileDiff: fileDiff,
      allowPermanent: allowPermanent,
      smartDenied: smartDenied,
      choices: const [],
    );
    final choices = <GatewayApprovalChoice>[];
    for (final raw
        in data['choices'] is List ? data['choices'] as List : const []) {
      final choice = raw is String
          ? GatewayApprovalChoice.fromWireValue(raw)
          : null;
      if (choice == null || choices.contains(choice)) continue;
      if (!request.valid && choice != GatewayApprovalChoice.deny) continue;
      if (choice == GatewayApprovalChoice.session &&
          (!allowSession || request.isSandbox)) {
        continue;
      }
      if (choice == GatewayApprovalChoice.always && !allowPermanent) continue;
      choices.add(choice);
    }
    return GatewayApprovalRequest._(
      kind: kind,
      command: request.command,
      description: request.description,
      path: request.path,
      host: request.host,
      label: request.label,
      risk: request.risk,
      access: request.access,
      jobs: jobs,
      edit: edit,
      why: why,
      patternKey: patternKey,
      runsOn: runsOn,
      boundary: boundary,
      effect: effect,
      ruleProposal: ruleProposal,
      fileDiff: fileDiff,
      allowPermanent: allowPermanent,
      smartDenied: smartDenied,
      choices: choices,
    );
  }

  static String displayName(String value) {
    final runes = value.runes.toList();
    final first = runes.indexWhere((c) => c != 0x20);
    final last = runes.lastIndexWhere((c) => c != 0x20);
    return [
      for (var i = 0; i < runes.length; i++)
        if (runes[i] == 0x20 && (i < first || i > last))
          '␣'
        else if (_hidden(runes[i]))
          _escape(runes[i])
        else
          String.fromCharCode(runes[i]),
    ].join();
  }

  static String _escape(int c) => c < 0x100
      ? '\\x${c.toRadixString(16).padLeft(2, '0')}'
      : c < 0x10000
      ? '\\u${c.toRadixString(16).padLeft(4, '0')}'
      : '\\U${c.toRadixString(16).padLeft(8, '0')}';
  static final _hiddenCharacters = RegExp(
    r'[\p{C}\p{Zl}\p{Zp}\p{Default_Ignorable_Code_Point}\u2800]',
    unicode: true,
  );
  static final _lookalikeSpaces = RegExp(r'[\p{Zs}\u2423]', unicode: true);
  static bool _hidden(int c) =>
      c == 0x5c ||
      _hiddenCharacters.hasMatch(String.fromCharCode(c)) ||
      (c != 0x20 && _lookalikeSpaces.hasMatch(String.fromCharCode(c)));
}

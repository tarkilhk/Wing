import 'provider_access.dart';

enum ProviderInventoryFilter {
  all('All'),
  stored('Stored'),
  attention('Needs attention');

  const ProviderInventoryFilter(this.label);
  final String label;
}

enum ProviderSignInFlow { deviceCode, pkce, cliLogin }

/// Passive identity for stock in-app provider sign-in routes, never a credential.
class ProviderSignInTarget {
  const ProviderSignInTarget({
    required this.id,
    required this.name,
    this.flow = ProviderSignInFlow.deviceCode,
    this.supportsAccounts = false,
    this.account,
  });
  final String id, name;
  final ProviderSignInFlow flow;
  final bool supportsAccounts;
  final String? account;

  bool get isPkce => flow == ProviderSignInFlow.pkce;
  bool get isCliLogin => flow == ProviderSignInFlow.cliLogin;

  ProviderSignInTarget withAccount(String account) => ProviderSignInTarget(
    id: id,
    name: name,
    flow: flow,
    supportsAccounts: supportsAccounts,
    account: account,
  );

  static ProviderSignInTarget? tryFromAccess(ProviderAccess access) {
    if (access.id.isEmpty) {
      return null;
    }
    if (access.supportsCliLogin) {
      return ProviderSignInTarget(
        id: access.id,
        name: access.name,
        flow: ProviderSignInFlow.cliLogin,
        supportsAccounts: access.supportsCliLoginAccounts,
        account: 'primary',
      );
    }
    final flow = switch (access.row['flow']) {
      'device_code' => ProviderSignInFlow.deviceCode,
      'pkce' => ProviderSignInFlow.pkce,
      _ => null,
    };
    if (flow == null) {
      return null;
    }
    return ProviderSignInTarget(id: access.id, name: access.name, flow: flow);
  }

  factory ProviderSignInTarget.fromAccess(ProviderAccess access) {
    final target = tryFromAccess(access);
    if (target == null) {
      throw const FormatException('Unsupported provider sign-in');
    }
    return target;
  }
}

/// One pooled external CLI login account from `GET /api/providers/oauth/{id}/accounts`.
final class ProviderCliAccount {
  const ProviderCliAccount({
    required this.id,
    required this.label,
    required this.state,
    required this.canSignIn,
  });

  final String id;
  final String label;
  final String state;
  final bool canSignIn;

  String get displayLabel => label.trim().isEmpty ? id : label.trim();

  String get statusLabel => switch (state) {
    'active' => 'Active',
    'signed_out' => 'Signed out',
    'rate_limited' || 'cooldown' => 'Rate limited',
    'disabled' => 'Disabled',
    _ => state.replaceAll('_', ' '),
  };

  static ProviderCliAccount fromJson(Map row) {
    final id = row['id'];
    final label = row['label'];
    final state = row['state'];
    final canSignIn = row['can_sign_in'];
    if (id is! String ||
        id.trim().isEmpty ||
        label is! String ||
        state is! String ||
        canSignIn is! bool) {
      throw const FormatException('Invalid CLI login account row');
    }
    return ProviderCliAccount(
      id: id,
      label: label,
      state: state,
      canSignIn: canSignIn,
    );
  }

  static List<ProviderCliAccount> decode(Map<String, dynamic> response) {
    final rows = response['accounts'];
    if (rows is! List || rows.any((row) => row is! Map)) {
      throw const FormatException('Invalid CLI login accounts response');
    }
    return List.unmodifiable(
      rows.cast<Map>().map(ProviderCliAccount.fromJson),
    );
  }
}

String providerInventoryStatus(ProviderAccess access) => switch (access.state) {
  ProviderAccessState.connected => 'Credentials detected',
  ProviderAccessState.expired => 'Access token expired',
  ProviderAccessState.signedOut => 'No sign-in stored',
  ProviderAccessState.external =>
    access.cliMissing != null ? 'CLI not installed' : 'Check external sign-in',
  ProviderAccessState.unknown => 'Status unavailable',
};

class ProviderInventoryEntry {
  ProviderInventoryEntry(ProviderAccess access)
    : id = access.id,
      name = access.name,
      state = access.state,
      statusLabel = providerInventoryStatus(access),
      sourceLabel = access.cliMissing != null
          ? 'CLI not installed'
          : access.supportsCliLogin
          ? 'Managed via CLI'
          : access.external
          ? 'Managed externally'
          : access.status['source_label'] is String
          ? access.status['source_label'] as String
          : 'Source not reported',
      expiresAt = access.expiresAt,
      hasCredential = access.hasCredential,
      sortOrder = access.sortOrder,
      cliMissing = access.cliMissing,
      supportsCliLoginAccounts = access.supportsCliLoginAccounts,
      inherited = access.inherited,
      signIn = ProviderSignInTarget.tryFromAccess(access);
  final String id, name, statusLabel, sourceLabel;
  final ProviderAccessState state;
  final DateTime? expiresAt;
  final bool hasCredential;
  final int sortOrder;
  final String? cliMissing;
  final bool supportsCliLoginAccounts;
  final bool inherited;
  final ProviderSignInTarget? signIn;
  bool get needsAttention =>
      state == ProviderAccessState.expired ||
      state == ProviderAccessState.unknown;
  String get expiryPrefix =>
      state == ProviderAccessState.expired ? 'Expired' : 'Expires';
  bool matches(String query, ProviderInventoryFilter filter) =>
      '$name $id $sourceLabel'.toLowerCase().contains(query.toLowerCase()) &&
      switch (filter) {
        ProviderInventoryFilter.all => true,
        ProviderInventoryFilter.stored =>
          state == ProviderAccessState.connected,
        ProviderInventoryFilter.attention => needsAttention,
      };
}

/// Classification of a pasted API key draft by known non-secret prefix.
/// Never stores or echoes the raw key value.
enum ApiKeyDetectionKind { empty, exact, ambiguous, unknown }

/// Candidate destination for a pasted API key.
final class ApiKeyCandidate {
  const ApiKeyCandidate({
    required this.envKey,
    required this.providerSlug,
    required this.label,
  });

  final String envKey;
  final String providerSlug;
  final String label;
}

/// Pure result of inspecting a pasted API key prefix.
/// Never retains the raw secret string.
final class ApiKeyPrefixDetection {
  const ApiKeyPrefixDetection._({
    required this.kind,
    this.match,
    this.candidates = const [],
    this.hint,
  });

  const ApiKeyPrefixDetection.empty()
    : this._(kind: ApiKeyDetectionKind.empty);

  const ApiKeyPrefixDetection.exact(ApiKeyCandidate candidate, {String? hint})
    : this._(
        kind: ApiKeyDetectionKind.exact,
        match: candidate,
        candidates: const [],
        hint: hint,
      );

  const ApiKeyPrefixDetection.ambiguous(
    List<ApiKeyCandidate> candidates, {
    String? hint,
  }) : this._(
         kind: ApiKeyDetectionKind.ambiguous,
         candidates: candidates,
         hint: hint,
       );

  const ApiKeyPrefixDetection.unknown({String? hint})
    : this._(kind: ApiKeyDetectionKind.unknown, hint: hint);

  final ApiKeyDetectionKind kind;
  final ApiKeyCandidate? match;
  final List<ApiKeyCandidate> candidates;
  final String? hint;

  static const openaiApi = ApiKeyCandidate(
    envKey: 'OPENAI_API_KEY',
    providerSlug: 'openai-api',
    label: 'OpenAI API',
  );
  static const openrouter = ApiKeyCandidate(
    envKey: 'OPENROUTER_API_KEY',
    providerSlug: 'openrouter',
    label: 'OpenRouter',
  );
  static const anthropic = ApiKeyCandidate(
    envKey: 'ANTHROPIC_API_KEY',
    providerSlug: 'anthropic',
    label: 'Anthropic',
  );
  static const gemini = ApiKeyCandidate(
    envKey: 'GEMINI_API_KEY',
    providerSlug: 'gemini',
    label: 'Google Gemini',
  );
  static const deepseek = ApiKeyCandidate(
    envKey: 'DEEPSEEK_API_KEY',
    providerSlug: 'deepseek',
    label: 'DeepSeek',
  );
  static const xai = ApiKeyCandidate(
    envKey: 'XAI_API_KEY',
    providerSlug: 'xai',
    label: 'xAI',
  );
  static const groq = ApiKeyCandidate(
    envKey: 'GROQ_API_KEY',
    providerSlug: 'groq',
    label: 'Groq',
  );
  static const brave = ApiKeyCandidate(
    envKey: 'BRAVE_SEARCH_API_KEY',
    providerSlug: 'brave',
    label: 'Brave Search',
  );
  static const fal = ApiKeyCandidate(
    envKey: 'FAL_KEY',
    providerSlug: 'fal',
    label: 'Fal.ai',
  );
  static const firecrawl = ApiKeyCandidate(
    envKey: 'FIRECRAWL_API_KEY',
    providerSlug: 'firecrawl',
    label: 'Firecrawl',
  );
  static const tavily = ApiKeyCandidate(
    envKey: 'TAVILY_API_KEY',
    providerSlug: 'tavily',
    label: 'Tavily',
  );

  /// Identifies a well-known provider/tool key strictly by non-secret prefix.
  /// Ambiguous `sk-` prefixes require explicit user confirmation rather than
  /// silently guessing a destination.
  static ApiKeyPrefixDetection detect(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      return const ApiKeyPrefixDetection.empty();
    }
    if (trimmed.startsWith('sk-or-')) {
      return const ApiKeyPrefixDetection.exact(
        openrouter,
        hint: 'Matched OpenRouter key prefix (sk-or-)',
      );
    }
    if (trimmed.startsWith('sk-ant-')) {
      return const ApiKeyPrefixDetection.exact(
        anthropic,
        hint: 'Matched Anthropic key prefix (sk-ant-)',
      );
    }
    if (trimmed.startsWith('sk-proj-') || trimmed.startsWith('sk-svcacct-')) {
      return const ApiKeyPrefixDetection.exact(
        openaiApi,
        hint: 'Matched OpenAI project key prefix',
      );
    }
    if (trimmed.startsWith('AIza')) {
      return const ApiKeyPrefixDetection.exact(
        gemini,
        hint: 'Matched Google AI / Gemini key prefix (AIza)',
      );
    }
    if (trimmed.startsWith('xai-')) {
      return const ApiKeyPrefixDetection.exact(
        xai,
        hint: 'Matched xAI key prefix (xai-)',
      );
    }
    if (trimmed.startsWith('gsk_')) {
      return const ApiKeyPrefixDetection.exact(
        groq,
        hint: 'Matched Groq key prefix (gsk_)',
      );
    }
    if (trimmed.startsWith('fc-')) {
      return const ApiKeyPrefixDetection.exact(
        firecrawl,
        hint: 'Matched Firecrawl key prefix (fc-)',
      );
    }
    if (trimmed.startsWith('tvly-')) {
      return const ApiKeyPrefixDetection.exact(
        tavily,
        hint: 'Matched Tavily key prefix (tvly-)',
      );
    }
    if (trimmed.startsWith('fal_')) {
      return const ApiKeyPrefixDetection.exact(
        fal,
        hint: 'Matched Fal.ai key prefix (fal_)',
      );
    }
    if (trimmed.startsWith('BSA') && trimmed.length >= 10) {
      return const ApiKeyPrefixDetection.exact(
        brave,
        hint: 'Matched Brave Search key prefix (BSA)',
      );
    }
    if (trimmed.startsWith('sk-')) {
      return const ApiKeyPrefixDetection.ambiguous(
        [openaiApi, deepseek],
        hint: 'Prefix sk- is used by multiple providers — choose where to save.',
      );
    }
    return const ApiKeyPrefixDetection.unknown(
      hint: 'Choose the provider or tool for this key.',
    );
  }
}

/// Whitelisted env metadata. Secret values/previews never enter this value.
class ProviderEnvironmentField {
  const ProviderEnvironmentField({
    required this.key,
    required this.label,
    required this.isSet,
    required this.managed,
    required this.category,
    this.provider = '',
    this.description = '',
    this.url,
    this.isPassword = true,
    this.providerPrimary = false,
    this.advanced = false,
  });
  final String key, label, category, provider, description;
  final Uri? url;
  final bool isSet, managed, isPassword, providerPrimary, advanced;
  bool get editable => !managed && category != 'custom';

  /// True for model-provider API keys (including stock `advanced: true` keys
  /// like `OPENROUTER_API_KEY`, while excluding non-secret URL/path overrides
  /// such as `*_BASE_URL` and `VERTEX_CREDENTIALS_PATH`).
  bool get isModelProvider =>
      editable &&
      isPassword &&
      (category == 'provider' ||
          (category == 'api_keys' && canonicalProviderSlug.isNotEmpty));

  /// True for non-model tool/search/utility credentials (e.g. Fal, Firecrawl,
  /// Brave, Tavily, SearXNG).
  bool get isToolKey => editable && category == 'tool';

  /// True for channel/messaging or general settings vars that should not crowd
  /// the AI providers list.
  bool get isMessagingOrSetting =>
      category == 'messaging' || category == 'setting';

  /// Canonical lowercase Hermes provider slug (e.g. `openai-api`, `openrouter`),
  /// matching `POST /api/credentials/pool` expectations.
  String get canonicalProviderSlug {
    final normalized = provider.trim().toLowerCase();
    if (normalized.isNotEmpty) return normalized;
    return switch (key) {
      'OPENAI_API_KEY' => 'openai-api',
      'OPENROUTER_API_KEY' => 'openrouter',
      'ANTHROPIC_API_KEY' => 'anthropic',
      'GEMINI_API_KEY' || 'GOOGLE_API_KEY' => 'gemini',
      'DEEPSEEK_API_KEY' => 'deepseek',
      'XAI_API_KEY' => 'xai',
      'GROQ_API_KEY' => 'groq',
      'MISTRAL_API_KEY' => 'mistral',
      'TOGETHER_API_KEY' => 'together',
      'PERPLEXITY_API_KEY' => 'perplexity',
      'NOUS_API_KEY' => 'nous',
      'GLM_API_KEY' || 'ZHIPU_API_KEY' => 'zai',
      'KIMI_API_KEY' || 'MOONSHOT_API_KEY' => 'kimi-coding',
      'MINIMAX_API_KEY' => 'minimax',
      _ => '',
    };
  }

  /// Friendly human-readable title, avoiding raw `SCREAMING_SNAKE_CASE` where
  /// a cleaner label is available.
  String get displayName {
    final trimmed = label.trim();
    if (trimmed.isNotEmpty && trimmed != key) return trimmed;
    return switch (key) {
      'OPENAI_API_KEY' => 'OpenAI API',
      'OPENROUTER_API_KEY' => 'OpenRouter',
      'ANTHROPIC_API_KEY' => 'Anthropic',
      'GEMINI_API_KEY' || 'GOOGLE_API_KEY' => 'Google Gemini',
      'DEEPSEEK_API_KEY' => 'DeepSeek',
      'XAI_API_KEY' => 'xAI',
      'GROQ_API_KEY' => 'Groq',
      'BRAVE_SEARCH_API_KEY' || 'BRAVE_API_KEY' => 'Brave Search',
      'FAL_KEY' => 'Fal.ai',
      'FIRECRAWL_API_KEY' || 'FIRECRAWL_API_URL' => 'Firecrawl',
      'SEARXNG_URL' => 'SearXNG',
      'TAVILY_API_KEY' => 'Tavily',
      _ => key,
    };
  }

  bool matches(String query, {required bool catalog}) =>
      editable &&
      (catalog || query.isNotEmpty || isSet) &&
      '$key $label $displayName $provider $description'
          .toLowerCase()
          .contains(query.toLowerCase());
  static Uri? _parseUrl(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null ||
        (parsed.scheme != 'https' && parsed.scheme != 'http') ||
        parsed.host.isEmpty) {
      return null;
    }
    return parsed;
  }

  factory ProviderEnvironmentField.fromWire(String key, Object? value) {
    if (key.isEmpty ||
        value is! Map ||
        value['is_set'] is! bool ||
        value['channel_managed'] is! bool ||
        value['category'] is! String ||
        value['provider_label'] is! String) {
      throw const FormatException('Invalid environment metadata');
    }
    final label = value['provider_label'] as String;
    final rawProvider = value['provider'];
    final rawDescription = value['description'];
    final rawIsPassword = value['is_password'];
    final rawPrimary = value['provider_primary'];
    final rawAdvanced = value['advanced'];
    return ProviderEnvironmentField(
      key: key,
      label: label.isEmpty ? key : label,
      isSet: value['is_set'] as bool,
      managed: value['channel_managed'] as bool,
      category: value['category'] as String,
      provider: rawProvider is String ? rawProvider.trim().toLowerCase() : '',
      description: rawDescription is String ? rawDescription.trim() : '',
      url: _parseUrl(value['url']),
      isPassword: rawIsPassword is bool ? rawIsPassword : true,
      providerPrimary: rawPrimary is bool ? rawPrimary : false,
      advanced: rawAdvanced is bool ? rawAdvanced : false,
    );
  }
  static List<ProviderEnvironmentField> fromResponse(
    Map<String, dynamic> data,
  ) => List.unmodifiable(
    data.entries.map(
      (entry) => ProviderEnvironmentField.fromWire(entry.key, entry.value),
    ),
  );
}

class ProviderInventory {
  ProviderInventory({
    required Iterable<ProviderInventoryEntry> providers,
    required Iterable<ProviderEnvironmentField> keys,
    required this.checkedAt,
  }) : providers = List.unmodifiable(providers),
       keys = List.unmodifiable(keys);
  final List<ProviderInventoryEntry> providers;
  final List<ProviderEnvironmentField> keys;
  final DateTime checkedAt;
  int count(ProviderInventoryFilter filter) => switch (filter) {
    ProviderInventoryFilter.all => providers.length,
    ProviderInventoryFilter.stored =>
      providers.where((p) => p.state == ProviderAccessState.connected).length,
    ProviderInventoryFilter.attention =>
      providers.where((p) => p.needsAttention).length,
  };
}

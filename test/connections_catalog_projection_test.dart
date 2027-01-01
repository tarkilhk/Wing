import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/app_connections.dart';
import 'package:wing/core/models/connections_catalog_projection.dart';
import 'package:wing/core/models/messaging_platforms.dart';
import 'package:wing/core/models/operator_tools.dart';
import 'package:wing/core/models/provider_inventory.dart';

ProviderEnvironmentField _providerField({
  required String key,
  String label = '',
  String provider = '',
  bool isSet = false,
  bool managed = false,
  String category = 'provider',
  bool isPassword = true,
  bool providerPrimary = false,
  String description = '',
}) => ProviderEnvironmentField(
  key: key,
  label: label.isEmpty ? key : label,
  isSet: isSet,
  managed: managed,
  category: category,
  provider: provider,
  isPassword: isPassword,
  providerPrimary: providerPrimary,
  description: description,
);

ProviderEnvironmentField _toolField({
  required String key,
  String label = '',
  bool isSet = false,
  String description = '',
}) => ProviderEnvironmentField(
  key: key,
  label: label.isEmpty ? key : label,
  isSet: isSet,
  managed: false,
  category: 'tool',
  description: description,
);

CredentialPoolEntry _poolEntry({
  required String provider,
  int index = 1,
  String id = '',
  String label = '',
  String keyPreview = '',
  String? authType = 'api_key',
  String? source = 'env:ANTHROPIC_API_KEY',
  bool hasRefresh = false,
}) => CredentialPoolEntry(
  provider: provider,
  index: index,
  id: id,
  label: label.isEmpty ? '$provider #$index' : label,
  keyPreview: keyPreview,
  priority: index,
  requestCount: 0,
  authType: authType,
  source: source,
  hasRefresh: hasRefresh,
);

AppConnectionItem _connection({
  required String id,
  required AppConnectionKind kind,
  required String name,
  bool connected = true,
  bool needsAttention = false,
  bool inheritedFromDefault = false,
}) => AppConnectionItem(
  id: '${kind.name}:$id',
  targetId: id,
  kind: kind,
  name: name,
  accountSummary: connected ? 'Signed in' : 'Not signed in',
  agentAccessSummary: 'Available',
  statusLabel: needsAttention ? 'Sign in again' : 'Connected',
  statusTone: needsAttention
      ? AppConnectionStatusTone.attention
      : AppConnectionStatusTone.ready,
  connected: connected,
  needsAttention: needsAttention,
  inheritedFromDefault: inheritedFromDefault,
);

AppConnectionsState _state({
  List<AppConnectionItem> items = const [],
  AppConnectionsFilter filter = AppConnectionsFilter.all,
  String query = '',
  bool loading = false,
}) => AppConnectionsState(
  items: items,
  sourceErrors: const [],
  loading: loading,
  knownSources: const {
    AppConnectionKind.provider,
    AppConnectionKind.hostedApp,
    AppConnectionKind.mcpServer,
    AppConnectionKind.messaging,
  },
  filter: filter,
  query: query,
);

void main() {
  group('ConnectionsCatalogView.project', () {
    test(
      'collapses alias env vars once per provider slug and retains alias search terms',
      () {
        final catalog = ConnectionsCatalogView.project(
          profileName: 'default',
          envFields: [
            _providerField(
              key: 'ANTHROPIC_TOKEN',
              label: 'Anthropic token',
              provider: 'anthropic',
              isSet: false,
            ),
            _providerField(
              key: 'ANTHROPIC_API_KEY',
              label: 'Anthropic',
              provider: 'anthropic',
              isSet: true,
              providerPrimary: true,
            ),
            _providerField(
              key: 'CLAUDE_CODE_OAUTH_TOKEN',
              label: 'Claude Code token',
              provider: 'anthropic',
              isSet: true,
            ),
            _providerField(
              key: 'GEMINI_API_KEY',
              label: 'Google Gemini',
              provider: 'gemini',
              isSet: false,
              providerPrimary: true,
            ),
            _providerField(
              key: 'GOOGLE_API_KEY',
              label: 'Google API',
              provider: 'gemini',
              isSet: false,
            ),
            _providerField(
              key: 'TELEGRAM_BOT_TOKEN',
              category: 'messaging',
              isSet: true,
            ),
            _providerField(
              key: 'MANAGED_KEY',
              provider: 'managed',
              managed: true,
              isSet: true,
            ),
            _toolField(key: 'FAL_KEY', label: 'Fal.ai', isSet: true),
            _toolField(key: 'TAVILY_API_KEY', label: 'Tavily', isSet: false),
          ],
        );

        expect(catalog.setModelProviders.map((f) => f.key), [
          'ANTHROPIC_API_KEY',
        ]);
        expect(catalog.unsetModelProviders.map((f) => f.key), [
          'GEMINI_API_KEY',
        ]);
        expect(catalog.incompleteApiProviders, isEmpty);
        expect(catalog.setToolKeys.map((f) => f.key), ['FAL_KEY']);
        expect(catalog.unsetToolKeys.map((f) => f.key), ['TAVILY_API_KEY']);

        final anthropic = catalog.canonicalModelProviders.singleWhere(
          (p) => p.field.key == 'ANTHROPIC_API_KEY',
        );
        expect(anthropic.aliases.map((a) => a.key), [
          'ANTHROPIC_TOKEN',
          'ANTHROPIC_API_KEY',
          'CLAUDE_CODE_OAUTH_TOKEN',
        ]);
        expect(anthropic.matches('claude_code_oauth_token'), isTrue);
        expect(anthropic.matches('anthropic_token'), isTrue);

        final gemini = catalog.canonicalModelProviders.singleWhere(
          (p) => p.field.key == 'GEMINI_API_KEY',
        );
        expect(gemini.matches('google_api_key'), isTrue);
      },
    );

    test(
      'excludes OAuth and refresh-token rows from incomplete API-key candidates',
      () {
        final pool = CredentialPoolObservation(
          profileName: 'default',
          snapshot: CredentialPoolSnapshot(
            entries: [
              _poolEntry(
                provider: 'openai-api',
                index: 1,
                id: 'oauth-1',
                authType: 'oauth',
                keyPreview: '',
                source: 'oauth:chatgpt',
              ),
              _poolEntry(
                provider: 'anthropic',
                index: 1,
                id: 'refresh-1',
                authType: 'api_key',
                keyPreview: '',
                hasRefresh: true,
              ),
              _poolEntry(
                provider: 'openrouter',
                index: 1,
                id: 'or-empty',
                authType: 'api_key',
                keyPreview: '',
                source: 'env:OPENROUTER_API_KEY',
              ),
            ],
          ),
        );

        final catalog = ConnectionsCatalogView.project(
          profileName: 'default',
          envFields: [
            _providerField(
              key: 'OPENAI_API_KEY',
              provider: 'openai-api',
              providerPrimary: true,
            ),
            _providerField(
              key: 'ANTHROPIC_API_KEY',
              provider: 'anthropic',
              providerPrimary: true,
            ),
            _providerField(
              key: 'OPENROUTER_API_KEY',
              provider: 'openrouter',
              providerPrimary: true,
            ),
          ],
          pool: pool,
        );

        expect(catalog.incompleteApiProviders.map((i) => i.providerSlug), [
          'openrouter',
        ]);
        expect(catalog.unsetModelProviders.map((f) => f.key), [
          'OPENAI_API_KEY',
          'ANTHROPIC_API_KEY',
        ]);
      },
    );

    test(
      'suppresses borrowed healthy default env:* stubs when inheritance is enabled',
      () {
        final defaultPool = CredentialPoolSnapshot(
          entries: [
            _poolEntry(
              provider: 'openai-api',
              index: 1,
              id: 'env-openai',
              label: 'Primary',
              keyPreview: 'sk-p...vhMA',
              source: 'env:OPENAI_API_KEY',
            ),
          ],
        );
        final workPool = CredentialPoolSnapshot(
          entries: [
            _poolEntry(
              provider: 'openai-api',
              index: 1,
              id: 'env-openai',
              label: 'Primary',
              keyPreview: '',
              source: 'env:OPENAI_API_KEY',
            ),
          ],
        );

        final inheritedCatalog = ConnectionsCatalogView.project(
          profileName: 'client-work',
          envFields: [
            _providerField(
              key: 'OPENAI_API_KEY',
              provider: 'openai-api',
              providerPrimary: true,
            ),
          ],
          pool: CredentialPoolObservation(
            profileName: 'client-work',
            snapshot: workPool,
            defaultSnapshot: defaultPool,
            inheritsDefaultLogins: true,
          ),
        );
        expect(inheritedCatalog.incompleteApiProviders, isEmpty);
        expect(inheritedCatalog.unsetModelProviders.map((f) => f.key), [
          'OPENAI_API_KEY',
        ]);

        // When inheritance is disabled, the local empty stub is self-owned
        // and genuinely needs attention.
        final isolatedCatalog = ConnectionsCatalogView.project(
          profileName: 'client-work',
          envFields: [
            _providerField(
              key: 'OPENAI_API_KEY',
              provider: 'openai-api',
              providerPrimary: true,
            ),
          ],
          pool: CredentialPoolObservation(
            profileName: 'client-work',
            snapshot: workPool,
            defaultSnapshot: defaultPool,
            inheritsDefaultLogins: false,
          ),
        );
        expect(isolatedCatalog.incompleteApiProviders, hasLength(1));
        final incomplete = isolatedCatalog.incompleteApiProviders.single;
        expect(incomplete.ownership, CredentialPoolOwnership.selfOwned);
        expect(incomplete.ownerProfile, 'client-work');
        expect(incomplete.canRemove, isTrue);
        expect(incomplete.isSharedWithDefault, isFalse);
      },
    );

    test(
      'classifies sharedWithDefault and unknown ownership and enforces removal authority',
      () {
        final emptyEntry = _poolEntry(
          provider: 'anthropic',
          index: 1,
          id: 'ant-empty',
          keyPreview: '',
          source: 'env:ANTHROPIC_API_KEY',
        );
        final fields = [
          _providerField(
            key: 'ANTHROPIC_API_KEY',
            provider: 'anthropic',
            providerPrimary: true,
          ),
        ];

        final shared = ConnectionsCatalogView.project(
          profileName: 'client-work',
          envFields: fields,
          pool: CredentialPoolObservation(
            profileName: 'client-work',
            snapshot: CredentialPoolSnapshot(entries: [emptyEntry]),
            defaultSnapshot: CredentialPoolSnapshot(entries: [emptyEntry]),
            inheritsDefaultLogins: true,
          ),
        ).incompleteApiProviders.single;
        expect(shared.ownership, CredentialPoolOwnership.sharedWithDefault);
        expect(shared.ownerProfile, 'default');
        expect(shared.canRemove, isTrue);
        expect(shared.isSharedWithDefault, isTrue);

        // Missing default snapshot leaves ownership unknown and withholds removal.
        final unknown = ConnectionsCatalogView.project(
          profileName: 'client-work',
          envFields: fields,
          pool: CredentialPoolObservation(
            profileName: 'client-work',
            snapshot: CredentialPoolSnapshot(entries: [emptyEntry]),
            defaultSnapshot: null,
            inheritsDefaultLogins: true,
          ),
        ).incompleteApiProviders.single;
        expect(unknown.ownership, CredentialPoolOwnership.unknown);
        expect(unknown.canRemove, isFalse);
        expect(unknown.isSharedWithDefault, isFalse);
      },
    );

    test('apiKeySummaryFor prefers env primary preview and counts backups', () {
      final field = _providerField(
        key: 'OPENROUTER_API_KEY',
        provider: 'openrouter',
        isSet: true,
        providerPrimary: true,
      );
      final catalog = ConnectionsCatalogView.project(
        profileName: 'default',
        envFields: [field],
        pool: CredentialPoolObservation(
          profileName: 'default',
          snapshot: CredentialPoolSnapshot(
            entries: [
              _poolEntry(
                provider: 'openrouter',
                index: 1,
                keyPreview: 'sk-backup-1',
                source: 'manual',
              ),
              _poolEntry(
                provider: 'openrouter',
                index: 2,
                keyPreview: 'sk-or-main',
                source: 'env:OPENROUTER_API_KEY',
              ),
              _poolEntry(
                provider: 'openrouter',
                index: 3,
                keyPreview: 'sk-backup-2',
                source: 'manual',
              ),
              _poolEntry(
                provider: 'openrouter',
                index: 4,
                authType: 'oauth',
                keyPreview: 'oauth-ignored',
                source: 'oauth',
              ),
            ],
          ),
        ),
      );

      final summary = catalog.apiKeySummaryFor(field);
      expect(summary.primaryPreview, 'sk-or-main');
      expect(summary.extraBackups, 2);
    });
  });

  group('ConnectionsDisplayProjection.build', () {
    final sharedAnthropic = _poolEntry(
      provider: 'anthropic',
      index: 1,
      id: 'ant-empty',
      keyPreview: '',
      source: 'env:ANTHROPIC_API_KEY',
    );
    final envFields = [
      _providerField(
        key: 'ANTHROPIC_API_KEY',
        label: 'Anthropic',
        provider: 'anthropic',
        providerPrimary: true,
      ),
      _providerField(
        key: 'CLAUDE_CODE_OAUTH_TOKEN',
        label: 'Claude Code token',
        provider: 'anthropic',
      ),
      _providerField(
        key: 'OPENROUTER_API_KEY',
        label: 'OpenRouter',
        provider: 'openrouter',
        isSet: true,
        providerPrimary: true,
      ),
      _toolField(
        key: 'FIRECRAWL_API_KEY',
        label: 'Firecrawl',
        isSet: true,
        description: 'Web scraping',
      ),
    ];
    final items = [
      _connection(
        id: 'codex',
        kind: AppConnectionKind.provider,
        name: 'ChatGPT / Codex',
        inheritedFromDefault: true,
      ),
      _connection(
        id: 'claude-code',
        kind: AppConnectionKind.provider,
        name: 'Claude Code',
        needsAttention: true,
        inheritedFromDefault: true,
      ),
      _connection(
        id: 'gmail',
        kind: AppConnectionKind.hostedApp,
        name: 'Gmail',
        needsAttention: true,
        inheritedFromDefault: false,
      ),
    ];
    final messaging = [
      const MessagingPlatform(
        id: 'telegram',
        name: 'Telegram',
        description: 'Telegram bot channel',
        enabled: false,
        configured: false,
        gatewayRunning: false,
        state: 'disconnected',
        envVars: [],
      ),
    ];

    ConnectionsCatalogView buildWorkCatalog() => ConnectionsCatalogView.project(
      profileName: 'client-work',
      envFields: envFields,
      pool: CredentialPoolObservation(
        profileName: 'client-work',
        snapshot: CredentialPoolSnapshot(entries: [sharedAnthropic]),
        defaultSnapshot: CredentialPoolSnapshot(entries: [sharedAnthropic]),
        inheritsDefaultLogins: true,
      ),
    );

    test(
      'computes inherited counts, attention counts, and hidden counts per filter',
      () {
        final catalog = buildWorkCatalog();

        // Showing inherited on client-work: 2 inherited OAuth + 1 shared incomplete = 3.
        final showing = ConnectionsDisplayProjection.build(
          state: _state(items: items, filter: AppConnectionsFilter.all),
          catalog: catalog,
          profileName: 'client-work',
          hideInheritedPreference: false,
          availableMessagingPlatforms: messaging,
        );
        expect(showing.isDefaultProfile, isFalse);
        expect(showing.totalInheritedCount, 3);
        expect(showing.showInheritedToggle, isTrue);
        expect(showing.hideInherited, isFalse);
        expect(showing.visibleItems, hasLength(3));
        expect(showing.visibleIncompleteApiProviders, hasLength(1));
        expect(showing.totalAttentionCount, 3); // claude-code + gmail + anthropic
        expect(showing.providersAttention, isTrue);
        expect(showing.hiddenInCurrentView, 0);

        // Hiding inherited on All: only local Gmail remains visible; 3 hidden.
        final hidingAll = ConnectionsDisplayProjection.build(
          state: _state(items: items, filter: AppConnectionsFilter.all),
          catalog: catalog,
          profileName: 'client-work',
          hideInheritedPreference: true,
          availableMessagingPlatforms: messaging,
        );
        expect(hidingAll.hideInherited, isTrue);
        expect(hidingAll.visibleItems.map((i) => i.targetId), ['gmail']);
        expect(hidingAll.visibleIncompleteApiProviders, isEmpty);
        expect(hidingAll.totalAttentionCount, 1);
        expect(hidingAll.providersAttention, isFalse);
        expect(hidingAll.hiddenInCurrentView, 3);

        // Hiding inherited on Needs attention: claude-code (attention+inherited)
        // + anthropic (shared incomplete) = 2 hidden.
        final hidingAttention = ConnectionsDisplayProjection.build(
          state: _state(
            items: items,
            filter: AppConnectionsFilter.needsAttention,
          ),
          catalog: catalog,
          profileName: 'client-work',
          hideInheritedPreference: true,
          availableMessagingPlatforms: messaging,
        );
        expect(hidingAttention.hiddenInCurrentView, 2);

        // Hiding inherited on Apps / Messaging / MCP never reports hidden rows.
        for (final filter in const [
          AppConnectionsFilter.hostedApps,
          AppConnectionsFilter.messaging,
          AppConnectionsFilter.mcpServers,
        ]) {
          final p = ConnectionsDisplayProjection.build(
            state: _state(items: items, filter: filter),
            catalog: catalog,
            profileName: 'client-work',
            hideInheritedPreference: true,
            availableMessagingPlatforms: messaging,
          );
          expect(p.hiddenInCurrentView, 0, reason: 'filter=$filter');
        }

        // Default profile never shows the inherited toggle or hides items.
        final onDefault = ConnectionsDisplayProjection.build(
          state: _state(items: items),
          catalog: catalog,
          profileName: 'default',
          hideInheritedPreference: true,
          availableMessagingPlatforms: messaging,
        );
        expect(onDefault.isDefaultProfile, isTrue);
        expect(onDefault.totalInheritedCount, 0);
        expect(onDefault.showInheritedToggle, isFalse);
        expect(onDefault.hideInherited, isFalse);
        expect(onDefault.visibleItems, hasLength(3));
      },
    );

    test(
      'projects alias search, tool keys, messaging catalog, and hidden search counts',
      () {
        final catalog = buildWorkCatalog();

        // Searching by alias matches Anthropic and reports 1 hidden shared
        // incomplete provider when hideInherited is active.
        final aliasSearch = ConnectionsDisplayProjection.build(
          state: _state(
            items: items,
            filter: AppConnectionsFilter.providers,
            query: 'claude_code_oauth_token',
          ),
          catalog: catalog,
          profileName: 'client-work',
          hideInheritedPreference: true,
          availableMessagingPlatforms: messaging,
        );
        expect(aliasSearch.isSearching, isTrue);
        expect(aliasSearch.search!.matchingModelProviders, isEmpty);
        expect(aliasSearch.hiddenInCurrentView, 1);

        // With inherited shown, the same alias search surfaces Anthropic's
        // canonical provider and links it to its IncompleteApiProvider entry.
        final aliasVisible = ConnectionsDisplayProjection.build(
          state: _state(
            items: items,
            filter: AppConnectionsFilter.providers,
            query: 'claude_code_oauth_token',
          ),
          catalog: catalog,
          profileName: 'client-work',
          hideInheritedPreference: false,
          availableMessagingPlatforms: messaging,
        );
        expect(
          aliasVisible.search!.matchingModelProviders.map((p) => p.field.key),
          ['ANTHROPIC_API_KEY'],
        );
        expect(
          aliasVisible.search!.incompleteBySlug['anthropic']?.ownerProfile,
          'default',
        );

        // Tool key search works on MCP filter while excluding model providers.
        final mcpToolSearch = ConnectionsDisplayProjection.build(
          state: _state(
            items: items,
            filter: AppConnectionsFilter.mcpServers,
            query: 'firecrawl',
          ),
          catalog: catalog,
          profileName: 'client-work',
          hideInheritedPreference: false,
          availableMessagingPlatforms: messaging,
        );
        expect(mcpToolSearch.search!.matchingToolFields.map((f) => f.key), [
          'FIRECRAWL_API_KEY',
        ]);
        expect(mcpToolSearch.search!.matchingModelProviders, isEmpty);
        expect(mcpToolSearch.search!.matchingAvailableMessaging, isEmpty);

        // Available messaging search works on Messaging and All filters only.
        final msgSearch = ConnectionsDisplayProjection.build(
          state: _state(
            items: items,
            filter: AppConnectionsFilter.messaging,
            query: 'telegram',
          ),
          catalog: catalog,
          profileName: 'client-work',
          hideInheritedPreference: false,
          availableMessagingPlatforms: messaging,
        );
        expect(
          msgSearch.search!.matchingAvailableMessaging.map((p) => p.id),
          ['telegram'],
        );
        expect(msgSearch.search!.matchingToolFields, isEmpty);
      },
    );
  });
}

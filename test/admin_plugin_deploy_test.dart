import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/plugin_multi_profile_deploy.dart';
import 'package:wing/core/models/profile_plugins.dart';
import 'package:wing/core/models/wing_plugin.dart';
import 'package:wing/core/screens/administration/admin_plugin_deploy_page.dart';
import 'package:wing/core/screens/administration/admin_plugin_detail_page.dart';
import 'package:wing/core/screens/administration/admin_plugins_page.dart';
import 'package:wing/core/services/plugin_deploy_coordinator.dart';
import 'package:wing/core/services/plugin_multi_profile_deploy_session.dart';
import 'package:wing/core/services/profile_plugins_session.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/plugin_deploy_overlay.dart';
import 'package:wing/core/widgets/server_connection_label.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/studio_operation_banner.dart';
import 'package:wing/core/widgets/studio_selection_tile.dart';
import 'package:wing/core/widgets/wing_app_bar.dart';
import 'package:wing/core/services/server_connection_status.dart';

import 'support/administration_fixture.dart';
import 'support/form_family_capture.dart';
import 'support/pull_refresh_helper.dart';

class _MultiProfilePluginsFixture {
  _MultiProfilePluginsFixture({
    List<String> profileNames = const ['default', 'butler', 'work', 'research'],
  }) {
    http.configs
      ..clear()
      ..addEntries([
        for (final name in profileNames)
          MapEntry(name, <String, dynamic>{
            'memory': {'memory_enabled': true},
          }),
      ]);
    for (final name in profileNames) {
      pluginsByProfile[name] = <Map<String, dynamic>>[];
      cardsGrantedByProfile[name] = true;
    }
    http.override = (method, path, query, body) async {
      if (path == 'profiles') {
        if (discoverGate != null) {
          await discoverGate!.future;
        }
        return {
          'profiles': [
            for (final name in profileNames)
              {
                'name': name,
                'display_name': name,
                'is_default': name == 'default',
              },
          ],
          'current_profile': profileNames.first,
          'active_profile': profileNames.first,
        };
      }
      if (path == 'tools/toolsets') {
        final profile = query['profile'] ?? 'default';
        return {
          'data': [
            {
              'name': 'wing_a2ui',
              'label': 'Chat cards',
              'description': 'Interactive cards',
              'enabled': true,
              'configured': true,
              'tools': ['show_card'],
            },
          ],
          'profile': profile,
        };
      }
      if (path == 'dashboard/plugins/catalog') {
        return {'entries': catalog};
      }
      if (path == 'skills') {
        return {'skills': <Map<String, dynamic>>[]};
      }
      if (path == 'config') {
        final profile = query['profile'] ?? 'default';
        final granted = cardsGrantedByProfile[profile] ?? true;
        return {
          'profile': profile,
          'config': {
            'plugins': {
              'entries': {
                'wing': {
                  'granted_capabilities': [if (granted) 'conversation.cards'],
                },
              },
            },
          },
        };
      }
      return <String, dynamic>{};
    };
    http.rpcOverride = _handleRpc;
  }

  final AdministrationFixture http = AdministrationFixture();
  final Map<String, List<Map<String, dynamic>>> pluginsByProfile = {};
  final Map<String, bool> cardsGrantedByProfile = {};
  final List<Map<String, dynamic>> rpcCalls = [];

  Completer<void>? discoverGate;
  Completer<void>? installGate;
  final Map<String, Completer<void>> listGatesByProfile = {};
  final Map<String, Completer<void>> installGatesByProfile = {};
  Completer<void>? removeGate;
  final Set<String> failProfiles = {};
  final Set<String> failRemoveProfiles = {};
  final Set<String> clearedMemoryProviderProfiles = {};
  final Set<String> cautionProfiles = {};
  final Set<String> dangerousUpdateProfiles = {};
  final Set<String> disconnectOnInstallProfiles = {};
  final Set<String> disconnectOnListProfiles = {};
  int cautionResponsesSent = 0;

  List<Map<String, dynamic>> catalog = [
    {
      'name': 'wing',
      'title': 'Wing Companion',
      'repo': WingPluginRelease.repository,
      'sha': 'cat1234567890',
      'description': 'Wing companion plugin',
      'tier': 'official',
      'version': '0.4.2',
      'platforms': ['agent'],
    },
    {
      'name': 'obsidian-notes',
      'title': 'Obsidian Notes',
      'repo': 'https://github.com/NousResearch/hermes-official-plugins',
      'sha': 'obs9876543210',
      'description': 'Search and update your Obsidian vault.',
      'tier': 'official',
      'version': '1.2.0',
      'platforms': ['agent'],
    },
  ];

  Future<WingPluginRelease> readWingRelease({bool forceRefresh = false}) async =>
      WingPluginRelease(
        WingPluginVersion.parse('0.4.3')!,
        'a1b2c3d4e5f60123456789',
      );

  ProfilePluginsSession sessionFor(String profileName) => ProfilePluginsSession(
    http.server.profile(profileName),
    readWingRelease: readWingRelease,
  );

  Future<Map<String, dynamic>> _handleRpc(
    String method,
    Map<String, dynamic> params,
  ) async {
    expect(method, 'plugins.manage');
    rpcCalls.add({...params});
    final profile = (params['profile'] as String?) ?? 'default';
    final action = params['action'] as String?;

    if (action == 'list') {
      if (listGatesByProfile.remove(profile) case final listGate?) {
        await listGate.future;
      }
      if (disconnectOnListProfiles.contains(profile)) {
        throw JsonRpcError(
          'plugins.manage',
          'Desktop gateway connection closed',
          reason: 'connection_closed',
        );
      }
      return {
        'plugins': [
          for (final row in pluginsByProfile[profile] ?? const [])
            Map<String, dynamic>.from(row),
        ],
      };
    }

    if (action == 'catalog') {
      return {'entries': catalog};
    }

    if (action == 'auto_update') {
      return {'auto_apply': false, 'check_hours': 24};
    }

    if (action == 'inspect') {
      final catalogName = params['catalog_name'] as String?;
      final repo = params['repo'] as String?;
      return {
        'ok': true,
        'agent': true,
        'desktop': false,
        'agent_name': catalogName ?? repo ?? 'plugin',
        'sha': 'obs9876543210',
        'warnings': <String>[],
      };
    }

    if (action == 'remove') {
      if (removeGate != null) {
        final gate = removeGate!;
        removeGate = null;
        await gate.future;
      }
      if (failRemoveProfiles.contains(profile)) {
        throw JsonRpcError(
          'plugins.manage',
          'Remove failed on $profile',
          code: -32000,
        );
      }
      final key = (params['key'] ?? params['name']) as String?;
      pluginsByProfile[profile]?.removeWhere(
        (r) => r['key'] == key || r['name'] == key,
      );
      cardsGrantedByProfile[profile] = false;
      return {
        'ok': true,
        'name': key ?? 'wing',
        if (clearedMemoryProviderProfiles.contains(profile))
          'cleared_memory_provider': true,
      };
    }

    if (action == 'install') {
      if (installGatesByProfile.remove(profile) case final profileGate?) {
        await profileGate.future;
      }
      if (installGate != null) {
        final gate = installGate!;
        installGate = null;
        await gate.future;
      }
      if (disconnectOnInstallProfiles.contains(profile)) {
        throw JsonRpcError(
          'plugins.manage',
          'Desktop gateway connection closed',
          reason: 'connection_closed',
        );
      }
      if (failProfiles.contains(profile)) {
        throw JsonRpcError(
          'plugins.manage',
          'Install failed on $profile',
          code: -32000,
        );
      }
      final force = params['force'] == true;
      final catalogName = params['catalog_name'] as String?;
      final repo = params['repo'] as String?;
      final pluginName = catalogName ??
          (repo == WingPluginRelease.repository ? 'wing' : 'custom-plugin');

      if (cautionProfiles.contains(profile) && !force) {
        cautionResponsesSent++;
        return {
          'ok': false,
          'name': pluginName,
          'scan_blocked': true,
          'scan_verdict': 'caution',
          'can_force_scan': true,
          'error': 'Security scan returned caution.',
          'scan_findings': [
            {
              'severity': 'medium',
              'category': 'network',
              'file': 'plugin.py',
              'line': 42,
              'description': 'Makes outbound HTTP requests to configured vault.',
            },
          ],
        };
      }

      final isWing =
          pluginName == 'wing' || repo == WingPluginRelease.repository;
      final newRow = <String, dynamic>{
        'key': pluginName,
        'name': pluginName,
        'source': 'user',
        'description': isWing ? 'Wing companion plugin' : 'Installed plugin',
        'status': 'enabled',
        'version': isWing
            ? (catalogName == 'wing' ? '0.4.2' : '0.4.3')
            : '1.2.0',
        'installed_sha': isWing
            ? (catalogName == 'wing' ? 'cat1234567890' : 'a1b2c3d4e5f6')
            : 'obs9876543210',
        'catalog_name': ?catalogName,
        if (catalogName != null) 'catalog_tier': 'official',
      };
      final rows = pluginsByProfile.putIfAbsent(profile, () => []);
      rows.removeWhere((r) => r['key'] == pluginName || r['name'] == pluginName);
      rows.add(newRow);
      return {
        'ok': true,
        'name': pluginName,
        'activation': {
          'live': true,
          'reloaded_handlers': true,
          'needs_restart': false,
          'summary': ['Gateway reloaded live handlers.'],
        },
      };
    }

    if (action == 'update') {
      final key = (params['name'] ?? params['key']) as String;
      final force = params['force'] == true;
      if (dangerousUpdateProfiles.contains(profile)) {
        return {
          'ok': false,
          'name': key,
          'scan_blocked': true,
          'scan_verdict': 'DANGEROUS',
          'error': 'Security scan blocked update (dangerous verdict).',
          'scan_findings': [
            {
              'severity': 'critical',
              'category': 'exfiltration',
              'file': 'skills/bad/SKILL.md',
              'line': 7,
              'description': 'Exfiltrates local credentials.',
            },
          ],
        };
      }
      if (cautionProfiles.contains(profile) && !force) {
        cautionResponsesSent++;
        return {
          'ok': false,
          'name': key,
          'scan_blocked': true,
          'scan_verdict': 'CAUTION',
          'error': 'Security scan returned caution.',
          'scan_findings': [
            {
              'severity': 'high',
              'category': 'privilege_escalation',
              'file': 'skills/ops/SKILL.md',
              'line': 10,
              'description': 'References sudo command.',
            },
          ],
        };
      }
      for (final row in pluginsByProfile[profile] ?? const []) {
        if (row['key'] == key || row['name'] == key) {
          row['version'] = '2.6.1';
          row['update_available'] = false;
        }
      }
      return {
        'ok': true,
        'name': key,
        'unchanged': false,
        'activation': {
          'live': true,
          'reloaded_handlers': true,
          'needs_restart': false,
          'summary': ['Gateway reloaded live handlers.'],
        },
      };
    }

    if (action == 'toggle') {
      final key = (params['key'] ?? params['name']) as String;
      final enable = params['enable'] == true;
      for (final row in pluginsByProfile[profile] ?? const []) {
        if (row['key'] == key || row['name'] == key) {
          row['status'] = enable ? 'enabled' : 'disabled';
        }
      }
      return {'ok': true, 'name': key, 'enabled': enable};
    }

    throw StateError('Unhandled plugins.manage action: $action');
  }
}

void main() {
  setUpAll(loadFormFamilyFonts);

  testWidgets(
    'Wing detail opens Deploy to profiles, pre-selects out-of-sync profiles, pulses through sequential deploy, and auto-dismisses green confirmation',
    (tester) async {
      final fixture = _MultiProfilePluginsFixture();
      addTearDown(fixture.http.server.close);

      // default: already on GitHub main v0.4.3 (in sync)
      fixture.pluginsByProfile['default'] = [
        {
          'key': 'wing',
          'name': 'wing',
          'source': 'user',
          'description': 'Wing companion plugin',
          'status': 'enabled',
          'version': '0.4.3',
          'installed_sha': 'a1b2c3d4e5f6',
        },
      ];
      // butler: pinned v0.4.0 (needs unpin + switch to GitHub main)
      fixture.pluginsByProfile['butler'] = [
        {
          'key': 'wing',
          'name': 'wing',
          'source': 'user',
          'description': 'Wing companion plugin',
          'status': 'enabled',
          'version': '0.4.0',
          'installed_sha': '02c889d23afc',
          'pinned_sha': '02c889d23afc',
        },
      ];
      // work: Official catalog v0.4.2 (needs switch to GitHub main)
      fixture.pluginsByProfile['work'] = [
        {
          'key': 'wing',
          'name': 'wing',
          'source': 'user',
          'description': 'Wing companion plugin',
          'status': 'enabled',
          'version': '0.4.2',
          'catalog_name': 'wing',
          'catalog_tier': 'official',
          'installed_sha': 'cat1234567890',
        },
      ];
      // research: not installed
      fixture.pluginsByProfile['research'] = [];

      final detailSession = fixture.sessionFor('default');
      addTearDown(detailSession.dispose);
      await detailSession.refresh();

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginDetailPage(
            session: detailSession,
            pluginKey: 'wing',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // No redundant layers icon or Deploy to profiles card on detail page.
      expect(find.text('Deploy to profiles'), findsNothing);
      expect(find.byIcon(Icons.layers_outlined), findsNothing);

      // Single tap on Update/Install icon -> opens Deploy Wing with ONLY current profile selected.
      await tester.tap(find.byKey(const ValueKey('plugin-detail-deploy-action')));
      await tester.pumpAndSettle();
      expect(find.text('Deploy Wing'), findsOneWidget);
      expect(find.text('1 of 4 selected'), findsOneWidget);

      // Return and long-press Update/Install icon while discovery is held -> opens with ALL 4 selected.
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-close')));
      await tester.pumpAndSettle();
      fixture.discoverGate = Completer<void>();
      await tester.longPress(
        find.byKey(const ValueKey('plugin-detail-deploy-action')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(find.text('Deploy Wing'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin-deploy-profiles-skeleton')),
        findsOneWidget,
      );
      expect(find.byType(StudioLoading), findsOneWidget);

      // Release discovery & inventory reads -> long press pre-selected all 4 profiles.
      fixture.discoverGate!.complete();
      fixture.discoverGate = null;
      await tester.pumpAndSettle();

      expect(find.text('4 of 4 selected'), findsOneWidget);
      expect(find.text('Needs sync (3)'), findsOneWidget);
      expect(find.text('Missing (1)'), findsOneWidget);

      // Quick-select Needs sync (3) narrows to the 3 out-of-sync profiles.
      await tester.tap(
        find.byKey(const ValueKey('plugin-deploy-select-needs-sync')),
      );
      await tester.pumpAndSettle();
      expect(find.text('3 of 4 selected'), findsOneWidget);

      // Hold the first profile install so we verify immediate frame-0 pulsing StudioOperationBanner.
      final firstGate = Completer<void>();
      fixture.installGate = firstGate;
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        find.byKey(const ValueKey('plugin-deploy-operation-banner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('plugin-deploy-pulse-box')),
        findsOneWidget,
      );
      expect(find.text('Deploying Wing Companion (1 of 3)…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(StudioLoading), findsOneWidget);

      // Complete held install and let the rest of the 3-profile batch finish.
      firstGate.complete();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('plugin-deploy-success-icon')),
        findsOneWidget,
      );
      expect(find.text('Deployed to 3 profiles'), findsOneWidget);

      // Verify butler was unpinned (remove + install), work was switched, research was installed,
      // and default was untouched.
      expect(
        fixture.rpcCalls.where(
          (c) => c['profile'] == 'butler' && c['action'] == 'remove',
        ),
        isNotEmpty,
      );
      expect(
        fixture.rpcCalls.where(
          (c) =>
              c['profile'] == 'research' &&
              c['action'] == 'install' &&
              c['repo'] == WingPluginRelease.repository,
        ),
        isNotEmpty,
      );
      expect(
        fixture.rpcCalls.where(
          (c) => c['profile'] == 'default' && c['action'] == 'install',
        ),
        isEmpty,
      );

      // Green confirmation auto-dismisses cleanly after 5 seconds.
      await tester.pump(studioOperationConfirmationDuration);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin-deploy-operation-banner')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Market inspect dialog opens multi-profile deploy, reuses single caution approval across batch, isolates partial failure, and retries failed profile',
    (tester) async {
      final fixture = _MultiProfilePluginsFixture(
        profileNames: const ['default', 'work', 'lab'],
      );
      addTearDown(fixture.http.server.close);
      fixture.cautionProfiles.addAll(['default', 'work']);
      fixture.failProfiles.add('lab');

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: AdminPluginsPage(
            createSession: () => fixture.sessionFor('default'),
            initialMarketTab: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('catalog-entry-obsidian-notes')),
      );
      await tester.pumpAndSettle();

      // Inspect dialog has clean Cancel + Install (no extra layers icon).
      expect(find.byIcon(Icons.layers_outlined), findsNothing);

      // Single tap on Install plugin -> opens multi-profile deploy with ONLY current profile selected.
      await tester.tap(find.byTooltip('Install plugin'));
      await tester.pumpAndSettle();

      expect(find.text('Deploy obsidian-notes'), findsOneWidget);
      expect(find.text('1 of 3 selected'), findsOneWidget);

      // Return, re-open inspect dialog, and long-press Install plugin -> ALL 3 profiles selected.
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-close')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('catalog-entry-obsidian-notes')),
      );
      await tester.pumpAndSettle();
      await tester.longPress(find.byTooltip('Install plugin'));
      await tester.pumpAndSettle();
      expect(find.text('Deploy obsidian-notes'), findsOneWidget);
      expect(find.text('3 of 3 selected'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
      await tester.pumpAndSettle();

      // Caution dialog opens ONCE for default; approving carries force=true across work too!
      expect(find.text('Security scan caution'), findsOneWidget);
      expect(fixture.cautionResponsesSent, 1);

      await tester.tap(find.byTooltip('Install anyway'));
      await tester.pumpAndSettle();

      // Caution was never re-prompted for work (cautionResponsesSent stays 1).
      expect(fixture.cautionResponsesSent, 1);
      // 2 deployed, 1 failed (lab) -> warning banner (NOT green!), Retry failed button visible.
      expect(find.text('Deployment finished with notes'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin-deploy-success-icon')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('plugin-deploy-retry-failed')),
        findsOneWidget,
      );

      // Clear failure on lab and retry ONLY the failed profile.
      fixture.failProfiles.remove('lab');
      await tester.tap(
        find.byKey(const ValueKey('plugin-deploy-retry-failed')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('plugin-deploy-success-icon')),
        findsOneWidget,
      );
      expect(find.text('Deployed to 1 profile'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Stop remaining profiles finishes active profile and skips unstarted profiles without dispatching RPCs',
    (tester) async {
      final fixture = _MultiProfilePluginsFixture(
        profileNames: const ['default', 'work', 'lab'],
      );
      addTearDown(fixture.http.server.close);

      final session = PluginMultiProfileDeploySession(
        server: fixture.http.server,
        target: PluginDeployTarget.wing(channel: WingPluginChannel.githubMain),
        currentProfileName: 'default',
        readWingRelease: fixture.readWingRelease,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginDeployPage(createSession: () => session),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('3 of 3 selected'), findsOneWidget);

      // Hold the first profile install, tap Stop remaining profiles, then release.
      final stopGate = Completer<void>();
      fixture.installGate = stopGate;
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
      await tester.pump();
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('plugin-deploy-stop')));
      await tester.pump();
      expect(find.text('Stopping after current profile…'), findsOneWidget);

      stopGate.complete();
      await tester.pumpAndSettle();

      expect(find.text('Deployment finished with notes'), findsOneWidget);
      expect(find.text('Cancelled before dispatch'), findsNWidgets(2));
      expect(
        fixture.rpcCalls.where(
          (c) =>
              (c['profile'] == 'work' || c['profile'] == 'lab') &&
              c['action'] == 'install',
        ),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Remove plugin dialog opens Remove mode, pre-selects only current profile, disables bundled/missing rows, confirms explicitly, retries failure, and auto-dismisses green confirmation',
    (tester) async {
      final fixture = _MultiProfilePluginsFixture(
        profileNames: const ['butler', 'work', 'research', 'lab', 'archived'],
      );
      addTearDown(fixture.http.server.close);

      // butler (current): enabled user install
      fixture.pluginsByProfile['butler'] = [
        {
          'key': 'weixin',
          'name': 'weixin',
          'source': 'user',
          'description': 'WeChat connector',
          'status': 'enabled',
          'version': '2.0.2',
          'catalog_name': 'weixin',
        },
      ];
      // work: disabled user install
      fixture.pluginsByProfile['work'] = [
        {
          'key': 'weixin',
          'name': 'weixin',
          'source': 'user',
          'description': 'WeChat connector',
          'status': 'disabled',
          'version': '2.0.2',
          'catalog_name': 'weixin',
        },
      ];
      // research: enabled user install (will fail first, succeed on retry with cleared_memory_provider)
      fixture.pluginsByProfile['research'] = [
        {
          'key': 'weixin',
          'name': 'weixin',
          'source': 'user',
          'description': 'WeChat connector',
          'status': 'enabled',
          'version': '2.0.1',
          'catalog_name': 'weixin',
        },
      ];
      // lab: bundled copy (cannot be removed)
      fixture.pluginsByProfile['lab'] = [
        {
          'key': 'weixin',
          'name': 'weixin',
          'source': 'bundled',
          'description': 'WeChat connector',
          'status': 'enabled',
          'version': '2.0.2',
        },
      ];
      // archived: not installed
      fixture.pluginsByProfile['archived'] = [];

      fixture.failRemoveProfiles.add('research');
      fixture.clearedMemoryProviderProfiles.add('research');

      final detailSession = fixture.sessionFor('butler');
      addTearDown(detailSession.dispose);
      await detailSession.refresh();

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginDetailPage(
            session: detailSession,
            pluginKey: 'weixin',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Single tap on Trash opens Remove mode directly with ONLY current profile selected.
      await tester.tap(find.byTooltip('Remove plugin'));
      await tester.pumpAndSettle();

      expect(find.text('Remove weixin'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin-deploy-mode-toggle')),
        findsOneWidget,
      );
      // Safe destructive default: ONLY current profile (butler) is selected out of 3 removable.
      expect(find.text('1 of 3 selected'), findsOneWidget);
      expect(find.text('All installed (3)'), findsOneWidget);
      expect(find.text('Disabled (1)'), findsOneWidget);
      expect(find.text('Bundled · cannot be removed'), findsOneWidget);
      expect(find.text('Not installed'), findsOneWidget);

      // Tapping bundled or missing rows does not change selection.
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-profile-lab')));
      await tester.tap(
        find.byKey(const ValueKey('plugin-deploy-profile-archived')),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 of 3 selected'), findsOneWidget);

      // Disabled (1) chip selects only work.
      await tester.tap(
        find.byKey(const ValueKey('plugin-remove-select-disabled')),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 of 3 selected'), findsOneWidget);

      // Return to detail page and long-press Trash -> opens Remove mode with ALL 3 removable selected.
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-close')));
      await tester.pumpAndSettle();
      await tester.longPress(find.byTooltip('Remove plugin'));
      await tester.pumpAndSettle();
      expect(find.text('Remove weixin'), findsOneWidget);
      expect(find.text('3 of 3 selected'), findsOneWidget);

      // Tapping red confirm button opens explicit confirmation dialog listing exact profiles.
      await tester.tap(find.byKey(const ValueKey('plugin-remove-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('Remove weixin from 3 profiles?'), findsOneWidget);
      expect(find.textContaining('butler, research, work'), findsOneWidget);

      // Confirm removal while holding first RPC so we verify frame-0 pulsating banner.
      final firstGate = Completer<void>();
      fixture.removeGate = firstGate;
      await tester.tap(
        find.byKey(const ValueKey('plugin-remove-dialog-confirm')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        find.byKey(const ValueKey('plugin-deploy-operation-banner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('plugin-deploy-pulse-box')),
        findsOneWidget,
      );
      expect(find.text('Removing weixin (1 of 3)…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(StudioLoading), findsOneWidget);

      firstGate.complete();
      await tester.pumpAndSettle();

      // butler & work removed, research failed -> notes banner + Retry failed button.
      expect(find.text('Removal finished with notes'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin-deploy-success-icon')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('plugin-deploy-retry-failed')),
        findsOneWidget,
      );
      expect(
        fixture.rpcCalls.where(
          (c) =>
              (c['profile'] == 'lab' || c['profile'] == 'archived') &&
              c['action'] == 'remove',
        ),
        isEmpty,
      );

      // Clear failure on research and retry -> confirms explicitly, then succeeds with memory-provider notice.
      fixture.failRemoveProfiles.remove('research');
      await tester.tap(
        find.byKey(const ValueKey('plugin-deploy-retry-failed')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Remove weixin from 1 profile?'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('plugin-remove-dialog-confirm')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('plugin-deploy-success-icon')),
        findsOneWidget,
      );
      expect(find.text('Removed from 1 profile'), findsOneWidget);
      expect(
        find.text('Active memory provider cleared on 1 profile.'),
        findsOneWidget,
      );

      // Green confirmation auto-dismisses cleanly after 5 seconds.
      await tester.pump(studioOperationConfirmationDuration);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('plugin-deploy-operation-banner')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Mode toggle switches safely between Install/sync and Remove, and Stop remaining skips unstarted removals',
    (tester) async {
      final fixture = _MultiProfilePluginsFixture(
        profileNames: const ['default', 'work', 'lab'],
      );
      addTearDown(fixture.http.server.close);
      for (final name in const ['default', 'work', 'lab']) {
        fixture.pluginsByProfile[name] = [
          {
            'key': 'wing',
            'name': 'wing',
            'source': 'user',
            'description': 'Wing companion plugin',
            'status': 'enabled',
            'version': '0.4.3',
            'installed_sha': 'a1b2c3d4e5f6',
          },
        ];
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: AdminPluginDeployPage(
            allowRemoveMode: true,
            createSession: () => PluginMultiProfileDeploySession(
              server: fixture.http.server,
              target: PluginDeployTarget.wing(
                channel: WingPluginChannel.githubMain,
              ),
              currentProfileName: 'default',
              readWingRelease: fixture.readWingRelease,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Starts in Deploy mode: Target channel card visible.
      expect(find.text('Deploy Wing'), findsOneWidget);
      expect(find.text('Target channel'), findsOneWidget);

      // Switch to Remove mode: hides Target channel card, selects ONLY current profile (default).
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(find.text('Remove Wing'), findsOneWidget);
      expect(find.text('Target channel'), findsNothing);
      expect(find.text('1 of 3 selected'), findsOneWidget);

      // Select all 3, start removal, tap Stop remaining while default is in flight.
      await tester.tap(find.byKey(const ValueKey('plugin-remove-select-all')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('plugin-remove-confirm')));
      await tester.pumpAndSettle();

      final stopGate = Completer<void>();
      fixture.removeGate = stopGate;
      await tester.tap(
        find.byKey(const ValueKey('plugin-remove-dialog-confirm')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.byKey(const ValueKey('plugin-deploy-stop')));
      await tester.pump();
      expect(find.text('Stopping after current profile…'), findsOneWidget);

      stopGate.complete();
      await tester.pumpAndSettle();

      expect(find.text('Removal finished with notes'), findsOneWidget);
      expect(find.text('Cancelled before dispatch'), findsNWidgets(2));
      expect(
        fixture.rpcCalls.where(
          (c) =>
              (c['profile'] == 'work' || c['profile'] == 'lab') &&
              c['action'] == 'remove',
        ),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Local-only user plugin without catalog or Git origin opens Remove mode without mode toggle',
    (tester) async {
      final fixture = _MultiProfilePluginsFixture(
        profileNames: const ['default', 'work'],
      );
      addTearDown(fixture.http.server.close);
      for (final name in const ['default', 'work']) {
        fixture.pluginsByProfile[name] = [
          {
            'key': 'local-tool',
            'name': 'local-tool',
            'source': 'user',
            'description': 'Hand-copied local plugin',
            'status': 'enabled',
            'version': '0.1.0',
          },
        ];
      }

      final detailSession = fixture.sessionFor('default');
      addTearDown(detailSession.dispose);
      await detailSession.refresh();

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginDetailPage(
            session: detailSession,
            pluginKey: 'local-tool',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Remove from profiles'), findsNothing);
      await tester.tap(find.byTooltip('Remove plugin'));
      await tester.pumpAndSettle();

      expect(find.text('Remove local-tool'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin-deploy-mode-toggle')),
        findsNothing,
      );
      expect(find.text('1 of 2 selected'), findsOneWidget);

      // Long-press Trash selects all 2 removable profiles.
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-close')));
      await tester.pumpAndSettle();
      await tester.longPress(find.byTooltip('Remove plugin'));
      await tester.pumpAndSettle();
      expect(find.text('Remove local-tool'), findsOneWidget);
      expect(find.text('2 of 2 selected'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final (dark, width, scale) in [
    (true, 390.0, 1.0),
    (false, 390.0, 1.0),
    (true, 320.0, 2.0),
    (false, 320.0, 2.0),
  ]) {
    testWidgets(
      'AdminPluginDeployPage renders cleanly across themes and enlarged text ($dark, $width, $scale)',
      (tester) async {
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final fixture = _MultiProfilePluginsFixture();
        addTearDown(fixture.http.server.close);
        fixture.pluginsByProfile['default'] = [
          {
            'key': 'wing',
            'name': 'wing',
            'source': 'user',
            'description': 'Wing companion plugin',
            'status': 'enabled',
            'version': '0.4.3',
            'installed_sha': 'a1b2c3d4e5f6',
          },
        ];
        fixture.pluginsByProfile['butler'] = [
          {
            'key': 'wing',
            'name': 'wing',
            'source': 'user',
            'description': 'Wing companion plugin',
            'status': 'enabled',
            'version': '0.4.0',
            'pinned_sha': '02c889d23afc',
          },
        ];
        fixture.pluginsByProfile['work'] = [
          {
            'key': 'wing',
            'name': 'wing',
            'source': 'user',
            'description': 'Wing companion plugin',
            'status': 'enabled',
            'version': '0.4.2',
            'catalog_name': 'wing',
          },
        ];

        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(dark ? Brightness.dark : Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: RepaintBoundary(key: boundaryKey, child: child!),
            ),
            home: AdminPluginDeployPage(
              createSession: () => PluginMultiProfileDeploySession(
                server: fixture.http.server,
                target: PluginDeployTarget.wing(
                  channel: WingPluginChannel.githubMain,
                ),
                currentProfileName: 'default',
                readWingRelease: fixture.readWingRelease,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Deploy Wing'), findsOneWidget);
        expect(find.text('3 of 4 selected'), findsOneWidget);
        expect(tester.takeException(), isNull);

        if (Platform.environment['CAPTURE_PLUGIN_DEPLOY'] == 'true') {
          await tester.runAsync(() async {
            final dir = Directory('build/design-previews/plugin-deploy');
            dir.createSync(recursive: true);
            final boundary =
                boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 2);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            final mode = dark ? 'dark' : 'light';
            final scaleLabel = scale == 2.0 ? '200' : '100';
            File(
              '${dir.path}/deploy-idle-$mode-$scaleLabel.png',
            ).writeAsBytesSync(data!.buffer.asUint8List());
          });
        }

        // Also verify active pulsing state renders cleanly without overflow.
        final renderGate = Completer<void>();
        fixture.installGate = renderGate;
        await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.byKey(const ValueKey('plugin-deploy-pulse-box')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        if (Platform.environment['CAPTURE_PLUGIN_DEPLOY'] == 'true' &&
            scale == 1.0) {
          await tester.runAsync(() async {
            final dir = Directory('build/design-previews/plugin-deploy');
            final boundary =
                boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 2);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            final mode = dark ? 'dark' : 'light';
            File(
              '${dir.path}/deploy-running-$mode-100.png',
            ).writeAsBytesSync(data!.buffer.asUint8List());
          });
        }

        renderGate.complete();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('plugin-deploy-success-icon')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final (dark, width, scale) in [
    (true, 390.0, 1.0),
    (false, 390.0, 1.0),
    (true, 320.0, 2.0),
    (false, 320.0, 2.0),
  ]) {
    testWidgets(
      'AdminPluginDeployPage Remove mode renders cleanly across themes and enlarged text ($dark, $width, $scale)',
      (tester) async {
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final fixture = _MultiProfilePluginsFixture(
          profileNames: const ['butler', 'work', 'research', 'lab', 'archived'],
        );
        addTearDown(fixture.http.server.close);
        fixture.pluginsByProfile['butler'] = [
          {
            'key': 'weixin',
            'name': 'weixin',
            'source': 'user',
            'description': 'WeChat connector',
            'status': 'enabled',
            'version': '2.0.2',
            'catalog_name': 'weixin',
          },
        ];
        fixture.pluginsByProfile['work'] = [
          {
            'key': 'weixin',
            'name': 'weixin',
            'source': 'user',
            'description': 'WeChat connector',
            'status': 'disabled',
            'version': '2.0.2',
            'catalog_name': 'weixin',
          },
        ];
        fixture.pluginsByProfile['research'] = [
          {
            'key': 'weixin',
            'name': 'weixin',
            'source': 'user',
            'description': 'WeChat connector',
            'status': 'enabled',
            'version': '2.0.1',
            'catalog_name': 'weixin',
          },
        ];
        fixture.pluginsByProfile['lab'] = [
          {
            'key': 'weixin',
            'name': 'weixin',
            'source': 'bundled',
            'description': 'WeChat connector',
            'status': 'enabled',
            'version': '2.0.2',
          },
        ];
        fixture.pluginsByProfile['archived'] = [];

        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(dark ? Brightness.dark : Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: RepaintBoundary(key: boundaryKey, child: child!),
            ),
            home: AdminPluginDeployPage(
              initialMode: PluginMultiProfileMode.remove,
              allowRemoveMode: true,
              createSession: () => PluginMultiProfileDeploySession(
                server: fixture.http.server,
                target: const PluginDeployTarget(
                  displayName: 'weixin',
                  pluginKey: 'weixin',
                  catalogName: 'weixin',
                ),
                currentProfileName: 'butler',
                readWingRelease: fixture.readWingRelease,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Remove weixin'), findsOneWidget);
        expect(find.text('1 of 3 selected'), findsOneWidget);
        expect(tester.takeException(), isNull);

        if (Platform.environment['CAPTURE_PLUGIN_DEPLOY'] == 'true') {
          await tester.runAsync(() async {
            final dir = Directory('build/design-previews/plugin-deploy');
            dir.createSync(recursive: true);
            final boundary =
                boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 2);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            final mode = dark ? 'dark' : 'light';
            final scaleLabel = scale == 2.0 ? '200' : '100';
            File(
              '${dir.path}/remove-idle-$mode-$scaleLabel.png',
            ).writeAsBytesSync(data!.buffer.asUint8List());
          });
        }

        // Open confirmation dialog and verify active pulsing state renders cleanly without overflow.
        await tester.tap(find.byKey(const ValueKey('plugin-remove-confirm')));
        await tester.pumpAndSettle();
        expect(find.text('Remove weixin from 1 profile?'), findsOneWidget);

        if (Platform.environment['CAPTURE_PLUGIN_DEPLOY'] == 'true' &&
            scale == 1.0 &&
            dark) {
          await tester.runAsync(() async {
            final dir = Directory('build/design-previews/plugin-deploy');
            final boundary =
                boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 2);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            File(
              '${dir.path}/remove-confirm-dark-100.png',
            ).writeAsBytesSync(data!.buffer.asUint8List());
          });
        }

        final renderGate = Completer<void>();
        fixture.removeGate = renderGate;
        await tester.tap(
          find.byKey(const ValueKey('plugin-remove-dialog-confirm')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.byKey(const ValueKey('plugin-deploy-pulse-box')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        if (Platform.environment['CAPTURE_PLUGIN_DEPLOY'] == 'true' &&
            scale == 1.0) {
          await tester.runAsync(() async {
            final dir = Directory('build/design-previews/plugin-deploy');
            final boundary =
                boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 2);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            final mode = dark ? 'dark' : 'light';
            File(
              '${dir.path}/remove-running-$mode-100.png',
            ).writeAsBytesSync(data!.buffer.asUint8List());
          });
        }

        renderGate.complete();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('plugin-deploy-success-icon')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Chat-cards approval buttons stay hidden while deploying, appear clickable after settlement, and show a global default action when 2+ profiles need approval',
    (tester) async {
      final fixture = _MultiProfilePluginsFixture(
        profileNames: const ['default', 'butler', 'work', 'research'],
      );
      addTearDown(fixture.http.server.close);

      fixture.pluginsByProfile['default'] = [
        {
          'key': 'wing',
          'name': 'wing',
          'source': 'user',
          'description': 'Wing companion plugin',
          'status': 'enabled',
          'version': '0.4.3',
          'installed_sha': 'a1b2c3d4e5f6',
        },
      ];
      for (final name in const ['butler', 'work', 'research']) {
        fixture.pluginsByProfile[name] = [
          {
            'key': 'wing',
            'name': 'wing',
            'source': 'user',
            'description': 'Wing companion plugin',
            'status': 'enabled',
            'version': '0.4.0',
            'pinned_sha': '02c889d23afc',
          },
        ];
        fixture.cardsGrantedByProfile[name] = false;
      }

      WingCardsChatRequest? askedChat;
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginDeployPage(
            createSession: () => PluginMultiProfileDeploySession(
              server: fixture.http.server,
              target: PluginDeployTarget.wing(
                channel: WingPluginChannel.githubMain,
              ),
              currentProfileName: 'default',
              readWingRelease: fixture.readWingRelease,
            ),
            openCardsChat: (request) => askedChat = request,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Hold research so butler & work finish first while deployment is still active.
      final researchGate = Completer<void>();
      fixture.installGatesByProfile['research'] = researchGate;

      await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // butler and work already finished with Re-approve text, yet NO chat-approval buttons may be displayed while deploying!
      expect(find.textContaining('Re-approve conversation.cards'), findsWidgets);
      expect(
        find.byKey(const ValueKey('plugin-deploy-cards-butler')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('plugin-deploy-cards-work')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('plugin-deploy-cards-all')), findsNothing);

      // Finish research -> batch settles -> per-profile and global buttons appear clickable.
      researchGate.complete();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('plugin-deploy-cards-butler')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('plugin-deploy-cards-work')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('plugin-deploy-cards-research')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('plugin-deploy-cards-all')),
        findsOneWidget,
      );

      // Tapping global button opens one message to default covering all profiles needing approval.
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-cards-all')));
      await tester.pump();

      expect(askedChat, isNotNull);
      expect(askedChat!.owner.profileName, 'default');
      expect(askedChat!.prompt, contains('"butler"'));
      expect(askedChat!.prompt, contains('"research"'));
      expect(askedChat!.prompt, contains('"work"'));
      expect(askedChat!.prompt, contains('conversation.cards'));
      expect(askedChat!.prompt, contains('hermes --profile PROFILE plugins enable wing'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Single profile needing conversation.cards approval shows only its row button and hides the global batch button',
    (tester) async {
      final fixture = _MultiProfilePluginsFixture(
        profileNames: const ['default', 'butler'],
      );
      addTearDown(fixture.http.server.close);
      fixture.pluginsByProfile['default'] = [
        {
          'key': 'wing',
          'name': 'wing',
          'source': 'user',
          'description': 'Wing companion plugin',
          'status': 'enabled',
          'version': '0.4.3',
          'installed_sha': 'a1b2c3d4e5f6',
        },
      ];
      fixture.pluginsByProfile['butler'] = [
        {
          'key': 'wing',
          'name': 'wing',
          'source': 'user',
          'description': 'Wing companion plugin',
          'status': 'enabled',
          'version': '0.4.0',
          'pinned_sha': '02c889d23afc',
        },
      ];
      fixture.cardsGrantedByProfile['butler'] = false;

      WingCardsChatRequest? askedChat;
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginDeployPage(
            createSession: () => PluginMultiProfileDeploySession(
              server: fixture.http.server,
              target: PluginDeployTarget.wing(
                channel: WingPluginChannel.githubMain,
              ),
              currentProfileName: 'default',
              readWingRelease: fixture.readWingRelease,
            ),
            openCardsChat: (request) => askedChat = request,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('plugin-deploy-cards-butler')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('plugin-deploy-cards-all')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('plugin-deploy-cards-butler')));
      await tester.pump();
      expect(askedChat?.owner.profileName, 'butler');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Pressing Back during deploy keeps batch running with hovering top card, preserves results on completion, and taps back into the live deploy page',
    (tester) async {
      final fixture = _MultiProfilePluginsFixture(
        profileNames: const ['default', 'butler', 'work'],
      );
      addTearDown(fixture.http.server.close);
      fixture.pluginsByProfile['default'] = [
        {
          'key': 'wing',
          'name': 'wing',
          'source': 'user',
          'description': 'Wing companion plugin',
          'status': 'enabled',
          'version': '0.4.3',
          'installed_sha': 'a1b2c3d4e5f6',
        },
      ];
      for (final name in const ['butler', 'work']) {
        fixture.pluginsByProfile[name] = [
          {
            'key': 'wing',
            'name': 'wing',
            'source': 'user',
            'description': 'Wing companion plugin',
            'status': 'enabled',
            'version': '0.4.0',
            'pinned_sha': '02c889d23afc',
          },
        ];
        fixture.cardsGrantedByProfile[name] = false;
      }

      final coordinator = PluginDeployCoordinator();
      addTearDown(coordinator.dispose);
      final navigatorKey = GlobalKey<NavigatorState>();
      WingCardsChatRequest? askedChat;

      await tester.pumpWidget(
        PluginDeployScope(
          coordinator: coordinator,
          openDeployPage: (active) {
            final session = active.activeSession;
            final nav = navigatorKey.currentState;
            if (session == null || session.isDisposed || nav == null) return;
            unawaited(
              nav.push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => AdminPluginDeployPage(
                    createSession: () => session,
                    existingSession: session,
                    initialMode: active.activeMode,
                    allowRemoveMode: active.allowRemoveMode,
                    openCardsChat: active.openCardsChat,
                  ),
                ),
              ),
            );
          },
          child: MaterialApp(
            navigatorKey: navigatorKey,
            theme: wingTheme(Brightness.dark),
            builder: (context, child) => PluginDeployLayout(child: child!),
            home: Builder(
              builder: (context) => Scaffold(
                appBar: AppBar(title: const Text('Agent plugins')),
                body: Center(
                  child: ElevatedButton(
                    key: const ValueKey('open-deploy-wing'),
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => AdminPluginDeployPage(
                          createSession: () => PluginMultiProfileDeploySession(
                            server: fixture.http.server,
                            target: PluginDeployTarget.wing(
                              channel: WingPluginChannel.githubMain,
                            ),
                            currentProfileName: 'default',
                            readWingRelease: fixture.readWingRelease,
                          ),
                          openCardsChat: (req) => askedChat = req,
                        ),
                      ),
                    ),
                    child: const Text('Open Deploy'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('open-deploy-wing')));
      await tester.pumpAndSettle();
      expect(find.text('Deploy Wing'), findsOneWidget);

      // Hold work so deploy stays in-flight when user presses Back.
      final workGate = Completer<void>();
      fixture.installGatesByProfile['work'] = workGate;
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // No hovering overlay while already viewing Deploy Wing.
      expect(
        find.byKey(const ValueKey('plugin-deploy-overlay-card')),
        findsNothing,
      );

      // User presses Back while work is still deploying.
      await tester.tap(find.byType(BackButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Returned to Agent plugins, and hovering live card is visible above the UI.
      expect(find.text('Agent plugins'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin-deploy-overlay-card')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('plugin-deploy-overlay-pulse-box')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('plugin-deploy-overlay-card')),
          matching: find.textContaining('Deploying Wing Companion (2 of 2)'),
        ),
        findsOneWidget,
      );
      // Dismiss button is absent while running.
      expect(
        find.byKey(const ValueKey('plugin-deploy-overlay-dismiss')),
        findsNothing,
      );

      // Let work complete while user is on Agent plugins.
      workGate.complete();
      await tester.pumpAndSettle();

      // Settled card stays visible (because 2 profiles need conversation.cards) and shows dismiss.
      expect(find.text('Deployed to 2 profiles'), findsOneWidget);
      expect(
        find.text('2 profiles need conversation.cards approval in chat.'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('plugin-deploy-overlay-dismiss')),
        findsOneWidget,
      );

      // Tap hovering card to re-open Deploy Wing with full preserved statuses.
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-overlay-card')));
      await tester.pumpAndSettle();

      expect(find.text('Deploy Wing'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin-deploy-overlay-card')),
        findsNothing,
      );
      expect(find.text('Done'), findsNWidgets(2));
      expect(
        find.byKey(const ValueKey('plugin-deploy-cards-all')),
        findsOneWidget,
      );

      // Global default chat button still works after returning from hovering card!
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-cards-all')));
      await tester.pump();
      expect(askedChat?.owner.profileName, 'default');
      expect(askedChat?.prompt, contains('"butler"'));
      expect(askedChat?.prompt, contains('"work"'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Background deploy pauses cleanly on caution review while away and presents review dialog when user taps hovering card',
    (tester) async {
      final fixture = _MultiProfilePluginsFixture(
        profileNames: const ['default', 'work'],
      );
      addTearDown(fixture.http.server.close);
      fixture.cautionProfiles.add('work');

      final coordinator = PluginDeployCoordinator();
      addTearDown(coordinator.dispose);
      final navigatorKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        PluginDeployScope(
          coordinator: coordinator,
          openDeployPage: (active) {
            final session = active.activeSession;
            final nav = navigatorKey.currentState;
            if (session == null || session.isDisposed || nav == null) return;
            unawaited(
              nav.push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => AdminPluginDeployPage(
                    createSession: () => session,
                    existingSession: session,
                    initialMode: active.activeMode,
                    allowRemoveMode: active.allowRemoveMode,
                    openCardsChat: active.openCardsChat,
                  ),
                ),
              ),
            );
          },
          child: MaterialApp(
            navigatorKey: navigatorKey,
            theme: wingTheme(Brightness.light),
            builder: (context, child) => PluginDeployLayout(child: child!),
            home: Builder(
              builder: (context) => Scaffold(
                appBar: AppBar(title: const Text('Plugins Home')),
                body: Center(
                  child: ElevatedButton(
                    key: const ValueKey('open-deploy-custom'),
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => AdminPluginDeployPage(
                          createSession: () => PluginMultiProfileDeploySession(
                            server: fixture.http.server,
                            target: const PluginDeployTarget(
                              displayName: 'obsidian-notes',
                              pluginKey: 'obsidian-notes',
                              catalogName: 'obsidian-notes',
                            ),
                            currentProfileName: 'default',
                            readWingRelease: fixture.readWingRelease,
                          ),
                        ),
                      ),
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('open-deploy-custom')));
      await tester.pumpAndSettle();

      // Hold default install, start deploy, then press Back before work's caution arrives.
      final defaultGate = Completer<void>();
      fixture.installGatesByProfile['default'] = defaultGate;
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.byType(BackButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Plugins Home'), findsOneWidget);

      // Release default -> work triggers caution review while user is away!
      defaultGate.complete();
      await tester.pumpAndSettle();

      expect(find.text('Review required'), findsOneWidget);
      expect(
        find.text('Tap to review obsidian-notes for work'),
        findsOneWidget,
      );

      // Tap hovering card -> reopens deploy page and immediately shows caution review dialog.
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-overlay-card')));
      await tester.pumpAndSettle();

      expect(find.text('Security scan caution'), findsOneWidget);
      await tester.tap(find.byTooltip('Install anyway'));
      await tester.pumpAndSettle();

      expect(find.text('Deployed to 2 profiles'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Standalone Deploy page without PluginDeployScope warns instead of silently dropping Back while deploying',
    (tester) async {
      final fixture = _MultiProfilePluginsFixture(
        profileNames: const ['default', 'work'],
      );
      addTearDown(fixture.http.server.close);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                key: const ValueKey('push-standalone-deploy'),
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => AdminPluginDeployPage(
                      createSession: () => PluginMultiProfileDeploySession(
                        server: fixture.http.server,
                        target: PluginDeployTarget.wing(
                          channel: WingPluginChannel.githubMain,
                        ),
                        currentProfileName: 'default',
                        readWingRelease: fixture.readWingRelease,
                      ),
                    ),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('push-standalone-deploy')));
      await tester.pumpAndSettle();

      final gate = Completer<void>();
      fixture.installGatesByProfile['default'] = gate;
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Attempt Back -> warning dialog appears instead of silently ignoring or losing status.
      await tester.tap(find.byType(BackButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Deployment in progress'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('plugin-deploy-back-stay')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('plugin-deploy-back-stop')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('plugin-deploy-back-stay')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Deploy Wing'), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  for (final (dark, width, scale) in [
    (true, 390.0, 1.0),
    (false, 390.0, 1.0),
    (true, 320.0, 2.0),
    (false, 320.0, 2.0),
  ]) {
    testWidgets(
      'Global cards approval button and hovering deploy overlay render cleanly ($dark, $width, $scale)',
      (tester) async {
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final fixture = _MultiProfilePluginsFixture(
          profileNames: const ['default', 'butler', 'client-work', 'pace'],
        );
        addTearDown(fixture.http.server.close);
        for (final name in const ['default', 'butler']) {
          fixture.pluginsByProfile[name] = [
            {
              'key': 'wing',
              'name': 'wing',
              'source': 'user',
              'description': 'Wing companion plugin',
              'status': 'enabled',
              'version': '0.4.3',
              'installed_sha': 'a1b2c3d4e5f6',
            },
          ];
        }
        for (final name in const ['client-work', 'pace']) {
          fixture.pluginsByProfile[name] = [
            {
              'key': 'wing',
              'name': 'wing',
              'source': 'user',
              'description': 'Wing companion plugin',
              'status': 'enabled',
              'version': '0.4.0',
              'pinned_sha': '02c889d23afc',
            },
          ];
          fixture.cardsGrantedByProfile[name] = false;
        }

        final coordinator = PluginDeployCoordinator();
        addTearDown(coordinator.dispose);
        final navigatorKey = GlobalKey<NavigatorState>();
        final boundaryKey = GlobalKey();

        await tester.pumpWidget(
          PluginDeployScope(
            coordinator: coordinator,
            openDeployPage: (active) {
              final session = active.activeSession;
              final nav = navigatorKey.currentState;
              if (session == null || session.isDisposed || nav == null) return;
              unawaited(
                nav.push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => AdminPluginDeployPage(
                      createSession: () => session,
                      existingSession: session,
                      initialMode: active.activeMode,
                      allowRemoveMode: active.allowRemoveMode,
                      openCardsChat: active.openCardsChat,
                    ),
                  ),
                ),
              );
            },
            child: MaterialApp(
              navigatorKey: navigatorKey,
              theme: wingTheme(dark ? Brightness.dark : Brightness.light),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: RepaintBoundary(
                  key: boundaryKey,
                  child: PluginDeployLayout(child: child!),
                ),
              ),
              home: Builder(
                builder: (context) => Scaffold(
                  appBar: AppBar(title: const Text('Agent plugins')),
                  body: Center(
                    child: ElevatedButton(
                      key: const ValueKey('open-deploy-render'),
                      onPressed: () => Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => AdminPluginDeployPage(
                            createSession: () =>
                                PluginMultiProfileDeploySession(
                                  server: fixture.http.server,
                                  target: PluginDeployTarget.wing(
                                    channel: WingPluginChannel.githubMain,
                                  ),
                                  currentProfileName: 'butler',
                                  readWingRelease: fixture.readWingRelease,
                                ),
                            openCardsChat: (_) {},
                          ),
                        ),
                      ),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('open-deploy-render')));
        await tester.pumpAndSettle();

        final paceGate = Completer<void>();
        fixture.installGatesByProfile['pace'] = paceGate;
        await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Navigate back to inspect hovering overlay card render.
        await tester.tap(find.byType(BackButton));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(
          find.byKey(const ValueKey('plugin-deploy-overlay-card')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        if (Platform.environment['CAPTURE_PLUGIN_DEPLOY'] == 'true') {
          await tester.runAsync(() async {
            final dir = Directory('build/design-previews/plugin-deploy');
            dir.createSync(recursive: true);
            final boundary =
                boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 2);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            final mode = dark ? 'dark' : 'light';
            final scaleLabel = scale == 2.0 ? '200' : '100';
            File(
              '${dir.path}/overlay-running-$mode-$scaleLabel.png',
            ).writeAsBytesSync(data!.buffer.asUint8List());
          });
        }

        // Complete deploy, tap overlay to return, and inspect global cards button render.
        paceGate.complete();
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('plugin-deploy-overlay-card')),
        );
        await tester.pumpAndSettle();

        if (find.byKey(const ValueKey('plugin-deploy-cards-all')).evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            find.byKey(const ValueKey('plugin-deploy-cards-all')),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
        }
        expect(
          find.byKey(const ValueKey('plugin-deploy-cards-all')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        if (Platform.environment['CAPTURE_PLUGIN_DEPLOY'] == 'true') {
          await tester.runAsync(() async {
            final dir = Directory('build/design-previews/plugin-deploy');
            dir.createSync(recursive: true);
            final boundary =
                boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 2);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            final mode = dark ? 'dark' : 'light';
            final scaleLabel = scale == 2.0 ? '200' : '100';
            File(
              '${dir.path}/cards-global-$mode-$scaleLabel.png',
            ).writeAsBytesSync(data!.buffer.asUint8List());
          });
        }
      },
    );
  }

  test(
    'Multi-profile deploy carries update caution approval to installs and reports mid-batch disconnects accurately without Hermes refusal copy',
    () async {
      final fixture = _MultiProfilePluginsFixture(
        profileNames: const ['default', 'butler', 'client-work'],
      );
      addTearDown(fixture.http.server.close);
      fixture.pluginsByProfile['default'] = [
        {
          'key': 'example-agent-skills',
          'name': 'example-agent-skills',
          'source': 'git',
          'description': 'Shared skills',
          'status': 'enabled',
          'version': '2.6.0',
          'update_available': true,
        },
      ];
      fixture.cautionProfiles.addAll(['default', 'butler']);

      final session = PluginMultiProfileDeploySession(
        server: fixture.http.server,
        target: const PluginDeployTarget(
          displayName: 'example-agent-skills',
          pluginKey: 'example-agent-skills',
          repo: 'https://git.example.com/example-org/agent-skills.git',
        ),
        currentProfileName: 'default',
        readWingRelease: fixture.readWingRelease,
      );
      addTearDown(session.dispose);

      await session.load();

      // Simulate gateway dropping while butler's install is in-flight and
      // remaining closed when client-work tries to refresh.
      fixture.disconnectOnInstallProfiles.add('butler');
      fixture.disconnectOnListProfiles.add('client-work');

      final observedSummaries = <String>[];
      session.addListener(() {
        final summary = session.state.profileNamed('default')?.outcomeSummary;
        if (summary != null) observedSummaries.add(summary);
      });

      final reviews = <ProfilePluginDeployReview>[];
      await session.deploy(
        const {'default', 'butler', 'client-work'},
        onReview: (review) async {
          reviews.add(review);
          return true;
        },
      );

      // Update caution was prompted once, showed "Applying approved update…",
      // and carried force: true straight into butler's install call.
      expect(reviews, hasLength(1));
      expect(reviews.single.isInstall, isFalse);
      expect(reviews.single.canForceScan, isTrue);
      expect(observedSummaries, contains('Applying approved update…'));
      expect(observedSummaries, isNot(contains('Applying approved install…')));

      final butlerInstall = fixture.rpcCalls.firstWhere(
        (c) => c['profile'] == 'butler' && c['action'] == 'install',
      );
      expect(butlerInstall['force'], isTrue);

      final defaultRow = session.state.profileNamed('default')!;
      final butlerRow = session.state.profileNamed('butler')!;
      final clientWorkRow = session.state.profileNamed('client-work')!;

      expect(defaultRow.phase, ProfileDeployPhase.succeeded);
      expect(defaultRow.outcomeSummary, 'Updated v2.6.1');

      expect(butlerRow.phase, ProfileDeployPhase.failed);
      expect(butlerRow.outcomeSummary, contains('could not be confirmed'));
      expect(butlerRow.outcomeSummary, isNot(contains('Hermes refused')));

      expect(clientWorkRow.phase, ProfileDeployPhase.failed);
      expect(
        clientWorkRow.outcomeSummary,
        contains('Connection to Hermes was interrupted'),
      );
      expect(clientWorkRow.outcomeSummary, isNot(contains('Hermes refused')));

      expect(
        session.state.failedProfiles.map((r) => r.profile.name),
        ['butler', 'client-work'],
      );
    },
  );

  test(
    'Non-forceable dangerous scan block on update presents findings once and halts remaining profiles',
    () async {
      final fixture = _MultiProfilePluginsFixture(
        profileNames: const ['default', 'butler', 'client-work'],
      );
      addTearDown(fixture.http.server.close);
      fixture.pluginsByProfile['default'] = [
        {
          'key': 'example-agent-skills',
          'name': 'example-agent-skills',
          'source': 'git',
          'description': 'Shared skills',
          'status': 'enabled',
          'version': '2.6.0',
          'update_available': true,
        },
      ];
      fixture.dangerousUpdateProfiles.add('default');

      final session = PluginMultiProfileDeploySession(
        server: fixture.http.server,
        target: const PluginDeployTarget(
          displayName: 'example-agent-skills',
          pluginKey: 'example-agent-skills',
          repo: 'https://git.example.com/example-org/agent-skills.git',
        ),
        currentProfileName: 'default',
        readWingRelease: fixture.readWingRelease,
      );
      addTearDown(session.dispose);

      await session.load();

      final reviews = <ProfilePluginDeployReview>[];
      await session.deploy(
        const {'default', 'butler', 'client-work'},
        onReview: (review) async {
          reviews.add(review);
          return false;
        },
      );

      expect(reviews, hasLength(1));
      expect(reviews.single.canForceScan, isFalse);
      expect(reviews.single.scanVerdict, 'dangerous');
      expect(reviews.single.scanFindings, hasLength(1));

      expect(
        session.state.profileNamed('default')!.phase,
        ProfileDeployPhase.blocked,
      );
      expect(
        session.state.profileNamed('butler')!.phase,
        ProfileDeployPhase.skipped,
      );
      expect(
        session.state.profileNamed('butler')!.outcomeSummary,
        'Skipped · Blocked by security scan',
      );
      expect(
        session.state.profileNamed('client-work')!.phase,
        ProfileDeployPhase.skipped,
      );
      // No install/update RPC was dispatched to butler or client-work.
      expect(
        fixture.rpcCalls.where(
          (c) =>
              c['profile'] != 'default' &&
              (c['action'] == 'install' || c['action'] == 'update'),
        ),
        isEmpty,
      );
    },
  );

  for (final (dark, width, scale) in [
    (true, 390.0, 1.0),
    (false, 390.0, 1.0),
    (true, 320.0, 2.0),
    (false, 320.0, 2.0),
  ]) {
    testWidgets(
      'Long plugin deploy title uses clean header and Wing pull-to-refresh ($dark, $width, $scale)',
      (tester) async {
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final fixture = _MultiProfilePluginsFixture(
          profileNames: const [
            'butler',
            'default',
            'client-work',
            'memory-eval',
            'pace',
            'reminder-inbox',
            'sluice-processing',
          ],
        );
        addTearDown(fixture.http.server.close);
        for (final name in const ['butler', 'default', 'client-work', 'pace']) {
          fixture.pluginsByProfile[name] = [
            {
              'key': 'example-agent-skills',
              'name': 'example-agent-skills',
              'source': 'git',
              'description': 'Shared agent skills',
              'status': 'enabled',
              'version': '2.6.1',
            },
          ];
        }

        final status = ServerConnectionStatus('Claw')
          ..accessAvailable()
          ..liveChanged('default', true);
        addTearDown(status.dispose);
        final boundaryKey = GlobalKey();

        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: wingTheme(dark ? Brightness.dark : Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: RepaintBoundary(
                key: boundaryKey,
                child: child!,
              ),
            ),
            home: ServerConnectionScope(
              status: status,
              child: AdminPluginDeployPage(
                allowRemoveMode: true,
                createSession: () => PluginMultiProfileDeploySession(
                  server: fixture.http.server,
                  target: const PluginDeployTarget(
                    displayName: 'example-agent-skills',
                    pluginKey: 'example-agent-skills',
                    repo: 'https://git.example.com/example-org/agent-skills.git',
                  ),
                  currentProfileName: 'butler',
                  readWingRelease: fixture.readWingRelease,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final appBarRect = tester.getRect(find.byType(WingAppBar));
        final contextRect = tester.getRect(find.byType(ServerConnectionLabel));
        final toggleRect = tester.getRect(
          find.byKey(const ValueKey('plugin-deploy-mode-toggle')),
        );

        // Page-level Refresh button is replaced by pull-to-refresh (StudioRefresh).
        expect(find.byTooltip('Refresh profiles'), findsNothing);
        expect(find.byType(StudioRefresh), findsOneWidget);
        if (scale == 1.0) {
          expect(
            appBarRect.bottom - contextRect.bottom,
            lessThanOrEqualTo(18),
          );
          expect(toggleRect.top - appBarRect.bottom, lessThanOrEqualTo(16));
        }
        expect(tester.takeException(), isNull);

        if (Platform.environment['CAPTURE_PLUGIN_DEPLOY'] == 'true') {
          await tester.runAsync(() async {
            final dir = Directory('build/design-previews/plugin-deploy');
            dir.createSync(recursive: true);
            final boundary =
                boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 2);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            final mode = dark ? 'dark' : 'light';
            final scaleLabel = scale == 2.0 ? '200' : '100';
            File(
              '${dir.path}/long-title-header-$mode-$scaleLabel.png',
            ).writeAsBytesSync(data!.buffer.asUint8List());
          });
          // Also capture mid-pull armed state showing the borderless Wing
          // fading into the opened space above the shifted content.
          final pull = await tester.startGesture(
            tester.getCenter(find.byType(ListView)),
          );
          for (var step = 0; step < 6; step++) {
            await pull.moveBy(const Offset(0, 48));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await tester.pump();
          final indicator = find.byKey(
            const ValueKey('studio-refresh-indicator'),
          );
          expect(indicator, findsOneWidget);
          expect(
            tester.getRect(indicator).bottom,
            lessThanOrEqualTo(
              tester
                  .getRect(
                    find.byKey(const ValueKey('plugin-deploy-mode-toggle')),
                  )
                  .top,
            ),
          );
          await tester.runAsync(() async {
            final dir = Directory('build/design-previews/plugin-deploy');
            final boundary =
                boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 2);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            final mode = dark ? 'dark' : 'light';
            final scaleLabel = scale == 2.0 ? '200' : '100';
            File(
              '${dir.path}/pull-gap-$mode-$scaleLabel.png',
            ).writeAsBytesSync(data!.buffer.asUint8List());
          });
          await pull.up();
          await tester.pumpAndSettle();
        } else {
          final beforeCalls = fixture.rpcCalls.length;
          await pullToRefresh(tester, settle: true);
          expect(fixture.rpcCalls.length, greaterThan(beforeCalls));
        }
      },
    );
  }

  testWidgets(
    'Clicking loading profiles in Deploy mode registers immediately, survives inventory completion, and prunes errored rows',
    (tester) async {
      final fixture = _MultiProfilePluginsFixture(
        profileNames: const [
          'default',
          'butler',
          'client-work',
          'pace',
          'memory-eval',
        ],
      );
      addTearDown(fixture.http.server.close);
      fixture.disconnectOnListProfiles.add('memory-eval');

      // Seed cached current-profile inventory just like opening from Agent plugins.
      final currentSession = fixture.sessionFor('default');
      addTearDown(currentSession.dispose);
      await currentSession.refresh();

      final butlerGate = Completer<void>();
      final clientWorkGate = Completer<void>();
      final paceGate = Completer<void>();
      final memoryEvalGate = Completer<void>();
      fixture.listGatesByProfile['butler'] = butlerGate;
      fixture.listGatesByProfile['client-work'] = clientWorkGate;
      fixture.listGatesByProfile['pace'] = paceGate;
      fixture.listGatesByProfile['memory-eval'] = memoryEvalGate;

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginDeployPage(
            initialSelection: PluginMultiProfileInitialSelection.currentProfile,
            createSession: () => PluginMultiProfileDeploySession.fromProfileSession(
              currentSession,
              const PluginDeployTarget(
                displayName: 'agent-delegation-skills',
                pluginKey: 'agent-delegation-skills',
                repo: 'https://git.example.com/example-org/agent-delegation-skills',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      StudioSelectionTile tileFor(String name) => tester.widget<StudioSelectionTile>(
        find.byKey(ValueKey('plugin-deploy-profile-$name')),
      );

      // default is already loaded and pre-selected while the other 4 are still checking.
      expect(tileFor('default').value, isTrue);
      expect(tileFor('client-work').value, isFalse);
      expect(tileFor('client-work').onChanged, isNotNull);
      expect(find.text('1 selected · Checking profiles…'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const ValueKey('plugin-deploy-confirm')),
            )
            .onPressed,
        isNull,
      );

      // Tap client-work, pace, and memory-eval WHILE their skeleton bars are still loading.
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-profile-client-work')));
      await tester.pump();
      expect(tileFor('client-work').value, isTrue);
      expect(find.text('2 selected · Checking profiles…'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('plugin-deploy-profile-pace')));
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-profile-memory-eval')));
      await tester.pump();
      expect(tileFor('pace').value, isTrue);
      expect(tileFor('memory-eval').value, isTrue);
      expect(find.text('4 selected · Checking profiles…'), findsOneWidget);

      // Finish butler first, tap butler while others are still loading.
      butlerGate.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-profile-butler')));
      await tester.pump();
      expect(tileFor('butler').value, isTrue);
      expect(find.text('5 selected · Checking profiles…'), findsOneWidget);

      // Settle remaining profiles: client-work & pace succeed; memory-eval errors.
      clientWorkGate.complete();
      paceGate.complete();
      memoryEvalGate.complete();
      await tester.pumpAndSettle();

      // Every valid click stayed registered; errored memory-eval was pruned cleanly.
      expect(tileFor('default').value, isTrue);
      expect(tileFor('butler').value, isTrue);
      expect(tileFor('client-work').value, isTrue);
      expect(tileFor('pace').value, isTrue);
      expect(tileFor('memory-eval').value, isFalse);
      expect(tileFor('memory-eval').onChanged, isNull);
      expect(find.text('4 of 4 selected'), findsOneWidget);

      // Confirm button now dispatches to all 4 retained profiles.
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-confirm')));
      await tester.pumpAndSettle();
      final installedProfiles = fixture.rpcCalls
          .where((c) => c['action'] == 'install')
          .map((c) => c['profile'])
          .toSet();
      expect(
        installedProfiles,
        equals({'default', 'butler', 'client-work', 'pace'}),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Deselecting defaults and custom clicks during loading survive settlement across currentProfile, smart, and all modes',
    (tester) async {
      // 1. currentProfile mode: unselecting default while loading stays unselected.
      {
        final fixture = _MultiProfilePluginsFixture(
          profileNames: const ['default', 'butler', 'work'],
        );
        addTearDown(fixture.http.server.close);
        final butlerGate = Completer<void>();
        final workGate = Completer<void>();
        fixture.listGatesByProfile['butler'] = butlerGate;
        fixture.listGatesByProfile['work'] = workGate;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: AdminPluginDeployPage(
              key: UniqueKey(),
              initialSelection: PluginMultiProfileInitialSelection.currentProfile,
              createSession: () => PluginMultiProfileDeploySession(
                server: fixture.http.server,
                target: const PluginDeployTarget(
                  displayName: 'custom-plugin',
                  pluginKey: 'custom-plugin',
                  repo: 'https://example.invalid/custom-plugin',
                ),
                currentProfileName: 'default',
                readWingRelease: fixture.readWingRelease,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Unselect default and select still-loading work.
        await tester.tap(find.byKey(const ValueKey('plugin-deploy-profile-default')));
        await tester.tap(find.byKey(const ValueKey('plugin-deploy-profile-work')));
        await tester.pump();

        butlerGate.complete();
        workGate.complete();
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<StudioSelectionTile>(
                find.byKey(const ValueKey('plugin-deploy-profile-default')),
              )
              .value,
          isFalse,
        );
        expect(
          tester
              .widget<StudioSelectionTile>(
                find.byKey(const ValueKey('plugin-deploy-profile-work')),
              )
              .value,
          isTrue,
        );
        expect(find.text('1 of 3 selected'), findsOneWidget);
      }

      // 2. smart mode: explicit click on up-to-date profile while loading is not overwritten by needsSync default.
      {
        final fixture = _MultiProfilePluginsFixture(
          profileNames: const ['default', 'butler', 'research'],
        );
        addTearDown(fixture.http.server.close);
        fixture.pluginsByProfile['research'] = [
          {
            'key': 'custom-plugin',
            'name': 'custom-plugin',
            'source': 'git',
            'description': 'Custom',
            'status': 'enabled',
            'version': '1.0.0',
          },
        ];
        final butlerGate = Completer<void>();
        final researchGate = Completer<void>();
        fixture.listGatesByProfile['butler'] = butlerGate;
        fixture.listGatesByProfile['research'] = researchGate;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: AdminPluginDeployPage(
              key: UniqueKey(),
              initialSelection: PluginMultiProfileInitialSelection.smart,
              createSession: () => PluginMultiProfileDeploySession(
                server: fixture.http.server,
                target: const PluginDeployTarget(
                  displayName: 'custom-plugin',
                  pluginKey: 'custom-plugin',
                  repo: 'https://example.invalid/custom-plugin',
                ),
                currentProfileName: 'default',
                readWingRelease: fixture.readWingRelease,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        await tester.tap(find.byKey(const ValueKey('plugin-deploy-profile-research')));
        await tester.pump();

        butlerGate.complete();
        researchGate.complete();
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<StudioSelectionTile>(
                find.byKey(const ValueKey('plugin-deploy-profile-research')),
              )
              .value,
          isTrue,
        );
        expect(
          tester
              .widget<StudioSelectionTile>(
                find.byKey(const ValueKey('plugin-deploy-profile-butler')),
              )
              .value,
          isFalse,
        );
        expect(find.text('1 of 3 selected'), findsOneWidget);
      }

      // 3. all mode: starts all selected immediately; deselecting a loading profile stays deselected.
      {
        final fixture = _MultiProfilePluginsFixture(
          profileNames: const ['default', 'butler', 'work'],
        );
        addTearDown(fixture.http.server.close);
        final butlerGate = Completer<void>();
        final workGate = Completer<void>();
        fixture.listGatesByProfile['butler'] = butlerGate;
        fixture.listGatesByProfile['work'] = workGate;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: AdminPluginDeployPage(
              key: UniqueKey(),
              initialSelection: PluginMultiProfileInitialSelection.all,
              createSession: () => PluginMultiProfileDeploySession(
                server: fixture.http.server,
                target: const PluginDeployTarget(
                  displayName: 'custom-plugin',
                  pluginKey: 'custom-plugin',
                  repo: 'https://example.invalid/custom-plugin',
                ),
                currentProfileName: 'default',
                readWingRelease: fixture.readWingRelease,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.text('3 selected · Checking profiles…'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('plugin-deploy-profile-work')));
        await tester.pump();
        expect(find.text('2 selected · Checking profiles…'), findsOneWidget);

        butlerGate.complete();
        workGate.complete();
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<StudioSelectionTile>(
                find.byKey(const ValueKey('plugin-deploy-profile-work')),
              )
              .value,
          isFalse,
        );
        expect(find.text('2 of 3 selected'), findsOneWidget);
      }
    },
  );

  testWidgets(
    'Clicking loading profiles in Remove mode retains removable selections and prunes bundled or missing rows',
    (tester) async {
      final fixture = _MultiProfilePluginsFixture(
        profileNames: const ['butler', 'work', 'lab', 'archived'],
      );
      addTearDown(fixture.http.server.close);
      fixture.pluginsByProfile['butler'] = [
        {
          'key': 'weixin',
          'name': 'weixin',
          'source': 'user',
          'description': 'Weixin plugin',
          'status': 'enabled',
          'version': '2.0.2',
        },
      ];
      fixture.pluginsByProfile['work'] = [
        {
          'key': 'weixin',
          'name': 'weixin',
          'source': 'user',
          'description': 'Weixin plugin',
          'status': 'enabled',
          'version': '2.0.2',
        },
      ];
      fixture.pluginsByProfile['lab'] = [
        {
          'key': 'weixin',
          'name': 'weixin',
          'source': 'bundled',
          'description': 'Weixin plugin',
          'status': 'enabled',
          'version': '2.0.2',
        },
      ];
      fixture.pluginsByProfile['archived'] = [];

      final currentSession = fixture.sessionFor('butler');
      addTearDown(currentSession.dispose);
      await currentSession.refresh();

      final workGate = Completer<void>();
      final labGate = Completer<void>();
      final archivedGate = Completer<void>();
      fixture.listGatesByProfile['work'] = workGate;
      fixture.listGatesByProfile['lab'] = labGate;
      fixture.listGatesByProfile['archived'] = archivedGate;

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginDeployPage(
            initialMode: PluginMultiProfileMode.remove,
            allowRemoveMode: true,
            initialSelection: PluginMultiProfileInitialSelection.currentProfile,
            createSession: () => PluginMultiProfileDeploySession.fromProfileSession(
              currentSession,
              const PluginDeployTarget(
                displayName: 'weixin',
                pluginKey: 'weixin',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      StudioSelectionTile tileFor(String name) => tester.widget<StudioSelectionTile>(
        find.byKey(ValueKey('plugin-deploy-profile-$name')),
      );

      // butler (cached removable) is already pre-selected; loading rows are tappable.
      expect(tileFor('butler').value, isTrue);
      expect(find.text('1 selected · Checking profiles…'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('plugin-deploy-profile-work')));
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-profile-lab')));
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-profile-archived')));
      await tester.pump();
      expect(tileFor('work').value, isTrue);
      expect(tileFor('lab').value, isTrue);
      expect(tileFor('archived').value, isTrue);
      expect(find.text('4 selected · Checking profiles…'), findsOneWidget);

      workGate.complete();
      labGate.complete();
      archivedGate.complete();
      await tester.pumpAndSettle();

      // butler & work stay selected; bundled lab & missing archived are pruned and disabled.
      expect(tileFor('butler').value, isTrue);
      expect(tileFor('work').value, isTrue);
      expect(tileFor('lab').value, isFalse);
      expect(tileFor('lab').onChanged, isNull);
      expect(tileFor('archived').value, isFalse);
      expect(tileFor('archived').onChanged, isNull);
      expect(find.text('2 of 2 selected'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final (dark, width, scale) in [
    (true, 390.0, 1.0),
    (false, 390.0, 1.0),
    (true, 320.0, 2.0),
    (false, 320.0, 2.0),
  ]) {
    testWidgets(
      'Selected loading profile rows stay clean and legible while checking ($dark, $width, $scale)',
      (tester) async {
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final fixture = _MultiProfilePluginsFixture(
          profileNames: const [
            'default',
            'butler',
            'client-work',
            'memory-eval',
            'pace',
          ],
        );
        addTearDown(fixture.http.server.close);
        final currentSession = fixture.sessionFor('default');
        addTearDown(currentSession.dispose);
        await currentSession.refresh();

        final butlerGate = Completer<void>();
        final clientWorkGate = Completer<void>();
        final memoryEvalGate = Completer<void>();
        final paceGate = Completer<void>();
        fixture.listGatesByProfile['butler'] = butlerGate;
        fixture.listGatesByProfile['client-work'] = clientWorkGate;
        fixture.listGatesByProfile['memory-eval'] = memoryEvalGate;
        fixture.listGatesByProfile['pace'] = paceGate;

        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: wingTheme(dark ? Brightness.dark : Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: RepaintBoundary(
                key: boundaryKey,
                child: child!,
              ),
            ),
            home: AdminPluginDeployPage(
              key: UniqueKey(),
              initialSelection: PluginMultiProfileInitialSelection.currentProfile,
              createSession: () => PluginMultiProfileDeploySession.fromProfileSession(
                currentSession,
                const PluginDeployTarget(
                  displayName: 'agent-delegation-skills',
                  pluginKey: 'agent-delegation-skills',
                  repo: 'https://git.example.com/example-org/agent-delegation-skills',
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final clientWorkFinder = find.byKey(
          const ValueKey('plugin-deploy-profile-client-work'),
        );
        await tester.scrollUntilVisible(
          clientWorkFinder,
          160,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(clientWorkFinder);
        await tester.pump();
        await tester.tap(clientWorkFinder);
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.text('2 selected · Checking profiles…'), findsOneWidget);
        expect(tester.takeException(), isNull);

        if (Platform.environment['CAPTURE_PLUGIN_DEPLOY'] == 'true') {
          await tester.runAsync(() async {
            final dir = Directory('build/design-previews/plugin-deploy');
            dir.createSync(recursive: true);
            final boundary =
                boundaryKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 2);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            final mode = dark ? 'dark' : 'light';
            final scaleLabel = scale == 2.0 ? '200' : '100';
            File(
              '${dir.path}/loading-selection-$mode-$scaleLabel.png',
            ).writeAsBytesSync(data!.buffer.asUint8List());
          });
        }

        butlerGate.complete();
        clientWorkGate.complete();
        memoryEvalGate.complete();
        paceGate.complete();
        await tester.pumpAndSettle();
        expect(find.text('2 of 5 selected'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'AdminPluginDeployPage remove mode confirms forced removal via adminConfirmAction on remote-profile refusal',
    (tester) async {
      final fixture = _MultiProfilePluginsFixture(
        profileNames: const ['default', 'work'],
      );
      addTearDown(fixture.http.server.close);
      fixture.pluginsByProfile['default'] = [
        {
          'key': 'cloud-runner',
          'name': 'cloud-runner',
          'source': 'user',
          'description': 'Runs remote profiles',
          'status': 'enabled',
          'version': '1.0.0',
        },
      ];
      final baseRpc = fixture.http.rpcOverride!;
      Completer<void>? forceRemoveGate;
      final removeCalls = <Map<String, dynamic>>[];
      fixture.http.rpcOverride = (method, params) async {
        if (params['action'] == 'remove') {
          removeCalls.add({...params});
          if (params['force'] != true) {
            throw JsonRpcError(
              'plugins.manage',
              "Cannot remove plugin 'cloud-runner' while it is running profile 'work' elsewhere. "
              "Turn it off for profile 'work' first, or pass --force.",
              code: 5026,
            );
          }
          if (forceRemoveGate != null) {
            await forceRemoveGate.future;
          }
        }
        return baseRpc(method, params);
      };

      final currentSession = fixture.sessionFor('default');
      addTearDown(currentSession.dispose);
      await currentSession.refresh();

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginDeployPage(
            initialMode: PluginMultiProfileMode.remove,
            initialSelection: PluginMultiProfileInitialSelection.currentProfile,
            allowRemoveMode: true,
            createSession: () =>
                PluginMultiProfileDeploySession.fromProfileSession(
                  currentSession,
                  const PluginDeployTarget(
                    displayName: 'cloud-runner',
                    pluginKey: 'cloud-runner',
                  ),
                ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('plugin-remove-confirm')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('plugin-remove-dialog-confirm')),
      );
      await tester.pumpAndSettle();

      // Refusal triggers adminConfirmAction override dialog.
      expect(find.text('Remove cloud-runner anyway?'), findsOneWidget);
      expect(find.textContaining('profile "work"'), findsOneWidget);

      // Confirm keeps dialog open with busy state while forced remove runs.
      forceRemoveGate = Completer<void>();
      await tester.tap(find.byTooltip('Remove anyway'));
      await tester.pump();
      expect(find.text('Remove cloud-runner anyway?'), findsOneWidget);
      expect(find.bySemanticsLabel('Removing cloud-runner'), findsOneWidget);

      forceRemoveGate.complete();
      forceRemoveGate = null;
      await tester.pumpAndSettle();

      expect(find.text('Remove cloud-runner anyway?'), findsNothing);
      expect(removeCalls, hasLength(2));
      expect(removeCalls.first['force'], isNull);
      expect(removeCalls.last['force'], isTrue);
      expect(find.text('Removed'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Inline Wing channel Update button opens Deploy Wing with outdated GitHub main profiles marked Update available and counted in Needs sync',
    (tester) async {
      final fixture = _MultiProfilePluginsFixture();
      addTearDown(fixture.http.server.close);

      // alfred: on GitHub main v0.4.2 while latest GitHub release is v0.4.3
      // (Hermes cached update_available is false).
      fixture.pluginsByProfile['default'] = [
        {
          'key': 'wing',
          'name': 'wing',
          'source': 'user',
          'description': 'Wing companion plugin',
          'status': 'enabled',
          'version': '0.4.2',
          'installed_sha': '1809c42000000000000000000000000000000000',
          'update_available': false,
        },
      ];
      fixture.pluginsByProfile['butler'] = [
        {
          'key': 'wing',
          'name': 'wing',
          'source': 'user',
          'description': 'Wing companion plugin',
          'status': 'enabled',
          'version': '0.4.3',
          'installed_sha': 'a1b2c3d4e5f60123456789000000000000000000',
          'update_available': false,
        },
      ];
      fixture.pluginsByProfile['work'] = [
        {
          'key': 'wing',
          'name': 'wing',
          'source': 'user',
          'description': 'Wing companion plugin',
          'status': 'enabled',
          'version': '0.4.2',
          'installed_sha': '1809c42000000000000000000000000000000000',
          'update_available': false,
        },
      ];
      fixture.pluginsByProfile['research'] = [];

      final detailSession = fixture.sessionFor('default');
      addTearDown(detailSession.dispose);
      await detailSession.refresh();

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminPluginDetailPage(
            session: detailSession,
            pluginKey: 'wing',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Button moved from AppBar into the active GitHub main row.
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byKey(const ValueKey('plugin-detail-deploy-action')),
        ),
        findsNothing,
      );
      final inlineAction = find.descendant(
        of: find.byKey(const ValueKey('wing-channel-github')),
        matching: find.byKey(const ValueKey('plugin-detail-deploy-action')),
      );
      expect(inlineAction, findsOneWidget);

      // Tap opens Deploy Wing with current profile selected and accurate Update available status.
      await tester.tap(inlineAction);
      await tester.pumpAndSettle();
      expect(find.text('Deploy Wing'), findsOneWidget);
      expect(find.text('1 of 4 selected'), findsOneWidget);
      expect(
        find.text('v0.4.2 · GitHub main · Update available (v0.4.3)'),
        findsNWidgets(2),
      );
      expect(find.text('v0.4.3 · GitHub main · Up to date'), findsOneWidget);
      // default, work (outdated v0.4.2) + research (missing) = 3 need sync.
      expect(find.text('Needs sync (3)'), findsOneWidget);

      // Close and long-press inline button -> opens Deploy Wing with ALL 4 selected.
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-close')));
      await tester.pumpAndSettle();
      await tester.longPress(inlineAction);
      await tester.pumpAndSettle();
      expect(find.text('Deploy Wing'), findsOneWidget);
      expect(find.text('4 of 4 selected'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

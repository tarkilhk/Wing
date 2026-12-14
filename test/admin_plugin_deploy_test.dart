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
import 'package:wing/core/services/plugin_multi_profile_deploy_session.dart';
import 'package:wing/core/services/profile_plugins_session.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/studio_operation_banner.dart';

import 'support/administration_fixture.dart';
import 'support/form_family_capture.dart';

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
        return {
          'profile': profile,
          'config': {
            'capabilities': {
              'wing': {
                'conversation.cards': cardsGrantedByProfile[profile] ?? true,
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
  final Set<String> failProfiles = {};
  final Set<String> cautionProfiles = {};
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
      final key = (params['key'] ?? params['name']) as String?;
      pluginsByProfile[profile]?.removeWhere(
        (r) => r['key'] == key || r['name'] == key,
      );
      cardsGrantedByProfile[profile] = false;
      return {'ok': true, 'name': key ?? 'wing'};
    }

    if (action == 'install') {
      if (installGate != null) {
        final gate = installGate!;
        installGate = null;
        await gate.future;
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

      // Open Deploy to profiles from the detail AppBar action while discovery is held.
      fixture.discoverGate = Completer<void>();
      await tester.tap(
        find.byKey(const ValueKey('plugin-detail-deploy-profiles-action')),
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

      // Release discovery & inventory reads.
      fixture.discoverGate!.complete();
      fixture.discoverGate = null;
      await tester.pumpAndSettle();

      // Smart default: butler (Pinned), work (Official catalog), and research (Not installed)
      // are pre-selected (3 of 4 selected), while default (already GitHub main) is not.
      expect(find.text('3 of 4 selected'), findsOneWidget);
      expect(find.text('Needs sync (3)'), findsOneWidget);
      expect(find.text('Missing (1)'), findsOneWidget);

      // Quick-select chips work: All (4) -> 4 of 4 -> Needs sync (3) -> 3 of 4.
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-select-all')));
      await tester.pumpAndSettle();
      expect(find.text('4 of 4 selected'), findsOneWidget);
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

      // Tap "Deploy to multiple profiles" inside the inspect confirmation dialog.
      await tester.tap(
        find.byKey(const ValueKey('plugin-inspect-deploy-profiles')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Deploy obsidian-notes'), findsOneWidget);
      // Fresh Market install pre-selects current profile (default).
      expect(find.text('1 of 3 selected'), findsOneWidget);

      // Select all 3 profiles and deploy.
      await tester.tap(find.byKey(const ValueKey('plugin-deploy-select-all')));
      await tester.pumpAndSettle();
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
}

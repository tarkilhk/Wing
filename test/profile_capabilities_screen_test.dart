import 'package:wing/core/widgets/activity/skill_document_viewer.dart';
import 'package:wing/core/services/profile_capabilities_session.dart';
import 'package:wing/core/models/profile_capabilities.dart';
import 'package:wing/core/widgets/studio_operation_banner.dart';
import 'package:wing/core/widgets/studio_select.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/screens/profile_capabilities_screen.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profiles_repository.dart';
import 'helpers/pump_markdown_widget.dart';

final _scope = WorkspaceScope(connectionId: 'server-a', profileName: 'work');
const _profiles = ProfileDiscovery(
  profiles: [HermesProfile(name: 'work')],
  currentName: 'work',
  activeName: 'default',
);

ProfileGateway _gateway({
  required ScopedGet get,
  ScopedPost? put,
  bool skillsOnly = true,
}) => ProfileGateway(
  scope: _scope,
  get: (path, query) => skillsOnly && path == 'tools/toolsets'
      ? Future.value({'data': []})
      : get(path, query),
  ownedPut: put == null
      ? null
      : (path, body, canDispatch, onDispatched) async {
          if (!canDispatch()) throw StateError('Retired command');
          onDispatched();
          return put(path, body);
        },
  rpc: (_, _) async => {},
  discover: () async => _profiles,
);

Future<void> _show(WidgetTester tester, ProfileGateway gateway) async {
  await tester.pumpWidget(
    MaterialApp(
      home: ProfileCapabilitiesScreen(
        onToolSetup: (_) async {},
        onLibrary: () async {},
        onHub: () async {},
        onPlugins: () async {},
        onConnectedApps: () async {},
        onMcpConnectors: () async {},
        createSession: () => ProfileCapabilitiesSession(gateway),
        connectionLabel: 'Server A',
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Installed skills'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'readiness filter is display-only and library return refreshes inventory',
    (tester) async {
      var reads = 0;
      var libraryOpened = false;
      final gateway = _gateway(
        skillsOnly: false,
        get: (path, _) async {
          if (path != 'tools/toolsets') throw StateError(path);
          reads++;
          return {
            'data': [
              {'name': 'ready', 'enabled': true, 'configured': true},
              {'name': 'missing', 'enabled': false, 'configured': false},
              if (libraryOpened)
                {'name': 'new-tool', 'enabled': true, 'configured': true},
            ],
          };
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ProfileCapabilitiesScreen(
            connectionLabel: 'Server A',
            createSession: () => ProfileCapabilitiesSession(gateway),
            onToolSetup: (_) async {},
            onLibrary: () async {
              libraryOpened = true;
            },
            onHub: () async {},
            onPlugins: () async {},
            onConnectedApps: () async {},
            onMcpConnectors: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(StudioSelect<ProfileCapabilityFilter>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Needs setup').last);
      await tester.pumpAndSettle();
      expect(find.text('missing'), findsOneWidget);
      expect(find.text('ready'), findsNothing);
      expect(reads, 1);
      await tester.tap(find.byType(StudioSelect<ProfileCapabilityFilter>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All capabilities').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skill library'));
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(find.text('new-tool'), findsOneWidget);
      expect(find.text('Skill Hub'), findsOneWidget);
      await tester.tap(find.byTooltip('Manage capabilities'));
      await tester.pumpAndSettle();
      expect(find.text('Agent plugins'), findsOneWidget);
      expect(find.text('Connected apps'), findsOneWidget);
      expect(find.text('MCP connectors'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'skill toggle stays on captured profile and refreshes server state',
    (tester) async {
      var enabled = false;
      var reads = 0;
      String? writtenPath;
      Map<String, dynamic>? writtenBody;
      await _show(
        tester,
        _gateway(
          get: (path, query) async {
            expect(path, 'skills');
            expect(query, {'profile': 'work'});
            reads++;
            return {
              'data': [
                {
                  'name': 'research',
                  'description': 'Research sources',
                  'enabled': enabled,
                },
              ],
            };
          },
          put: (path, body) async {
            writtenPath = path;
            writtenBody = body;
            enabled = body['enabled'] == true;
            return {'ok': true, 'name': 'research', 'enabled': enabled};
          },
        ),
      );
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(writtenPath, 'skills/toggle?profile=work');
      expect(writtenBody, {'name': 'research', 'enabled': true});
      expect(reads, 2);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      expect(find.text('Saved on the server for work.'), findsOneWidget);
    },
  );

  testWidgets('rejected toggle preserves state and does not claim success', (
    tester,
  ) async {
    await _show(
      tester,
      _gateway(
        get: (_, _) async => {
          'data': [
            {'name': 'research', 'enabled': true},
          ],
        },
        put: (_, _) async => {
          'ok': false,
          'name': 'research',
          'enabled': false,
        },
      ),
    );
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    expect(find.textContaining('could not be confirmed'), findsOneWidget);
    expect(find.text('Saved on the server for work.'), findsNothing);
  });

  testWidgets(
    'late skill load cannot replace tools and unconfigured enable requires consent',
    (tester) async {
      final skills = Completer<Map<String, dynamic>>();
      var writes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: ProfileCapabilitiesScreen(
            onToolSetup: (_) async {},
            onLibrary: () async {},
            onHub: () async {},
            onPlugins: () async {},
            onConnectedApps: () async {},
            onMcpConnectors: () async {},
            connectionLabel: 'Server A',
            createSession: () => ProfileCapabilitiesSession(
              _gateway(
                skillsOnly: false,
                get: (path, _) => path == 'skills'
                    ? skills.future
                    : Future.value({
                        'data': [
                          {
                            'name': 'browser',
                            'label': 'Browser',
                            'description': 'Browse pages',
                            'enabled': false,
                            'configured': false,
                            'tools': ['browse'],
                          },
                        ],
                      }),
                put: (_, _) async {
                  writes++;
                  return {};
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Installed skills'));
      await tester.pump();
      await tester.tap(find.text('Capabilities'));
      await tester.pumpAndSettle();
      skills.complete({
        'data': [
          {'name': 'wrong-old-result', 'enabled': true},
        ],
      });
      await tester.pumpAndSettle();
      expect(find.text('Browser'), findsOneWidget);
      expect(find.text('wrong-old-result'), findsNothing);
      expect(find.textContaining('Setup needed'), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.textContaining('existing setup process'), findsOneWidget);
      await tester.tap(find.byTooltip('Cancel'));
      await tester.pumpAndSettle();
      expect(writes, 0);
    },
  );

  testWidgets(
    'instructions use selected profile and search only changes display',
    (tester) async {
      await _show(
        tester,
        _gateway(
          get: (path, query) async {
            expect(query['profile'], 'work');
            if (path == 'skills/content') {
              expect(query['name'], 'research');
              return {
                'name': 'research',
                'content': 'Read the original sources.',
              };
            }
            return {
              'data': [
                {
                  'name': 'research',
                  'enabled': true,
                  'description': 'Find evidence',
                },
                {'name': 'writing', 'enabled': false},
              ],
            };
          },
        ),
      );
      await tester.enterText(find.byType(TextField), 'evidence');
      await tester.pumpAndSettle();
      expect(find.text('writing'), findsNothing);
      expect(find.text('Read instructions'), findsNothing);
      expect(find.text('Find evidence'), findsNothing);
      await tester.tap(find.byTooltip('Read instructions for research'));
      await tester.pumpAndSettle();
      await tester.settleMarkdown();
      expect(find.byType(SkillDocumentViewer), findsOneWidget);
      expect(find.text('Read the original sources.'), findsOneWidget);
    },
  );

  testWidgets(
    'capability toggle shows immediate pulsing banner, Saving capability header Wing, 5s green confirmation with server notice, and clears cleanly on error',
    (tester) async {
      var enabled = false;
      Completer<Map<String, dynamic>>? pendingPut;
      final gateway = _gateway(
        skillsOnly: false,
        get: (path, _) async {
          expect(path, 'tools/toolsets');
          return {
            'data': [
              {
                'name': 'browser',
                'label': 'Browser',
                'description': 'Browse pages',
                'enabled': enabled,
                'configured': false,
                'tools': ['browse'],
              },
            ],
          };
        },
        put: (path, body) {
          expect(path, 'tools/toolsets/browser?profile=work');
          return pendingPut!.future;
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ProfileCapabilitiesScreen(
            onToolSetup: (_) async {},
            onLibrary: () async {},
            onHub: () async {},
            onPlugins: () async {},
            onConnectedApps: () async {},
            onMcpConnectors: () async {},
            createSession: () => ProfileCapabilitiesSession(gateway),
            connectionLabel: 'Server A',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open consent dialog for unconfigured capability: banner must stay hidden until confirmed.
      pendingPut = Completer<Map<String, dynamic>>();
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('capabilities-operation-banner')),
        findsNothing,
      );

      // Confirm enable: immediate frame-0 pulsing banner + header Wing "Saving capability" (no progress ring).
      await tester.tap(find.byTooltip('Enable capability'));
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const ValueKey('capabilities-operation-banner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('capabilities-operation-pulse-box')),
        findsOneWidget,
      );
      expect(find.text('Saving Browser…'), findsOneWidget);
      expect(find.bySemanticsLabel('Saving capability'), findsOneWidget);
      expect(find.bySemanticsLabel('Loading capabilities'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // Complete toggle with server setup notice -> settles to 5s green confirmation carrying server notice.
      enabled = true;
      pendingPut.complete({
        'ok': true,
        'name': 'browser',
        'enabled': true,
        'post_setup_started': 'browser',
      });
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('capabilities-operation-success-icon')),
        findsOneWidget,
      );
      expect(find.text('Browser enabled'), findsOneWidget);
      expect(
        find.text(
          'Saved. Hermes started server setup; refresh to check readiness.',
        ),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Saving capability'), findsNothing);

      // Auto-dismisses cleanly after 5 seconds.
      await tester.pump(studioOperationConfirmationDuration);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('capabilities-operation-banner')),
        findsNothing,
      );
      expect(
        find.text(
          'Saved. Hermes started server setup; refresh to check readiness.',
        ),
        findsNothing,
      );

      // Disabling without dialog starts pulsing immediately on frame 0, then clears cleanly on failure.
      pendingPut = Completer<Map<String, dynamic>>();
      await tester.tap(find.byType(Switch));
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const ValueKey('capabilities-operation-pulse-box')),
        findsOneWidget,
      );
      expect(find.text('Saving Browser…'), findsOneWidget);

      pendingPut.completeError(StateError('Server unreachable'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('capabilities-operation-banner')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('capabilities-operation-success-icon')),
        findsNothing,
      );
      expect(find.textContaining('could not be confirmed'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'ProfileCapability.decode allows colliding names with distinct paths and rejects true duplicates',
    () {
      const revokedNotice =
          'Revoked by security advisory #88: exfiltrates tokens. Remove from disk immediately.';
      final rows = ProfileCapability.decode({
        'data': [
          {
            'name': 'research',
            'description': 'Clean research skill',
            'category': 'productivity',
            'provenance': 'agent',
            'path': '/profiles/work/skills/clean/research',
            'enabled': true,
          },
          {
            'name': 'research',
            'description': revokedNotice,
            'category': 'productivity',
            'provenance': 'hub',
            'path': '/profiles/work/skills/revoked/research',
            'enabled': false,
            'revoked': '  $revokedNotice  ',
          },
        ],
      }, ProfileCapabilityKind.skills);

      expect(rows, hasLength(2));
      expect(rows[0].isRevoked, isFalse);
      expect(rows[0].identityKey, '/profiles/work/skills/clean/research');
      expect(rows[0].pickable, isTrue);
      expect(rows[1].isRevoked, isTrue);
      expect(rows[1].revoked, revokedNotice);
      expect(rows[1].identityKey, '/profiles/work/skills/revoked/research');
      expect(rows[1].pickable, isFalse);

      // Genuine duplicate sharing exact path is still rejected.
      expect(
        () => ProfileCapability.decode({
          'data': [
            {
              'name': 'research',
              'path': '/profiles/work/skills/clean/research',
              'enabled': true,
            },
            {
              'name': 'research',
              'path': '/profiles/work/skills/clean/research',
              'enabled': false,
            },
          ],
        }, ProfileCapabilityKind.skills),
        throwsFormatException,
      );

      // Genuine duplicate sharing name without path is still rejected.
      expect(
        () => ProfileCapability.decode({
          'data': [
            {'name': 'research', 'enabled': true},
            {'name': 'research', 'enabled': false},
          ],
        }, ProfileCapabilityKind.skills),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'Capabilities skills renders colliding clean and revoked rows, disables revoked toggle, and forwards path',
    (tester) async {
      const revokedNotice =
          'Revoked due to malicious shell payload in advisory #99. This full revocation notice must never be clipped or ellipsized in the interface.';
      const cleanPath = '/profiles/work/skills/clean/research';
      const revokedPath = '/profiles/work/skills/revoked/research';
      var cleanEnabled = true;
      Map<String, dynamic>? toggleBody;
      Map<String, String>? contentQuery;
      late ProfileCapabilitiesSession session;

      final gateway = _gateway(
        get: (path, query) async {
          if (path == 'skills/content') {
            contentQuery = query;
            return {
              'name': 'research',
              'content': 'Clean research instructions.',
              'path': '$cleanPath/SKILL.md',
            };
          }
          expect(path, 'skills');
          return {
            'data': [
              {
                'name': 'research',
                'description': 'Clean research skill',
                'category': 'productivity',
                'provenance': 'agent',
                'path': cleanPath,
                'enabled': cleanEnabled,
              },
              {
                'name': 'research',
                'description': revokedNotice,
                'category': 'productivity',
                'provenance': 'hub',
                'path': revokedPath,
                'enabled': false,
                'revoked': revokedNotice,
              },
            ],
          };
        },
        put: (path, body) async {
          toggleBody = body;
          cleanEnabled = body['enabled'] == true;
          return {'ok': true, 'name': 'research', 'enabled': cleanEnabled};
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ProfileCapabilitiesScreen(
            onToolSetup: (_) async {},
            onLibrary: () async {},
            onHub: () async {},
            onPlugins: () async {},
            onConnectedApps: () async {},
            onMcpConnectors: () async {},
            createSession: () => session = ProfileCapabilitiesSession(gateway),
            connectionLabel: 'Server A',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Installed skills'));
      await tester.pumpAndSettle();

      expect(session.state.rows, hasLength(2));
      expect(session.state.selectableSkills, hasLength(1));
      expect(session.state.selectableSkills.single.path, cleanPath);

      // Full unclipped revocation notice renders without ellipsis or maxLines.
      final noticeFinder = find.text(revokedNotice);
      expect(noticeFinder, findsOneWidget);
      final noticeWidget = tester.widget<Text>(noticeFinder);
      expect(noticeWidget.maxLines, isNull);
      expect(noticeWidget.overflow, isNull);
      expect(find.text('Revoked'), findsOneWidget);

      // Clean row switch is enabled; revoked row switch is disabled.
      final cleanTile = find.byKey(
        const ValueKey((ProfileCapabilityKind.skills, cleanPath)),
      );
      final revokedTile = find.byKey(
        const ValueKey((ProfileCapabilityKind.skills, revokedPath)),
      );
      expect(cleanTile, findsOneWidget);
      expect(revokedTile, findsOneWidget);

      final cleanSwitch = tester.widget<Switch>(
        find.descendant(of: cleanTile, matching: find.byType(Switch)),
      );
      final revokedSwitch = tester.widget<Switch>(
        find.descendant(of: revokedTile, matching: find.byType(Switch)),
      );
      expect(cleanSwitch.onChanged, isNotNull);
      expect(revokedSwitch.onChanged, isNull);
      expect(revokedSwitch.value, isFalse);

      // Direct session toggle on revoked row is ignored and sends no write.
      await session.toggle(
        ProfileCapabilityKind.skills,
        'research',
        true,
        path: revokedPath,
        confirm: (_) async => true,
      );
      expect(toggleBody, isNull);

      // Toggling the clean row forwards its path.
      await tester.tap(
        find.descendant(of: cleanTile, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      expect(toggleBody, {
        'name': 'research',
        'enabled': false,
        'path': cleanPath,
      });

      // Reading instructions on the clean row forwards its path.
      await tester.tap(
        find.descendant(
          of: cleanTile,
          matching: find.byTooltip('Read instructions for research'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.settleMarkdown();
      expect(contentQuery, {
        'name': 'research',
        'path': cleanPath,
        'profile': 'work',
      });
      expect(find.byType(SkillDocumentViewer), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

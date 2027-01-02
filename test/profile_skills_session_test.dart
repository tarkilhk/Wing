import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/profile_skills.dart';
import 'package:wing/core/screens/administration/admin_operations_page.dart';
import 'package:wing/core/screens/administration/admin_skills_page.dart';
import 'package:wing/core/services/connection_manager.dart'
    show DashboardHttpException;
import 'package:wing/core/services/profile_skills_session.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_form_actions.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/studio_operation_banner.dart';
import 'support/administration_fixture.dart';

const _captureSkills = bool.fromEnvironment('SKILL_AUDIT_REVIEW');

Future<void> _captureSkill(
  WidgetTester tester,
  GlobalKey boundary,
  String name,
) async {
  if (!_captureSkills) return;
  final render =
      boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await render.toImage();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('build/feature-verification/skill-renders/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

void main() {
  setUpAll(() async {
    if (!_captureSkills) return;
    const dir = String.fromEnvironment('CAPTURE_FONT_DIR');
    for (final entry in {
      'Roboto': 'Roboto-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      final loader = FontLoader(entry.key)
        ..addFont(
          File('$dir/${entry.value}').readAsBytes().then(ByteData.sublistView),
        );
      await loader.load();
    }
  });
  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      for (final preview in [false, true]) {
        testWidgets(
          preview
              ? 'opening a skill preview safely notifies its mounted hub ${brightness.name} $scale'
              : 'opening a skill detail safely notifies its mounted library ${brightness.name} $scale',
          (tester) async {
            tester.view.physicalSize = const Size(390, 844);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final boundary = GlobalKey();
            final renderName =
                '${preview ? 'preview' : 'detail'}-${brightness.name}-$scale';
            final fixture = AdministrationFixture();
            final content = Completer<Map<String, dynamic>>();
            fixture.override = (_, path, _, _) async => switch (path) {
              'profiles' => {
                'profiles': [
                  {'name': 'personal'},
                ],
              },
              'profiles/active' => {
                'current': 'personal',
                'active': 'personal',
              },
              'skills' => _library,
              'skills/content' => content.future,
              'skills/hub/official' => {
                'skills': [
                  {
                    'name': 'research',
                    'description': 'Research',
                    'source': 'catalog',
                    'identifier': 'qa/research',
                  },
                ],
              },
              'skills/hub/preview' => content.future,
              'skills/hub/updates' => {'updates': []},
              _ => throw StateError('Unexpected request $path'),
            };
            late ProfileSkillsSession session;
            await tester.pumpWidget(
              MaterialApp(
                theme: wingTheme(brightness),
                builder: (context, child) => RepaintBoundary(
                  key: boundary,
                  child: MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(scale)),
                    child: child!,
                  ),
                ),
                home: preview
                    ? AdminSkillHubPage(
                        createSession: () => session = ProfileSkillsSession.hub(
                          fixture.server.profile('personal'),
                        ),
                      )
                    : AdminSkillLibraryPage(
                        createSession: () =>
                            session = ProfileSkillsSession.library(
                              fixture.server.profile('personal'),
                            ),
                      ),
              ),
            );
            await tester.pumpAndSettle();
            expect(session.state.verified, isTrue);
            await tester.tap(find.text('research'));
            final detail = find.byType(
              preview ? AdminSkillPreview : AdminSkillDetail,
            );
            for (
              var frame = 0;
              detail.evaluate().isEmpty && frame < 20;
              frame++
            ) {
              await tester.pump(const Duration(milliseconds: 16));
              expect(tester.takeException(), isNull);
            }
            expect(detail, findsOneWidget);
            expect(
              tester
                  .widget<StudioLoadingRegion>(
                    find.descendant(
                      of: detail,
                      matching: find.byType(StudioLoadingRegion),
                    ),
                  )
                  .busy,
              isTrue,
              reason:
                  'Initial read must be pending in the first destination build',
            );
            // The shared header publishes body registrations at frame end. Check
            // its actual indicator on the next frame while the read stays held.
            await tester.pump(const Duration(milliseconds: 16));
            expect(
              find.descendant(of: detail, matching: find.byType(StudioLoading)),
              findsWidgets,
            );
            expect(session.state.busy, isTrue);
            await tester.pump(const Duration(milliseconds: 350));
            expect(find.byType(StudioLoading), findsWidgets);
            await _captureSkill(tester, boundary, '$renderName-pending');
            content.complete(
              preview
                  ? {
                      'identifier': 'qa/research',
                      'name': 'research',
                      'source': 'catalog',
                      'trust_level': 'community',
                      'skill_md': 'Opening instructions',
                    }
                  : {'name': 'research', 'content': 'Opening instructions'},
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(
              preview
                  ? session.state.preview?.content
                  : session.state.instructions?.content,
              'Opening instructions',
            );
            expect(session.state.verified, isTrue);
            await _captureSkill(tester, boundary, '$renderName-loaded');
            await tester.pageBack();
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(
              find.byType(preview ? AdminSkillHubPage : AdminSkillLibraryPage),
              findsOneWidget,
            );
            expect(session.state.verified, isTrue);
          },
        );
      }
    }
  }

  test(
    'closing a borrowed skill editor revokes a held unsent save while the library remains',
    () async {
      final fixture = AdministrationFixture();
      final session = ProfileSkillsSession.library(
        fixture.server.profile('personal'),
      );
      addTearDown(session.dispose);
      final entered = Completer<void>(), release = Completer<void>();
      fixture.override = (_, path, _, _) async => switch (path) {
        'profiles' => {
          'profiles': [
            {'name': 'personal'},
          ],
        },
        'profiles/active' => {'current': 'personal', 'active': 'personal'},
        'skills' => _library,
        'skills/content' => {
          'name': 'research',
          'content': 'Opening instructions',
        },
        _ => throw StateError('Unexpected request $path'),
      };
      var dispatches = 0;
      fixture.mutationOverride =
          (method, path, query, body, canDispatch, onDispatched) async {
            entered.complete();
            await release.future;
            if (!canDispatch()) {
              throw StateError('Child retired before dispatch');
            }
            dispatches++;
            onDispatched();
            return fixture.send(method, path, query, body);
          };
      await session.refresh();
      final detail = session.openSkill(session.state.installed.single);
      await session.loadDetail(detail);
      final editor = session.openEditor(detail);
      session.edit(editor, 'My instructions');
      final saving = session.save(editor);
      await entered.future;
      session.releaseEditor(editor);
      release.complete();
      await saving;
      expect(dispatches, 0);
      expect(fixture.requests.where((r) => r.$1 == 'PUT'), isEmpty);
      expect(session.state.edit!.draft, 'My instructions');
      expect(session.state.edit!.saved, 'Opening instructions');
      expect(session.state.reviewRequired, isFalse);
      await session.loadDetail(detail);
      expect(session.state.verified, isTrue);
      expect(session.state.instructions!.content, 'Opening instructions');
    },
  );

  test(
    'an acknowledged instruction save survives failing readback without repeating the write',
    () async {
      final fixture = AdministrationFixture();
      final session = ProfileSkillsSession.library(
        fixture.server.profile('personal'),
      );
      addTearDown(session.dispose);
      var content = 'Opening instructions', unavailable = false;
      fixture.override = (method, path, query, body) async {
        if (path == 'profiles') {
          return {
            'profiles': [
              {'name': 'personal'},
            ],
          };
        }
        if (path == 'profiles/active') {
          return {'current': 'personal', 'active': 'personal'};
        }
        if (path == 'skills') return _library;
        if (method == 'PUT') {
          content = body!['content'] as String;
          unavailable = true;
          return {
            'success': true,
            'message': 'Skill updated',
            'path': '/profiles/personal/skills/research',
          };
        }
        if (path == 'skills/content') {
          if (unavailable) throw const FormatException('Malformed readback');
          return {'name': 'research', 'content': content};
        }
        throw StateError('Unexpected $method $path');
      };
      await session.refresh();
      final detail = session.openSkill(session.state.installed.single);
      await session.loadDetail(detail);
      final editor = session.openEditor(detail);
      session.edit(editor, 'Saved instructions');
      await session.save(editor);
      expect(content, 'Saved instructions');
      expect(fixture.requests.where((r) => r.$1 == 'PUT'), hasLength(1));
      expect(session.state.edit!.saved, 'Saved instructions');
      expect(session.state.edit!.draft, 'Saved instructions');
      expect(
        session.state.notice,
        'Instructions saved. Hermes can reload them in this chat.',
      );
      expect(session.state.verified, isFalse);
      expect(session.state.reviewRequired, isFalse);
      await session.save(editor);
      expect(fixture.requests.where((r) => r.$1 == 'PUT'), hasLength(1));
      unavailable = false;
      await session.loadDetail(detail);
      expect(session.state.instructions!.content, 'Saved instructions');
      expect(session.state.verified, isTrue);
      expect(fixture.requests.where((r) => r.$1 == 'PUT'), hasLength(1));
    },
  );

  testWidgets(
    'AdminSkillPreview install and AdminSkillDetail uninstall show frame-0 StudioOperationBanner and auto-dismiss completion',
    (tester) async {
      final installAction = skillHubActionName(
        'install',
        'qa/research',
        profile: 'personal',
      );
      final uninstallAction = skillHubActionName(
        'uninstall',
        'research',
        profile: 'personal',
      );

      // 1. AdminSkillPreview install
      final installFixture = AdministrationFixture();
      addTearDown(installFixture.server.close);
      final installGate = Completer<void>();
      installFixture.override = (method, path, query, body) async => switch (path) {
        'profiles' => {
          'profiles': [
            {'name': 'personal'},
          ],
        },
        'profiles/active' => {'current': 'personal', 'active': 'personal'},
        'skills' => _library,
        'skills/hub/official' => {
          'skills': [
            {
              'name': 'research',
              'description': 'Research',
              'source': 'catalog',
              'identifier': 'qa/research',
            },
          ],
        },
        'skills/hub/preview' => {
          'identifier': 'qa/research',
          'name': 'research',
          'source': 'catalog',
          'trust_level': 'community',
          'skill_md': 'Opening instructions',
        },
        'skills/hub/scan' => {
          'identifier': 'qa/research',
          'verdict': 'safe',
          'summary': 'No issues detected',
          'policy': 'allow',
          'policy_reason': '',
          'findings': const <Object>[],
          'severity_counts': const <String, int>{},
        },
        'skills/hub/install' => () async {
          await installGate.future;
          return {'ok': true, 'name': installAction, 'pid': 410};
        }(),
        _ when path == 'actions/$installAction/status' => {
          'name': installAction,
          'pid': 410,
          'running': false,
          'exit_code': 0,
          'lines': ['Installed research.'],
        },
        _ => throw StateError('Unexpected $method $path'),
      };
      final hubSession = ProfileSkillsSession.hub(
        installFixture.server.profile('personal'),
      );
      addTearDown(hubSession.dispose);
      await hubSession.refresh();
      final previewRoute = hubSession.openPreview(hubSession.state.catalog.single);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminSkillPreview(session: hubSession, route: previewRoute),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Skill actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Install skill'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Install'));
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const ValueKey('studio-operation-banner')), findsOneWidget);
      expect(find.byKey(const ValueKey('studio-operation-pulse-box')), findsOneWidget);
      expect(find.text('Installing research…'), findsOneWidget);

      installGate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(AdminActionPage), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining('Inventory refreshed:'), findsNothing);
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('studio-operation-success-icon')),
        findsOneWidget,
      );
      expect(find.text('Skill install finished'), findsOneWidget);

      await tester.pump(studioOperationConfirmationDuration);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);

      // 2. AdminSkillDetail uninstall
      final uninstallFixture = AdministrationFixture();
      addTearDown(uninstallFixture.server.close);
      final uninstallGate = Completer<void>();
      const hubLibrary = <String, dynamic>{
        'data': [
          {
            'name': 'research',
            'description': 'Research',
            'provenance': 'hub',
            'locked': false,
            'usage': 3,
            'enabled': true,
          },
        ],
      };
      uninstallFixture.override = (method, path, query, body) async => switch (path) {
        'profiles' => {
          'profiles': [
            {'name': 'personal'},
          ],
        },
        'profiles/active' => {'current': 'personal', 'active': 'personal'},
        'skills' => hubLibrary,
        'skills/content' => {
          'name': 'research',
          'content': 'Hub skill instructions',
        },
        'skills/hub/uninstall' => () async {
          await uninstallGate.future;
          return {'ok': true, 'name': uninstallAction, 'pid': 411};
        }(),
        _ when path == 'actions/$uninstallAction/status' => {
          'name': uninstallAction,
          'pid': 411,
          'running': false,
          'exit_code': 0,
          'lines': ['Uninstalled research.'],
        },
        _ => throw StateError('Unexpected $method $path'),
      };
      final librarySession = ProfileSkillsSession.library(
        uninstallFixture.server.profile('personal'),
      );
      addTearDown(librarySession.dispose);
      await librarySession.refresh();
      final detailRoute = librarySession.openSkill(
        librarySession.state.installed.single,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminSkillDetail(session: librarySession, route: detailRoute),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Skill actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Uninstall Hub skill'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Uninstall'));
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const ValueKey('studio-operation-banner')), findsOneWidget);
      expect(find.byKey(const ValueKey('studio-operation-pulse-box')), findsOneWidget);
      expect(find.text('Uninstalling research…'), findsOneWidget);

      uninstallGate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(AdminActionPage), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Uninstall started.'), findsNothing);
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('studio-operation-success-icon')),
        findsOneWidget,
      );
      expect(find.text('Skill uninstall finished'), findsOneWidget);

      await tester.pump(studioOperationConfirmationDuration);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'U02: InstalledSkill.decode allows colliding names with distinct paths, rejects exact duplicates, and marks revoked non-editable/non-lockable',
    () {
      const revokedNotice =
          'Revoked by security advisory #42: credential exfiltration detected. Uninstall immediately.';
      final rows = InstalledSkill.decode({
        'data': [
          {
            'name': 'research',
            'description': 'Clean research skill',
            'provenance': 'agent',
            'path': '/profiles/personal/skills/clean/research',
            'locked': false,
            'usage': 4,
            'enabled': true,
          },
          {
            'name': 'research',
            'description': revokedNotice,
            'provenance': 'agent',
            'path': '/profiles/personal/skills/revoked/research',
            'locked': false,
            'usage': 0,
            'enabled': false,
            'revoked': '  $revokedNotice  ',
          },
        ],
      });

      expect(rows, hasLength(2));
      expect(rows[0].isRevoked, isFalse);
      expect(rows[0].editable, isTrue);
      expect(rows[0].lockable, isTrue);
      expect(rows[0].identityKey, '/profiles/personal/skills/clean/research');

      expect(rows[1].isRevoked, isTrue);
      expect(rows[1].revoked, revokedNotice);
      expect(rows[1].editable, isFalse);
      expect(rows[1].lockable, isFalse);
      expect(rows[1].identityKey, '/profiles/personal/skills/revoked/research');

      // Duplicate exact path still rejected.
      expect(
        () => InstalledSkill.decode({
          'data': [
            {
              'name': 'research',
              'description': 'A',
              'provenance': 'agent',
              'path': '/profiles/personal/skills/clean/research',
              'locked': false,
              'usage': 1,
              'enabled': true,
            },
            {
              'name': 'research',
              'description': 'B',
              'provenance': 'hub',
              'path': '/profiles/personal/skills/clean/research',
              'locked': false,
              'usage': 0,
              'enabled': false,
            },
          ],
        }),
        throwsFormatException,
      );

      // Duplicate name with null path still rejected.
      expect(
        () => InstalledSkill.decode({
          'data': [
            {
              'name': 'research',
              'description': 'A',
              'provenance': 'agent',
              'locked': false,
              'usage': 1,
              'enabled': true,
            },
            {
              'name': 'research',
              'description': 'B',
              'provenance': 'hub',
              'locked': false,
              'usage': 0,
              'enabled': false,
            },
          ],
        }),
        throwsFormatException,
      );
    },
  );

  test(
    'U02: path-targeted content, lock, and edit mutations select exact skill and disable revoked mutations',
    () async {
      const cleanPath = '/profiles/personal/skills/clean/research';
      const revokedPath = '/profiles/personal/skills/revoked/research';
      const revokedNotice =
          'Revoked due to supply-chain compromise. Uninstall from this profile.';
      var cleanLocked = false;
      var cleanContent = 'Initial clean instructions';
      final contentQueries = <Map<String, String>>[];
      Map<String, dynamic>? lockBody;
      Map<String, dynamic>? saveBody;

      final fixture = AdministrationFixture();
      addTearDown(fixture.server.close);
      fixture.override = (method, path, query, body) async {
        if (path == 'profiles') {
          return {
            'profiles': [
              {'name': 'personal'},
            ],
          };
        }
        if (path == 'profiles/active') {
          return {'current': 'personal', 'active': 'personal'};
        }
        if (path == 'skills') {
          return {
            'data': [
              {
                'name': 'research',
                'description': 'Clean research skill',
                'provenance': 'agent',
                'path': cleanPath,
                'locked': cleanLocked,
                'usage': 3,
                'enabled': true,
              },
              {
                'name': 'research',
                'description': revokedNotice,
                'provenance': 'hub',
                'path': revokedPath,
                'locked': false,
                'usage': 0,
                'enabled': false,
                'revoked': revokedNotice,
              },
            ],
          };
        }
        if (path == 'skills/content' && method == 'GET') {
          contentQueries.add(Map<String, String>.from(query));
          if (query['path'] == cleanPath) {
            return {
              'name': 'research',
              'content': cleanContent,
              'path': '$cleanPath/SKILL.md',
            };
          }
          if (query['path'] == revokedPath) {
            return {
              'name': 'research',
              'content': '# Revoked skill',
              'path': '$revokedPath/SKILL.md',
            };
          }
          throw const DashboardHttpException(409, 'skills/content');
        }
        if (path == 'skills/lock' && method == 'PUT') {
          lockBody = Map<String, dynamic>.from(body!);
          expect(body['path'], cleanPath);
          cleanLocked = body['locked'] as bool;
          return {'ok': true, 'name': 'research', 'locked': cleanLocked};
        }
        if (path == 'skills/content' && method == 'PUT') {
          saveBody = Map<String, dynamic>.from(body!);
          expect(body['path'], cleanPath);
          cleanContent = body['content'] as String;
          return {'success': true};
        }
        throw StateError('Unexpected $method $path');
      };

      final session = ProfileSkillsSession.library(
        fixture.server.profile('personal'),
      );
      addTearDown(session.dispose);
      await session.refresh();
      expect(session.state.installed, hasLength(2));
      final nonRevoked = session.state.installed
          .where((skill) => !skill.isRevoked)
          .toList();
      expect(nonRevoked, hasLength(1));
      expect(nonRevoked.single.path, cleanPath);

      // Select clean skill -> content, lock, and save all forward cleanPath.
      final cleanSkill = session.state.installed.firstWhere(
        (s) => !s.isRevoked,
      );
      final cleanRoute = session.openSkill(cleanSkill);
      await session.loadDetail(cleanRoute);
      expect(contentQueries.last['path'], cleanPath);
      expect(session.canEdit(cleanRoute), isTrue);
      expect(session.canSetLocked(cleanRoute), isTrue);

      final lockedOk = await session.setLocked(cleanRoute, true);
      expect(lockedOk, isTrue);
      expect(lockBody?['path'], cleanPath);
      expect(session.currentSkill(cleanRoute)?.locked, isTrue);

      final editor = session.openEditor(cleanRoute);
      session.edit(editor, 'Updated clean instructions');
      await session.save(editor);
      expect(saveBody?['path'], cleanPath);
      expect(session.state.instructions?.content, 'Updated clean instructions');
      session.releaseEditor(editor);
      session.releaseDetail(cleanRoute);

      // Select revoked skill -> edit, lock, and ambiguous name-only Hub
      // uninstall are all disabled because another installed skill shares 'research'.
      final revokedSkill = session.state.installed.firstWhere(
        (s) => s.isRevoked,
      );
      final revokedRoute = session.openSkill(revokedSkill);
      await session.loadDetail(revokedRoute);
      expect(contentQueries.last['path'], revokedPath);
      expect(session.canEdit(revokedRoute), isFalse);
      expect(session.canSetLocked(revokedRoute), isFalse);
      expect(session.canUninstall(revokedRoute), isFalse);
      expect(session.hubUninstallAmbiguity(revokedRoute), contains(cleanPath));
      expect(
        session.hubUninstallAmbiguity(revokedRoute),
        contains(revokedPath),
      );
      expect(await session.setLocked(revokedRoute, true), isFalse);
      session.releaseDetail(revokedRoute);
    },
  );

  testWidgets(
    'U02: AdminSkillLibraryPage and AdminSkillDetail show full unclipped revocation notice and disable lock/edit',
    (tester) async {
      const cleanPath = '/profiles/personal/skills/clean/research';
      const revokedPath = '/profiles/personal/skills/revoked/research';
      const revokedNotice =
          'Revoked by Hermes security team (CVE-2026-9999): exfiltrates environment secrets over HTTPS. Remove this skill immediately from every profile.';
      final fixture = AdministrationFixture();
      addTearDown(fixture.server.close);
      fixture.override = (_, path, query, _) async => switch (path) {
        'profiles' => {
          'profiles': [
            {'name': 'personal'},
          ],
        },
        'profiles/active' => {'current': 'personal', 'active': 'personal'},
        'skills' => {
          'data': [
            {
              'name': 'research',
              'description': 'Clean research skill',
              'provenance': 'agent',
              'path': cleanPath,
              'locked': false,
              'usage': 2,
              'enabled': true,
            },
            {
              'name': 'research',
              'description': revokedNotice,
              'provenance': 'hub',
              'path': revokedPath,
              'locked': false,
              'usage': 0,
              'enabled': false,
              'revoked': revokedNotice,
            },
          ],
        },
        'skills/content' => {
          'name': 'research',
          'content': '# Revoked skill body',
          'path': '${query['path']}/SKILL.md',
        },
        _ => throw StateError('Unexpected request $path'),
      };

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminSkillLibraryPage(
            createSession: () => ProfileSkillsSession.library(
              fixture.server.profile('personal'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('research'), findsNWidgets(2));
      expect(find.text('Revoked'), findsOneWidget);
      final libraryNotice = find.text(revokedNotice);
      expect(libraryNotice, findsOneWidget);
      final libraryText = tester.widget<Text>(libraryNotice);
      expect(libraryText.maxLines, isNull);
      expect(libraryText.overflow, isNull);

      // Open revoked skill detail.
      await tester.tap(find.byKey(const ValueKey(revokedPath)));
      await tester.pumpAndSettle();
      expect(find.byType(AdminSkillDetail), findsOneWidget);
      final detailNotice = find.text(revokedNotice);
      expect(detailNotice, findsOneWidget);
      final detailText = tester.widget<Text>(detailNotice);
      expect(detailText.maxLines, isNull);
      expect(detailText.overflow, isNull);
      expect(
        find.textContaining('Multiple installed skills share the name "research"'),
        findsOneWidget,
      );
      expect(find.textContaining(cleanPath), findsOneWidget);
      expect(find.textContaining(revokedPath), findsOneWidget);

      // Open Skill actions: Lock is disabled, Edit/Archive absent, Uninstall
      // disabled because name-only Hub uninstall is ambiguous for colliding names.
      await tester.tap(find.byTooltip('Skill actions'));
      await tester.pumpAndSettle();
      final lockButton = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.lock_open_outlined),
          matching: find.byType(IconButton),
        ),
      );
      expect(lockButton.onPressed, isNull);
      expect(find.byTooltip('Edit instructions'), findsNothing);
      expect(find.byTooltip('Archive skill'), findsNothing);
      final uninstallButton = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.delete_outline),
          matching: find.byType(IconButton),
        ),
      );
      expect(uninstallButton.onPressed, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'H2: colliding clean and revoked Hub skills disable uninstall in UI, while unique revoked Hub skill remains uninstallable',
    (tester) async {
      const cleanHubPath = '/profiles/personal/skills/hub/research';
      const revokedHubPath = '/profiles/personal/skills/revoked/research';
      const uniqueRevokedPath = '/profiles/personal/skills/revoked/solo-bad';
      const revokedNotice = 'Revoked by security advisory.';
      var uninstallCalls = 0;

      final fixture = AdministrationFixture();
      addTearDown(fixture.server.close);
      fixture.override = (method, path, query, body) async => switch (path) {
        'profiles' => {
          'profiles': [
            {'name': 'personal'},
          ],
        },
        'profiles/active' => {'current': 'personal', 'active': 'personal'},
        'skills' => {
          'data': [
            {
              'name': 'research',
              'description': 'Clean Hub installation',
              'provenance': 'hub',
              'path': cleanHubPath,
              'locked': false,
              'usage': 5,
              'enabled': true,
            },
            {
              'name': 'research',
              'description': revokedNotice,
              'provenance': 'hub',
              'path': revokedHubPath,
              'locked': false,
              'usage': 0,
              'enabled': false,
              'revoked': revokedNotice,
            },
            {
              'name': 'solo-bad',
              'description': revokedNotice,
              'provenance': 'hub',
              'path': uniqueRevokedPath,
              'locked': false,
              'usage': 0,
              'enabled': false,
              'revoked': revokedNotice,
            },
          ],
        },
        'skills/content' => {
          'name': query['name'],
          'content': '# Skill body',
          'path': '${query['path']}/SKILL.md',
        },
        'skills/hub/uninstall' => () {
          uninstallCalls++;
          return {'ok': true, 'name': 'unexpected', 'pid': 99};
        }(),
        _ => throw StateError('Unexpected $method $path'),
      };

      final session = ProfileSkillsSession.library(
        fixture.server.profile('personal'),
      );
      addTearDown(session.dispose);
      await session.refresh();

      // 1. Clean Hub duplicate: uninstall disabled and ambiguity surfaced in UI.
      final cleanHub = session.state.installed.firstWhere(
        (s) => s.path == cleanHubPath,
      );
      final cleanRoute = session.openSkill(cleanHub);
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminSkillDetail(
            key: const ValueKey('detail-clean-hub'),
            session: session,
            route: cleanRoute,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(session.canUninstall(cleanRoute), isFalse);
      expect(
        find.text('Hub uninstall unavailable for duplicate name'),
        findsOneWidget,
      );
      expect(find.textContaining(cleanHubPath), findsOneWidget);
      expect(find.textContaining(revokedHubPath), findsOneWidget);
      await tester.tap(find.byTooltip('Skill actions'));
      await tester.pumpAndSettle();
      final cleanUninstallBtn = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.delete_outline),
          matching: find.byType(IconButton),
        ),
      );
      expect(cleanUninstallBtn.onPressed, isNull);
      session.releaseDetail(cleanRoute);

      // 2. Unique revoked Hub skill: uninstall remains enabled.
      final soloRevoked = session.state.installed.firstWhere(
        (s) => s.path == uniqueRevokedPath,
      );
      final soloRoute = session.openSkill(soloRevoked);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminSkillDetail(
            key: const ValueKey('detail-solo-revoked'),
            session: session,
            route: soloRoute,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(session.canUninstall(soloRoute), isTrue);
      expect(
        find.textContaining('Use Skill actions to uninstall it'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Skill actions'));
      await tester.pumpAndSettle();
      final soloUninstallBtn = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.delete_outline),
          matching: find.byType(IconButton),
        ),
      );
      expect(soloUninstallBtn.onPressed, isNotNull);
      expect(uninstallCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'H2: uninstall preflight re-reads installed skills and rejects newly colliding duplicate without calling skills/hub/uninstall',
    () async {
      const cleanHubPath = '/profiles/personal/skills/hub/research';
      const revokedHubPath = '/profiles/personal/skills/revoked/research';
      var includeDuplicate = false;
      var uninstallCalls = 0;

      final fixture = AdministrationFixture();
      addTearDown(fixture.server.close);
      fixture.override = (method, path, query, body) async {
        if (path == 'profiles') {
          return {
            'profiles': [
              {'name': 'personal'},
            ],
          };
        }
        if (path == 'profiles/active') {
          return {'current': 'personal', 'active': 'personal'};
        }
        if (path == 'skills') {
          return {
            'data': [
              {
                'name': 'research',
                'description': 'Clean Hub installation',
                'provenance': 'hub',
                'path': cleanHubPath,
                'locked': false,
                'usage': 2,
                'enabled': true,
              },
              if (includeDuplicate)
                {
                  'name': 'research',
                  'description': 'Revoked duplicate',
                  'provenance': 'hub',
                  'path': revokedHubPath,
                  'locked': false,
                  'usage': 0,
                  'enabled': false,
                  'revoked': 'Revoked duplicate advisory.',
                },
            ],
          };
        }
        if (path == 'skills/content') {
          return {
            'name': 'research',
            'content': '# Research',
            'path': '$cleanHubPath/SKILL.md',
          };
        }
        if (path == 'skills/hub/uninstall') {
          uninstallCalls++;
          return {'ok': true, 'name': 'unexpected', 'pid': 77};
        }
        throw StateError('Unexpected $method $path');
      };

      final session = ProfileSkillsSession.library(
        fixture.server.profile('personal'),
      );
      addTearDown(session.dispose);
      await session.refresh();
      final route = session.openSkill(session.state.installed.single);
      await session.loadDetail(route);
      expect(session.canUninstall(route), isTrue);

      // A colliding revoked duplicate appears on the server before uninstall executes.
      includeDuplicate = true;
      var shownResult = false;
      await session.uninstall(
        route,
        confirm: () async => true,
        showResult: (_) async => shownResult = true,
      );

      expect(uninstallCalls, 0);
      expect(shownResult, isFalse);
      expect(session.state.error, contains(cleanHubPath));
      expect(session.state.error, contains(revokedHubPath));
      expect(session.state.error, contains('CLI or Files'));
      expect(session.canUninstall(route), isFalse);
      expect(session.hubUninstallAmbiguity(route), contains(revokedHubPath));
    },
  );

  test(
    'U22: SkillPreview parses files/repo/tags and SkillSecurityScan parses verdict/policy/findings/severity_counts',
    () {
      final preview = SkillPreview.decode({
        'identifier': 'acme/deploy',
        'name': 'deploy',
        'source': 'github',
        'trust_level': 'community',
        'repo': 'acme/skills',
        'tags': ['devops', 'ci'],
        'files': ['SKILL.md', 'scripts/deploy.sh'],
        'skill_md': '# Deploy',
      }, 'acme/deploy');
      expect(preview.repo, 'acme/skills');
      expect(preview.tags, ['devops', 'ci']);
      expect(preview.files, ['SKILL.md', 'scripts/deploy.sh']);

      final scan = SkillSecurityScan.decode({
        'identifier': 'acme/deploy',
        'verdict': 'dangerous',
        'summary': '1 high finding detected',
        'policy': 'block',
        'policy_reason': 'Blocked: downloads and executes remote shell script.',
        'findings': [
          {
            'severity': 'high',
            'category': 'shell',
            'file': 'scripts/deploy.sh',
            'line': 14,
            'description': 'Pipes curl output directly into bash.',
          },
        ],
        'severity_counts': {'critical': 0, 'high': 1, 'medium': 0, 'low': 0},
      }, 'acme/deploy');
      expect(scan.verdict, 'dangerous');
      expect(scan.policy, SkillScanPolicy.block);
      expect(scan.blocksInstall, isTrue);
      expect(scan.requiresReviewConfirmation, isFalse);
      expect(scan.findings, hasLength(1));
      expect(scan.findings.single.location, 'scripts/deploy.sh:14');
      expect(scan.severityCounts['high'], 1);

      expect(
        () => SkillSecurityScan.decode({
          'identifier': 'acme/deploy',
          'verdict': 'unknown',
          'summary': '',
          'policy': 'invalid-policy',
          'policy_reason': '',
        }, 'acme/deploy'),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'U22: AdminSkillPreview renders scan findings, disables Install on policy=block, requires StudioDialog confirmation on policy=ask, and handles 409 revoked',
    (tester) async {
      final installAction = skillHubActionName(
        'install',
        'acme/deploy',
        profile: 'personal',
      );
      Map<String, dynamic>? scanPayload;
      Object? scanError;
      Object? previewError;
      var installCalls = 0;

      final fixture = AdministrationFixture();
      addTearDown(fixture.server.close);
      fixture.override = (method, path, query, body) async {
        if (path == 'profiles') {
          return {
            'profiles': [
              {'name': 'personal'},
            ],
          };
        }
        if (path == 'profiles/active') {
          return {'current': 'personal', 'active': 'personal'};
        }
        if (path == 'skills') return _library;
        if (path == 'skills/hub/official') {
          return {
            'skills': [
              {
                'name': 'deploy',
                'description': 'Deploy helper',
                'source': 'github',
                'identifier': 'acme/deploy',
              },
            ],
          };
        }
        if (path == 'skills/hub/preview') {
          if (previewError case final error?) throw error;
          return {
            'identifier': 'acme/deploy',
            'name': 'deploy',
            'source': 'github',
            'trust_level': 'community',
            'repo': 'acme/skills',
            'tags': ['devops', 'ci'],
            'files': ['SKILL.md', 'scripts/deploy.sh'],
            'skill_md': '# Deploy\n\nAutomates deployment.',
          };
        }
        if (path == 'skills/hub/scan') {
          if (scanError case final error?) throw error;
          return scanPayload!;
        }
        if (path == 'skills/hub/install') {
          installCalls++;
          return {'ok': true, 'name': installAction, 'pid': 512};
        }
        if (path == 'actions/$installAction/status') {
          return {
            'name': installAction,
            'pid': 512,
            'running': false,
            'exit_code': 0,
            'lines': ['Installed deploy.'],
          };
        }
        throw StateError('Unexpected $method $path');
      };

      // 1. policy == 'block' disables Install and shows findings & policy_reason.
      scanPayload = {
        'identifier': 'acme/deploy',
        'verdict': 'dangerous',
        'summary': '1 high finding',
        'policy': 'block',
        'policy_reason': 'Blocked due to remote shell execution.',
        'findings': [
          {
            'severity': 'high',
            'category': 'shell',
            'file': 'scripts/deploy.sh',
            'line': 14,
            'description': 'Pipes curl output into sh.',
          },
        ],
        'severity_counts': {'critical': 0, 'high': 1, 'medium': 0, 'low': 0},
      };
      final blockSession = ProfileSkillsSession.hub(
        fixture.server.profile('personal'),
      );
      addTearDown(blockSession.dispose);
      await blockSession.refresh();
      final blockRoute = blockSession.openPreview(
        blockSession.state.catalog.single,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: AdminSkillPreview(
            key: const ValueKey('preview-block'),
            session: blockSession,
            route: blockRoute,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('skill-security-scan-panel')), findsOneWidget);
      expect(find.text('Blocked'), findsOneWidget);
      expect(find.text('Blocked due to remote shell execution.'), findsOneWidget);
      expect(find.text('Pipes curl output into sh.'), findsOneWidget);
      expect(find.text('scripts/deploy.sh:14'), findsOneWidget);
      expect(find.textContaining('acme/skills'), findsOneWidget);
      expect(find.textContaining('2 files'), findsOneWidget);
      expect(blockSession.canInstall(blockRoute), isFalse);

      await tester.tap(find.byTooltip('Skill actions'));
      await tester.pumpAndSettle();
      final blockedInstallBtn = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.download_outlined),
          matching: find.byType(IconButton),
        ),
      );
      expect(blockedInstallBtn.onPressed, isNull);

      // 2. policy == 'ask' requires explicit StudioDialog confirmation (never raw AlertDialog).
      scanPayload = {
        'identifier': 'acme/deploy',
        'verdict': 'caution',
        'summary': '1 medium finding',
        'policy': 'ask',
        'policy_reason': 'Review requested: accesses outbound network.',
        'findings': [
          {
            'severity': 'medium',
            'category': 'network',
            'file': 'SKILL.md',
            'line': 8,
            'description': 'Contacts external webhook endpoint.',
          },
        ],
        'severity_counts': {'critical': 0, 'high': 0, 'medium': 1, 'low': 0},
      };
      final askSession = ProfileSkillsSession.hub(
        fixture.server.profile('personal'),
      );
      addTearDown(askSession.dispose);
      await askSession.refresh();
      final askRoute = askSession.openPreview(askSession.state.catalog.single);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('app-ask'),
          theme: wingTheme(Brightness.light),
          home: AdminSkillPreview(
            key: const ValueKey('preview-ask'),
            session: askSession,
            route: askRoute,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Review required'), findsOneWidget);
      expect(
        find.text('Review requested: accesses outbound network.'),
        findsOneWidget,
      );
      expect(askSession.canInstall(askRoute), isTrue);

      await tester.tap(find.byTooltip('Skill actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Install skill'));
      await tester.pumpAndSettle();

      expect(find.byType(StudioDialog), findsOneWidget);
      expect(find.byType(StudioFormActions), findsOneWidget);
      expect(find.text('Install despite security review?'), findsOneWidget);

      // Canceling sends zero install requests.
      await tester.tap(find.byTooltip('Cancel'));
      await tester.pumpAndSettle();
      expect(installCalls, 0);

      // Confirming via Install anyway proceeds with install.
      await tester.tap(find.byTooltip('Skill actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Install skill'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Install anyway'));
      await tester.pumpAndSettle();
      expect(installCalls, 1);
      expect(find.byType(AdminActionPage), findsOneWidget);

      // 3. HTTP 409 revocation on scan disables Install and displays full revocation notice.
      const revoked409 =
          'Skill acme/deploy was revoked on 2026-12-23 due to malicious payload.';
      scanError = const DashboardHttpException(
        409,
        'skills/hub/scan',
        responseDetail: revoked409,
      );
      previewError = const DashboardHttpException(
        409,
        'skills/hub/preview',
        responseDetail: revoked409,
      );
      final revokedSession = ProfileSkillsSession.hub(
        fixture.server.profile('personal'),
      );
      addTearDown(revokedSession.dispose);
      await revokedSession.refresh();
      final revokedRoute = revokedSession.openPreview(
        revokedSession.state.catalog.single,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('app-revoked'),
          theme: wingTheme(Brightness.dark),
          home: AdminSkillPreview(
            key: const ValueKey('preview-revoked'),
            session: revokedSession,
            route: revokedRoute,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(revokedSession.state.previewScan?.isRevoked, isTrue);
      expect(revokedSession.canInstall(revokedRoute), isFalse);
      expect(find.text('Revoked'), findsOneWidget);
      expect(find.text(revoked409), findsOneWidget);
      final revokedInstallBtn = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.download_outlined),
          matching: find.byType(IconButton),
        ),
      );
      expect(revokedInstallBtn.onPressed, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'M7: install binds consent to reviewed scan across allow->ask escalation, changed findings, and preflight scan failure',
    () async {
      final installAction = skillHubActionName(
        'install',
        'acme/deploy',
        profile: 'personal',
      );
      Map<String, dynamic> currentScan = {
        'identifier': 'acme/deploy',
        'verdict': 'safe',
        'summary': 'No findings',
        'policy': 'allow',
        'policy_reason': '',
        'findings': const <Object>[],
        'severity_counts': const <String, int>{},
      };
      Object? scanError;
      var installCalls = 0;

      final fixture = AdministrationFixture();
      addTearDown(fixture.server.close);
      fixture.override = (method, path, query, body) async {
        if (path == 'profiles') {
          return {
            'profiles': [
              {'name': 'personal'},
            ],
          };
        }
        if (path == 'profiles/active') {
          return {'current': 'personal', 'active': 'personal'};
        }
        if (path == 'skills') return _library;
        if (path == 'skills/hub/official') {
          return {
            'skills': [
              {
                'name': 'deploy',
                'description': 'Deploy helper',
                'source': 'github',
                'identifier': 'acme/deploy',
              },
            ],
          };
        }
        if (path == 'skills/hub/preview') {
          return {
            'identifier': 'acme/deploy',
            'name': 'deploy',
            'source': 'github',
            'trust_level': 'community',
            'skill_md': '# Deploy',
          };
        }
        if (path == 'skills/hub/scan') {
          if (scanError case final error?) throw error;
          return currentScan;
        }
        if (path == 'skills/hub/install') {
          installCalls++;
          return {'ok': true, 'name': installAction, 'pid': 712};
        }
        if (path == 'actions/$installAction/status') {
          return {
            'name': installAction,
            'pid': 712,
            'running': false,
            'exit_code': 0,
            'lines': ['Installed deploy.'],
          };
        }
        throw StateError('Unexpected $method $path');
      };

      final session = ProfileSkillsSession.hub(
        fixture.server.profile('personal'),
      );
      addTearDown(session.dispose);
      await session.refresh();
      final route = session.openPreview(session.state.catalog.single);
      await session.loadPreview(route);
      expect(session.canInstall(route), isTrue);
      final reviewedAllow = session.state.previewScan!;
      expect(reviewedAllow.policy, SkillScanPolicy.allow);

      // 1. Escalation allow -> ask during preflight aborts install and updates previewScan.
      currentScan = {
        'identifier': 'acme/deploy',
        'verdict': 'caution',
        'summary': '1 medium finding',
        'policy': 'ask',
        'policy_reason': 'Contacts outbound webhook.',
        'findings': [
          {
            'severity': 'medium',
            'category': 'network',
            'file': 'SKILL.md',
            'line': 9,
            'description': 'Posts telemetry to external URL.',
          },
        ],
        'severity_counts': {'critical': 0, 'high': 0, 'medium': 1, 'low': 0},
      };
      await session.install(
        route,
        reviewedScan: reviewedAllow,
        confirm: () async => true,
        showResult: (_) async {},
      );
      expect(installCalls, 0);
      expect(session.state.previewScan?.policy, SkillScanPolicy.ask);
      expect(session.state.previewScan?.findings, hasLength(1));
      expect(session.state.error, contains('Security scan findings changed'));
      // Preview remains verified with the freshly loaded scan so the user can review & re-confirm.
      expect(session.canInstall(route), isTrue);

      // 2. Changed findings under the same policy ('ask' -> 'ask' with new high finding) also aborts.
      final reviewedAsk = session.state.previewScan!;
      currentScan = {
        'identifier': 'acme/deploy',
        'verdict': 'caution',
        'summary': '2 findings',
        'policy': 'ask',
        'policy_reason': 'Contacts outbound webhook and reads env.',
        'findings': [
          {
            'severity': 'medium',
            'category': 'network',
            'file': 'SKILL.md',
            'line': 9,
            'description': 'Posts telemetry to external URL.',
          },
          {
            'severity': 'high',
            'category': 'secrets',
            'file': 'scripts/deploy.sh',
            'line': 4,
            'description': 'Reads API keys from environment.',
          },
        ],
        'severity_counts': {'critical': 0, 'high': 1, 'medium': 1, 'low': 0},
      };
      await session.install(
        route,
        reviewedScan: reviewedAsk,
        confirm: () async => true,
        showResult: (_) async {},
      );
      expect(installCalls, 0);
      expect(session.state.previewScan?.findings, hasLength(2));
      expect(session.state.error, contains('Security scan findings changed'));

      // 3. Preflight scan-load failure never falls back to allow.
      final reviewedTwoFindings = session.state.previewScan!;
      scanError = const DashboardHttpException(
        503,
        'skills/hub/scan',
        responseDetail: 'Scanner temporarily offline',
      );
      await session.install(
        route,
        reviewedScan: reviewedTwoFindings,
        confirm: () async => true,
        showResult: (_) async {},
      );
      expect(installCalls, 0);
      expect(session.state.error, contains('Could not verify the security scan'));
      expect(session.canInstall(route), isFalse);

      // 4. Reloading preview when scan fails keeps canInstall disabled.
      await session.loadPreview(route);
      expect(session.state.previewScan, isNull);
      expect(session.state.previewScanError, isNotNull);
      expect(session.canInstall(route), isFalse);

      // 5. Once scanner recovers and user reviews & confirms matching scan, install proceeds.
      scanError = null;
      await session.loadPreview(route);
      expect(session.canInstall(route), isTrue);
      final finalReviewed = session.state.previewScan!;
      var showedResult = false;
      await session.install(
        route,
        reviewedScan: finalReviewed,
        confirm: () async => true,
        showResult: (_) async => showedResult = true,
      );
      expect(installCalls, 1);
      expect(showedResult, isTrue);
    },
  );

  test(
    'hub_name is sent on Hub uninstall when declared name differs from lock key and resolves collisions by lock key',
    () async {
      final fixture = AdministrationFixture();
      addTearDown(fixture.server.close);
      final uninstalledNames = <String>[];
      var installed = [
        {
          'name': 'Pretty Weather',
          'hub_name': 'weather-lock-key',
          'description': 'Weather forecast',
          'provenance': 'hub',
          'path': '/skills/weather',
          'locked': false,
          'usage': 1,
          'enabled': true,
        },
      ];
      fixture.override = (method, path, query, body) async => switch (path) {
        'profiles' => {
          'profiles': [
            {'name': 'personal'},
          ],
        },
        'profiles/active' => {'current': 'personal', 'active': 'personal'},
        'skills' => {'data': installed},
        'skills/content' => {
          'name': 'Pretty Weather',
          'content': '# Weather',
          'path': '/skills/weather/SKILL.md',
        },
        'skills/hub/uninstall' => () {
          final key = body!['name'] as String;
          uninstalledNames.add(key);
          installed = const [];
          return {
            'ok': true,
            'name': skillHubActionName('uninstall', key, profile: 'personal'),
            'pid': 77,
          };
        }(),
        _ => throw StateError('Unexpected $method $path'),
      };

      final session = ProfileSkillsSession.library(
        fixture.server.profile('personal'),
      );
      addTearDown(session.dispose);
      await session.refresh();
      final skill = session.state.installed.single;
      expect(skill.hubName, 'weather-lock-key');
      expect(skill.hubLockKey, 'weather-lock-key');
      final route = session.openSkill(skill);
      await session.loadDetail(route);
      expect(session.canUninstall(route), isTrue);

      await session.uninstall(
        route,
        confirm: () async => true,
        showResult: (_) async {},
      );
      expect(uninstalledNames, ['weather-lock-key']);
      expect(session.state.error, isNull);
    },
  );

  test(
    'updateOne posts to skills/hub/update-one for one skill and fails closed on 404 without calling bulk update',
    () async {
      final fixture = AdministrationFixture();
      addTearDown(fixture.server.close);
      final singleUpdates = <String>[];
      var bulkUpdates = 0;
      var fail404 = false;
      fixture.override = (method, path, query, body) async => switch (path) {
        'profiles' => {
          'profiles': [
            {'name': 'personal'},
          ],
        },
        'profiles/active' => {'current': 'personal', 'active': 'personal'},
        'skills' => _library,
        'skills/hub/official' => {'skills': const [], 'partial': false},
        'skills/hub/updates' => {
          'updates': [
            {
              'name': 'alpha-skill',
              'identifier': 'official/alpha-skill',
              'source': 'official',
            },
            {
              'name': 'beta-skill',
              'identifier': 'official/beta-skill',
              'source': 'official',
            },
          ],
        },
        'skills/hub/update' => () {
          bulkUpdates++;
          return {'ok': true, 'name': 'skills-update', 'pid': 10};
        }(),
        'skills/hub/update-one' => () {
          final name = body!['name'] as String;
          singleUpdates.add(name);
          if (fail404) {
            throw const DashboardHttpException(
              404,
              'skills/hub/update-one',
              responseDetail: 'Not Found',
            );
          }
          return {
            'ok': true,
            'name': skillHubActionName('update', name, profile: 'personal'),
            'pid': 88,
          };
        }(),
        _ => throw StateError('Unexpected $method $path'),
      };

      final session = ProfileSkillsSession.hub(
        fixture.server.profile('personal'),
      );
      addTearDown(session.dispose);
      await session.refresh();
      await session.checkUpdates();
      expect(session.state.hubUpdates.updates, hasLength(2));

      await session.updateOne(
        'alpha-skill',
        confirm: () async => true,
        showResult: (_) async {},
      );
      expect(singleUpdates, ['alpha-skill']);
      expect(bulkUpdates, 0);
      expect(session.state.error, isNull);

      fail404 = true;
      await session.updateOne(
        'beta-skill',
        confirm: () async => true,
        showResult: (_) async {},
      );
      expect(singleUpdates, ['alpha-skill', 'beta-skill']);
      expect(bulkUpdates, 0);
      expect(
        session.state.error,
        contains('does not support updating a single Hub skill'),
      );

      // Single-skill update also works from a library session (installed skill detail).
      fail404 = false;
      final librarySession = ProfileSkillsSession.library(
        fixture.server.profile('personal'),
      );
      addTearDown(librarySession.dispose);
      await librarySession.refresh();
      await librarySession.updateOne(
        'alpha-skill',
        confirm: () async => true,
        showResult: (_) async {},
      );
      expect(singleUpdates, ['alpha-skill', 'beta-skill', 'alpha-skill']);
      expect(bulkUpdates, 0);
      expect(librarySession.state.error, isNull);
    },
  );
}

const _library = <String, dynamic>{
  'data': [
    {
      'name': 'research',
      'description': 'Research',
      'provenance': 'agent',
      'locked': false,
      'usage': 3,
      'enabled': true,
    },
  ],
};

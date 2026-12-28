import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/library_item.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/models/scheduled_task.dart';
import 'package:wing/core/screens/administration/connection_scheduled_tasks_page.dart';
import 'package:wing/core/screens/workspace_library_screen.dart';
import 'package:wing/core/services/connection_scheduled_tasks_session.dart';
import 'package:wing/core/services/owned_remote_files.dart';
import 'package:wing/core/services/remote_files_client.dart';
import 'package:wing/core/services/workspace_library_session.dart';
import 'package:wing/core/theme/profile_workspace_theme.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/adaptive_inspector_pane.dart';
import 'package:wing/core/widgets/chat_image_preview.dart';
import 'package:wing/core/widgets/studio_loading.dart';

import 'support/administration_fixture.dart';
import 'support/scheduled_tasks_fixture.dart';

// 1x1 transparent PNG.
final _samplePng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _FakeRemoteFiles implements RemoteFilesDataSource {
  @override
  Future<RemoteFileDownload> download(
    String path, {
    required String profileName,
    required String storedSessionId,
  }) async {
    return RemoteFileDownload(
      filename: path.split('/').last,
      bytes: path.endsWith('.png')
          ? _samplePng
          : utf8.encode('Downloaded content for $path'),
    );
  }

  @override
  Future<RemoteTextPreview> readText(
    String path, {
    required String profileName,
    required String storedSessionId,
  }) async {
    return RemoteTextPreview(
      path: path,
      text: '# Release Notes\nAll checks passed for $path.',
      language: 'markdown',
      mimeType: 'text/markdown',
      binary: false,
      truncated: false,
    );
  }
}

class _FakeLibrarySource implements WorkspaceLibrarySource {
  _FakeLibrarySource(this.chats, this.messages, {this.remote});

  final List<LibraryChatSummary> chats;
  final Map<(String, String), List<Map<String, dynamic>>> messages;
  final openedSources = <LibraryItem>[];
  late final _FakeRemoteFiles _remote = remote ?? _FakeRemoteFiles();
  final _FakeRemoteFiles? remote;

  @override
  Future<void>? refreshObservedChats() => null;

  @override
  List<LibraryChatSummary> observedChats() => List.of(chats);

  @override
  List<Map<String, dynamic>> cachedMessages(
    String profileName,
    String sessionId,
  ) => messages[(profileName, sessionId)] ?? const [];

  @override
  Future<List<Map<String, dynamic>>> fetchRecentMessages(
    String profileName,
    String sessionId, {
    int limit = 100,
  }) async => messages[(profileName, sessionId)] ?? const [];

  @override
  OwnedRemoteFiles openRemoteFiles(String profileName, String sessionId) =>
      OwnedRemoteFiles(
        source: _remote,
        profileName: profileName,
        storedSessionId: sessionId,
        release: () {},
      );

  @override
  Future<void> openSourceMessage(LibraryItem item) async {
    openedSources.add(item);
  }
}

Widget _appShell(
  Widget child, {
  Brightness brightness = Brightness.dark,
}) => MaterialApp(
  theme: profileWorkspaceTheme(
    wingTheme(brightness),
    accent: WorkspaceAccent.teal,
  ),
  builder: (context, inner) => StudioLoadingFrame(child: inner!),
  home: child,
);

void main() {
  group('Phase 2 DeX 3-pane — Routines (>= 1200dp)', () {
    testWidgets(
      'shows Schedule & run inspector, loads conversation trace, switches to script run, supports Ask agent, and toggles Pane 3',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final traceGate = Completer<Map<String, dynamic>>();
        final openedSessions = <ProfileSessionKey>[];
        final investigations = <ScheduledTaskInvestigationRequest>[];

        final routineA = taskJson(
          id: 'daily-brief',
          name: 'Daily briefing',
          state: 'scheduled',
          profile: 'default',
        )
          ..['schedule_display'] = 'Daily at 08:00'
          ..['timezone'] = 'Asia/Singapore'
          ..['deliver'] = 'inbox, local'
          ..['wrap_response'] = true
          ..['catch_up'] = false
          ..['last_error'] = 'SMTP relay timed out on final alert.'
          ..['last_run_at'] = '2026-12-10T08:00:00Z'
          ..['next_run_at'] = '2026-12-11T08:00:00Z';

        final routineB = taskJson(
          id: 'nightly-clean',
          name: 'Nightly cleanup',
          state: 'scheduled',
          profile: 'work',
        )
          ..['schedule_display'] = 'Daily at 02:00'
          ..['next_run_at'] = '2026-12-11T02:00:00Z';

        final admin = AdministrationFixture('Claw')
          ..override = (method, endpoint, query, body) async {
            if (method == 'GET' && endpoint == 'profiles') {
              return {
                'profiles': [
                  {
                    'name': 'default',
                    'display_name': 'Home',
                    'is_default': true,
                  },
                  {'name': 'work', 'display_name': 'Work'},
                ],
              };
            }
            if (method == 'GET' && endpoint == 'profiles/active') {
              return {'current': 'default', 'active': 'default'};
            }
            final profile = query['profile'] ?? '';
            if (method == 'GET' && endpoint == 'cron/jobs') {
              return {
                'data': profile == 'default' ? [routineA] : [routineB],
              };
            }
            if (method == 'GET' && endpoint == 'cron/jobs/daily-brief/runs') {
              return {
                'runs': [
                  {
                    'id': 'run-conv-1',
                    'source': 'cron',
                    'title': 'Morning brief chat',
                    'preview': 'Fallback preview text',
                    'started_at': 1796889600,
                    'is_active': true,
                  },
                  {
                    'id': 'run-script-2',
                    'source': 'cron_output',
                    'title': 'Backup check script',
                    'preview': 'OK: 14 snapshots verified\nexit=0',
                    'started_at': 1796803200,
                    'is_active': false,
                  },
                  {
                    'id': 'run-conv-offline',
                    'source': 'cron',
                    'title': 'Offline trace run',
                    'preview': 'Preview fallback when history unavailable',
                    'started_at': 1796716800,
                    'is_active': false,
                  },
                ],
              };
            }
            if (method == 'GET' && endpoint == 'cron/jobs/nightly-clean/runs') {
              return {'runs': const <Map<String, dynamic>>[]};
            }
            if (method == 'GET' &&
                endpoint == 'sessions/run-conv-1/messages') {
              return traceGate.future;
            }
            if (method == 'GET' &&
                endpoint == 'sessions/run-conv-offline/messages') {
              throw StateError('History unavailable');
            }
            throw StateError('Unexpected request $method $endpoint');
          }
          ..rpcOverride = (method, params) async => {
            'rooms': const <Map<String, dynamic>>[],
            'next_offset': null,
          };

        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _appShell(
            ConnectionScheduledTasksPage(
              createSession: () => ConnectionScheduledTasksSession(
                server: admin.server,
                preferences: prefs,
              ),
              onOpenMenu: () {},
              onOpenSession: (key) async => openedSessions.add(key),
              onInvestigate: investigations.add,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 50));

        // Pane 3 defaults open on wide DeX with Schedule & delivery metadata.
        final inspectorPane = find.byKey(
          const ValueKey('routine-inspector-pane'),
        );
        expect(inspectorPane, findsOneWidget);
        expect(find.text('Schedule & run'), findsOneWidget);
        expect(
          find.descendant(
            of: inspectorPane,
            matching: find.text('Asia/Singapore'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: inspectorPane,
            matching: find.text('Hermes Inbox · Saved on server'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: inspectorPane,
            matching: find.text('Skip missed runs'),
          ),
          findsOneWidget,
        );

        // Conversation run defaults to latest run and shows immediate trace loading.
        expect(
          find.byKey(const ValueKey('routine-inspector-trace-loading')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('routine-inspector-active-badge')),
          findsOneWidget,
        );

        // Complete the session history trace request.
        traceGate.complete({
          'session_id': 'run-conv-1',
          'messages': [
            {
              'id': 1,
              'role': 'user',
              'content': 'Generate the daily briefing.',
            },
            {
              'id': 2,
              'role': 'assistant',
              'content': '',
              'tool_calls': [
                {
                  'id': 'tc-1',
                  'function': {'name': 'fetch_calendar'},
                },
              ],
            },
            {
              'id': 3,
              'role': 'tool',
              'tool_call_id': 'tc-1',
              'tool_name': 'fetch_calendar',
              'content': '3 meetings today',
            },
            {
              'id': 4,
              'role': 'assistant',
              'content': 'Summary: 3 meetings scheduled; inbox is clear.',
            },
          ],
        });
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('routine-inspector-trace')),
          findsOneWidget,
        );
        expect(find.text('fetch_calendar'), findsOneWidget);
        expect(
          find.text('Summary: 3 meetings scheduled; inbox is clear.'),
          findsOneWidget,
        );

        // Icon-only Open full run chat and Ask agent actions work.
        expect(
          find.byKey(const ValueKey('routine-inspector-copy-output')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('routine-inspector-open-chat')),
        );
        await tester.pumpAndSettle();
        expect(openedSessions, hasLength(1));
        expect(openedSessions.single.sessionId, 'run-conv-1');

        await tester.tap(
          find.byKey(const ValueKey('routine-inspector-ask-agent')),
        );
        await tester.pumpAndSettle();
        expect(investigations, hasLength(1));
        expect(investigations.single.task.id, 'daily-brief');

        // Select the script run in Recent runs -> monospace script log box.
        final detailScrollable = find
            .descendant(
              of: find.byKey(const ValueKey('task-detail-scroll')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('task-run-run-script-2')),
          200,
          scrollable: detailScrollable,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('task-run-run-script-2')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('task-run-run-script-2')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('routine-inspector-script-output')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('routine-inspector-copy-script')),
          findsOneWidget,
        );
        expect(
          find.textContaining('OK: 14 snapshots verified'),
          findsWidgets,
        );

        // Select conversation run whose history fails -> graceful fallback to preview.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('task-run-run-conv-offline')),
          200,
          scrollable: detailScrollable,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('task-run-run-conv-offline')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('task-run-run-conv-offline')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('routine-inspector-preview-fallback')),
          findsOneWidget,
        );
        expect(
          find.text('Preview fallback when history unavailable'),
          findsWidgets,
        );

        // Toggle Pane 3 closed via header toggle button, switch routine, verify stays closed, then reopen via Ctrl+.
        await tester.tap(
          find.byKey(const ValueKey('adaptive-inspector-toggle')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('routine-inspector-pane')), findsNothing);

        await tester.tap(
          find.byKey(const ValueKey('routine-row-work-nightly-clean')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('routine-inspector-pane')), findsNothing);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.period);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('routine-inspector-pane')),
          findsOneWidget,
        );

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'renders cleanly at 1200dp boundary in light mode without overflow',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final admin = AdministrationFixture('Claw')
          ..override = (method, endpoint, query, body) async {
            if (method == 'GET' && endpoint == 'profiles') {
              return {
                'profiles': [
                  {
                    'name': 'default',
                    'display_name': 'Home',
                    'is_default': true,
                  },
                ],
              };
            }
            if (method == 'GET' && endpoint == 'profiles/active') {
              return {'current': 'default', 'active': 'default'};
            }
            if (method == 'GET' && endpoint == 'cron/jobs') {
              return {
                'data': [
                  taskJson(
                    id: 'brief',
                    name: 'Briefing',
                    state: 'scheduled',
                    profile: 'default',
                  )..['schedule_display'] = 'Daily at 08:00',
                ],
              };
            }
            if (method == 'GET' && endpoint == 'cron/jobs/brief/runs') {
              return {'runs': const <Map<String, dynamic>>[]};
            }
            return const {};
          }
          ..rpcOverride = (method, params) async => {
            'rooms': const <Map<String, dynamic>>[],
            'next_offset': null,
          };

        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _appShell(
            ConnectionScheduledTasksPage(
              createSession: () => ConnectionScheduledTasksSession(
                server: admin.server,
                preferences: prefs,
              ),
              onOpenSession: (_) async {},
            ),
            brightness: Brightness.light,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AdaptiveInspectorPane), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Phase 2 DeX 3-pane — Library (>= 1200dp)', () {
    testWidgets(
      'shows Collections/Profile facets, selects File/Image/Link into Pane 3, supports lightbox & actions, and toggles Pane 3',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10, 12, 0);
        final remote = _FakeRemoteFiles();
        final savedFiles = <RemoteFileDownload>[];
        final openedLinks = <String>[];
        final source = _FakeLibrarySource(
          [
            LibraryChatSummary(
              profileName: 'default',
              isDefaultProfile: true,
              sessionId: 'sess-home',
              title: 'Architecture Review',
              updatedAt: now.subtract(const Duration(minutes: 10)),
            ),
            LibraryChatSummary(
              profileName: 'work',
              isDefaultProfile: false,
              sessionId: 'sess-work',
              title: 'Release Checklist',
              updatedAt: now.subtract(const Duration(hours: 1)),
            ),
          ],
          {
            ('default', 'sess-home'): [
              {
                'id': 1,
                'role': 'assistant',
                'content':
                    'MEDIA:/srv/diagrams/arch.png\n'
                    'Saved [notes.md](/srv/docs/notes.md)\n'
                    'See https://docs.hermes.dev/guides/dex',
              },
            ],
            ('work', 'sess-work'): [
              {
                'id': 2,
                'role': 'assistant',
                'content': 'Saved [deploy.json](/srv/work/deploy.json)',
              },
            ],
          },
          remote: remote,
        );
        final session = WorkspaceLibrarySession(
          source: source,
          saveFile: (file) async {
            savedFiles.add(file);
            return true;
          },
        );
        addTearDown(session.dispose);

        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _appShell(
            WorkspaceLibraryScreen(
              session: session,
              onOpenMenu: () {},
              onOpenLink: (url) async => openedLinks.add(url),
              now: () => now,
              autoRefresh: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Pane 1 (248dp facets), Pane 2 (browser), Pane 3 (340dp inspector) all present.
        expect(find.byKey(const ValueKey('library-facets-pane')), findsOneWidget);
        expect(
          tester.getSize(find.byKey(const ValueKey('library-facets-pane'))).width,
          248,
        );
        expect(find.byKey(const ValueKey('library-browser-pane')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('library-inspector-pane')),
          findsOneWidget,
        );
        expect(
          tester
              .getSize(find.byKey(const ValueKey('library-inspector-pane')))
              .width,
          340,
        );

        // First available item (arch.png image) is selected immediately into Pane 3.
        expect(
          find.byKey(const ValueKey('library-inspector-image-preview')),
          findsOneWidget,
        );
        expect(find.text('${_samplePng.length} B'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('library-inspector-provenance-card')),
          findsOneWidget,
        );

        // Select a File item -> Pane 3 shows file path, inline preview snippet, download & source chat.
        await tester.tap(
          find.byKey(
            const ValueKey(
              ('library-item', ('default', 'sess-home', '/srv/docs/notes.md')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('library-inspector-file-path')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('library-inspector-file-snippet')),
          findsOneWidget,
        );
        expect(
          find.textContaining('All checks passed for /srv/docs/notes.md.'),
          findsOneWidget,
        );

        // Download file via icon-only Download button in Pane 3.
        await tester.tap(
          find.byKey(const ValueKey('library-inspector-download')),
        );
        await tester.pumpAndSettle();
        expect(savedFiles, hasLength(1));
        expect(savedFiles.single.filename, 'notes.md');

        // Open originating chat from Pane 3.
        await tester.tap(
          find.byKey(const ValueKey('library-inspector-source-chat')),
        );
        await tester.pumpAndSettle();
        expect(source.openedSources, hasLength(1));
        expect(source.openedSources.single.sessionId, 'sess-home');

        // Select a Link item -> Pane 3 shows domain pill, full URL, Open external.
        await tester.tap(
          find.byKey(
            const ValueKey(
              (
                'library-item',
                ('default', 'sess-home', 'https://docs.hermes.dev/guides/dex'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('library-inspector-domain-pill')),
          findsOneWidget,
        );
        expect(find.text('docs.hermes.dev'), findsWidgets);
        expect(
          find.byKey(const ValueKey('library-inspector-link-url')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('library-inspector-open-external')),
        );
        await tester.pumpAndSettle();
        expect(openedLinks, ['https://docs.hermes.dev/guides/dex']);

        // Filter by Profile facet 'work' -> only deploy.json remains.
        await tester.tap(find.byKey(const ValueKey('library-agent-work')));
        await tester.pumpAndSettle();
        expect(find.text('deploy.json'), findsWidgets);
        expect(find.text('notes.md'), findsNothing);

        // Reset profile to All profiles and filter by Images, then tap Expand to open lightbox.
        await tester.tap(find.byKey(const ValueKey('library-agent-all')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('library-filter-image')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(
            const ValueKey(
              (
                'library-image-expand',
                ('default', 'sess-home', '/srv/diagrams/arch.png'),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(ChatImagePreview), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();

        // Toggle Pane 3 off via header button and back on via Ctrl+.
        await tester.tap(
          find.byKey(const ValueKey('adaptive-inspector-toggle')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('library-inspector-pane')),
          findsNothing,
        );

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.period);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('library-inspector-pane')),
          findsOneWidget,
        );

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'renders cleanly at 1200dp boundary in light mode without overflow',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10, 12, 0);
        final source = _FakeLibrarySource(
          [
            LibraryChatSummary(
              profileName: 'work',
              sessionId: 's1',
              title: 'Spec Review',
              updatedAt: now,
            ),
          ],
          {
            ('work', 's1'): [
              {
                'id': 1,
                'role': 'assistant',
                'content': 'Check https://example.com/spec',
              },
            ],
          },
        );
        final session = WorkspaceLibrarySession(source: source);
        addTearDown(session.dispose);

        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _appShell(
            WorkspaceLibraryScreen(
              session: session,
              now: () => now,
              autoRefresh: false,
            ),
            brightness: Brightness.light,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AdaptiveInspectorPane), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'renders external HTTP(S) image preview and dimensions in Pane 3 inspector without Hermes download',
      (tester) async {
        const extUrl = 'https://ae01.alicdn.com/kf/Sc9f913b683674f7d9d4.jpg';
        await HttpOverrides.runZoned(() async {
          final now = DateTime.utc(2026, 12, 10, 12, 0);
          final source = _FakeLibrarySource(
            [
              LibraryChatSummary(
                profileName: 'butler',
                sessionId: 'sess-butler',
                title: 'Hardware Search',
                updatedAt: now,
              ),
            ],
            {
              ('butler', 'sess-butler'): [
                {
                  'id': 1,
                  'role': 'assistant',
                  'content': '![G Clamp]($extUrl)',
                },
              ],
            },
          );
          final session = WorkspaceLibrarySession(source: source);
          addTearDown(session.dispose);

          tester.view.physicalSize = const Size(1440, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            _appShell(
              WorkspaceLibraryScreen(
                session: session,
                now: () => now,
                autoRefresh: false,
              ),
            ),
          );
          await tester.pump();
          await tester.pump();
          await tester.runAsync(() async {
            for (final element in find.byType(Image).evaluate()) {
              final image = element.widget as Image;
              await precacheImage(image.image, element, onError: (_, _) {});
            }
          });
          await tester.pumpAndSettle();

          final previewBox = find.byKey(
            const ValueKey('library-inspector-image-preview'),
          );
          expect(previewBox, findsOneWidget);
          final inspectorImage = tester.widget<Image>(
            find.descendant(of: previewBox, matching: find.byType(Image)),
          );
          final networkProvider = inspectorImage.image as NetworkImage;
          expect(networkProvider.url, extUrl);
          expect(networkProvider.headers, isNull);
          expect(find.text('1 × 1 px'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }, createHttpClient: (_) => _MockImageHttpClient(_samplePng));
      },
    );
  });
}

class _MockImageHttpClient implements HttpClient {
  _MockImageHttpClient(this._bytes);

  final Uint8List _bytes;

  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async =>
      _MockImageHttpClientRequest(_bytes);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockImageHttpClientRequest implements HttpClientRequest {
  _MockImageHttpClientRequest(this._bytes);

  final Uint8List _bytes;

  @override
  final HttpHeaders headers = _MockHttpHeaders();

  @override
  Future<HttpClientResponse> close() async =>
      _MockImageHttpClientResponse(_bytes);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockHttpHeaders implements HttpHeaders {
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  void forEach(void Function(String name, List<String> values) action) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockImageHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _MockImageHttpClientResponse(this._bytes);

  final Uint8List _bytes;

  @override
  int get statusCode => HttpStatus.ok;

  @override
  int get contentLength => _bytes.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.fromIterable([_bytes]).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

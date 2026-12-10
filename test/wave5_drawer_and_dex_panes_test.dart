import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/library_item.dart';
import 'package:wing/core/screens/administration/admin_scheduled_task_detail_page.dart';
import 'package:wing/core/screens/administration/connection_scheduled_tasks_page.dart';
import 'package:wing/core/screens/workspace_library_screen.dart';
import 'package:wing/core/services/connection_scheduled_tasks_session.dart';
import 'package:wing/core/services/owned_remote_files.dart';
import 'package:wing/core/services/remote_files_client.dart';
import 'package:wing/core/services/workspace_library_session.dart';
import 'package:wing/core/theme/profile_workspace_theme.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/app_drawer.dart';
import 'package:wing/core/widgets/selection_viewport.dart';
import 'package:wing/core/widgets/studio_loading.dart';

import 'support/administration_fixture.dart';
import 'support/scheduled_tasks_fixture.dart';

class _FakeRemoteFiles implements RemoteFilesDataSource {
  @override
  Future<RemoteFileDownload> download(
    String path, {
    required String profileName,
    required String storedSessionId,
  }) async => RemoteFileDownload(
    filename: path.split('/').last,
    bytes: utf8.encode('demo'),
  );

  @override
  Future<RemoteTextPreview> readText(
    String path, {
    required String profileName,
    required String storedSessionId,
  }) async => RemoteTextPreview(
    path: path,
    text: 'Hello from $path',
    language: 'text',
    mimeType: 'text/plain',
    binary: false,
    truncated: false,
  );
}

class _FakeLibrarySource implements WorkspaceLibrarySource {
  _FakeLibrarySource(this.chats, this.messages);

  final List<LibraryChatSummary> chats;
  final Map<(String, String), List<Map<String, dynamic>>> messages;
  final openedSources = <LibraryItem>[];
  final _remote = _FakeRemoteFiles();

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
  double textScale = 1.0,
}) => MaterialApp(
  theme: profileWorkspaceTheme(
    wingTheme(brightness),
    accent: WorkspaceAccent.teal,
  ),
  builder: (context, inner) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: StudioLoadingFrame(child: inner!),
  ),
  home: child,
);

void main() {
  group('Wave 5A — AppDrawer subtle unread/alert badges', () {
    testWidgets(
      'keeps all 10 destinations (including Analytics) and shows subtle Recents & Health badges',
      (tester) async {
        for (final brightness in Brightness.values) {
          for (final scale in [1.0, 2.0]) {
            await tester.pumpWidget(
              _appShell(
                Scaffold(
                  body: AppDrawer(
                    selected: AppDestination.chats,
                    onSelected: (_) {},
                    badges: const {
                      AppDestination.activity: 3,
                      AppDestination.health: 120,
                    },
                  ),
                ),
                brightness: brightness,
                textScale: scale,
              ),
            );
            await tester.pumpAndSettle();

            expect(find.byKey(const ValueKey('nav-analytics')), findsOneWidget);
            expect(
              find.byKey(const ValueKey('nav-connections')),
              findsOneWidget,
            );
            expect(find.text('Fleet'), findsOneWidget);

            expect(
              find.byKey(const ValueKey('nav-badge-activity')),
              findsOneWidget,
            );
            expect(find.text('3'), findsOneWidget);
            expect(
              find.byKey(const ValueKey('nav-badge-health')),
              findsOneWidget,
            );
            expect(find.text('99+'), findsOneWidget);
            expect(
              find.byKey(const ValueKey('nav-badge-chats')),
              findsNothing,
            );
            expect(tester.takeException(), isNull);
          }
        }
      },
    );
  });

  group('Wave 5B — DeX two-pane Library & Routines', () {
    testWidgets(
      'WorkspaceLibraryScreen shows inline detail pane on wide DeX (1100dp) and single-pane on compact (390dp)',
      (tester) async {
        final now = DateTime.utc(2026, 12, 10, 12, 0);
        final source = _FakeLibrarySource(
          [
            LibraryChatSummary(
              profileName: 'work',
              isDefaultProfile: false,
              sessionId: 'sess-1',
              title: 'Release prep',
              updatedAt: now,
            ),
          ],
          {
            ('work', 'sess-1'): [
              {
                'id': 1,
                'role': 'assistant',
                'content':
                    'Saved [report.md](/tmp/report.md) and docs https://example.com/release',
                'timestamp': now.toIso8601String(),
              },
            ],
          },
        );
        final session = WorkspaceLibrarySession(source: source);
        addTearDown(session.dispose);

        // Wide DeX viewport (1100x800).
        tester.view.physicalSize = const Size(1100, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _appShell(
            WorkspaceLibraryScreen(
              session: session,
              onOpenMenu: () {},
              now: () => now,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byTooltip('Open navigation menu'), findsNothing);
        expect(
          find.byKey(const ValueKey('library-detail-preview')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('library-detail-source-chat')),
          findsOneWidget,
        );
        expect(find.byType(SelectionViewport), findsWidgets);

        await tester.tap(
          find.byKey(const ValueKey('library-detail-source-chat')),
        );
        await tester.pumpAndSettle();
        expect(source.openedSources, hasLength(1));

        // Compact phone viewport (390x844).
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Open navigation menu'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('library-detail-preview')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'ConnectionScheduledTasksPage renders inline detail pane on wide DeX (1100dp)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final admin = AdministrationFixture('Claw')
          ..override = (method, endpoint, query, body) async {
            if (method == 'GET' && endpoint == 'profiles') {
              return {
                'profiles': [
                  {'name': 'default', 'display_name': 'Home', 'is_default': true},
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
                    id: 'daily-brief',
                    name: 'Daily briefing',
                    state: 'scheduled',
                    profile: 'default',
                  )..['schedule_display'] = 'Daily at 08:00',
                ],
              };
            }
            if (method == 'GET' && endpoint == 'cron/jobs/daily-brief') {
              return {
                'data': taskJson(
                  id: 'daily-brief',
                  name: 'Daily briefing',
                  state: 'scheduled',
                  profile: 'default',
                )..['schedule_display'] = 'Daily at 08:00',
              };
            }
            if (method == 'GET' && endpoint == 'cron/jobs/daily-brief/runs') {
              return {'data': const <Map<String, dynamic>>[]};
            }
            return const {};
          }
          ..rpcOverride = (method, params) async => {
            'rooms': const <Map<String, dynamic>>[],
            'next_offset': null,
          };

        tester.view.physicalSize = const Size(1100, 800);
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
              onOpenSession: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byTooltip('Open navigation menu'), findsNothing);
        expect(find.byType(AdminScheduledTaskDetailPage), findsOneWidget);
        expect(find.text('Daily briefing'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

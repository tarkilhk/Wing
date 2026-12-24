import 'support/canonical_gateway_fixture.dart';
import 'support/composer_fixture.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/chat_browser_data.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/chat_list_view.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/screens/profile_project_actions.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/profiles_repository.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ProjectHost {
  final calls = <(String, String, Map<String, dynamic>)>[];
  final projects = <String, List<Map<String, dynamic>>>{
    'a': [
      {
        'id': 'project-a',
        'label': 'A project',
        'path': '/a',
        'lastActive': 2,
        'color': '#112233',
        'icon': 'folder',
      },
    ],
    'b': [
      {'id': 'project-b', 'label': 'B project', 'path': '/b', 'lastActive': 1},
    ],
  };
  final history = <String, List<Map<String, dynamic>>>{};
  bool rejectUpdateAck = false;
  bool rejectDeleteAck = false;
  bool failDeleteRefresh = false;
  final failNextTree = <String>{};
  Completer<void>? deleteStarted;
  Completer<void>? deleteGate;
  Completer<void>? folderStarted;
  Completer<void>? folderGate;
  bool failFolder = false;
  bool rejectFolderAck = false;
  bool failCreate = false;
  final folderAckOverrides = <String, dynamic>{};
  String? confirmedFolder;

  Future<ProfileDiscovery> discover() async => ProfileDiscovery(
    profiles: const [
      HermesProfile(name: 'a'),
      HermesProfile(name: 'b'),
    ],
    currentName: 'a',
    activeName: 'a',
  );

  ProfileGateway gateway(WorkspaceScope scope) => ProfileGateway(
    scope: scope,
    discover: discover,
    ownedPost: (endpoint, body, canDispatch, onDispatched) async {
      if (!canDispatch()) throw StateError('Creation retired');
      onDispatched();
      calls.add((scope.profileName, endpoint, body));
      expect(Uri.parse(endpoint).path, 'files/mkdir');
      expect(Uri.parse(endpoint).queryParameters['profile'], scope.profileName);
      folderStarted?.complete();
      await folderGate?.future;
      if (failFolder) throw StateError('Directory is not writable');
      final path = confirmedFolder ?? body['path'];
      return {
        'ok': !rejectFolderAck,
        'path': path,
        'entry': {'path': path, 'is_directory': true},
        ...folderAckOverrides,
      };
    },
    get: (path, query) async {
      if (path == 'sessions') {
        return {
          'offset': int.parse(query['offset']!),
          'limit': int.parse(query['limit']!),
          'total': 1,
          'sessions': [
            {
              'id': '${scope.profileName}-chat',
              'title': '${scope.profileName} chat',
              'profile': scope.profileName,
            },
          ],
        };
      }
      if (path.endsWith('/messages')) {
        final id = Uri.decodeComponent(path.split('/')[1]);
        final offset = int.parse(query['offset']!);
        final limit = int.parse(query['limit']!);
        final rows = (history[id] ?? <Map<String, dynamic>>[])
            .skip(offset)
            .take(limit)
            .toList();
        return {
          'session_id': id,
          'messages': rows,
          'pagination': {
            'offset': offset,
            'limit': limit,
            'returned': rows.length,
            'has_more': false,
            'next_cursor': null,
            'order': 'latest',
          },
        };
      }
      throw StateError('Unexpected read $path');
    },
    rpc: (method, params) async {
      calls.add((scope.profileName, method, params));
      switch (method) {
        case 'projects.create':
          if (failCreate) throw StateError('Project registration failed');
          return {
            'project': {
              'id': 'created',
              'name': params['name'],
              'primary_path': params['primary_path'],
              'color': params['color'],
              'icon': params['icon'],
              if (params['agents'] is List) 'agents': params['agents'],
            },
          };
        case 'projects.get':
          final id = params['id'];
          final found = projects[scope.profileName]!.firstWhere(
            (p) => p['id'] == id,
          );
          return {
            'project': {
              ...found,
              'name': found['label'],
              'primary_path': found['path'],
            },
          };
        case 'projects.set_agents':
          final id = params['id'];
          final agents = List<String>.from(params['agents'] as List);
          final found = projects[scope.profileName]!.firstWhere(
            (p) => p['id'] == id,
          );
          final updated = {
            ...found,
            'name': found['label'],
            'primary_path': found['path'],
            'agents': agents,
          };
          for (final profile in projects.keys) {
            projects[profile] = [
              for (final p in projects[profile]!)
                if (p['id'] != id) p,
              if (agents.contains(profile)) {...found, 'agents': agents},
            ];
          }
          return {'project': updated};
        case 'session.resume':
          return {
            ...canonicalSnapshotFields,
            'session_id': '${scope.profileName}-runtime',
            'stored_session_id': params['session_id'],
            'status': 'idle',
            'messages':
                history[params['session_id']] ?? <Map<String, dynamic>>[],
            'running': false,
            'info': {'profile_name': scope.profileName},
          };
        case 'projects.tree':
          if (failNextTree.remove(scope.profileName)) {
            throw StateError('Tree refresh failed');
          }
          return {'projects': projects[scope.profileName]};
        case 'projects.project_sessions':
          return {
            'project': {
              'id': params['project_id'],
              'repos': const [],
              'shelfSessions': const [],
              'hasMore': false,
              'nextCursor': null,
            },
          };
        case 'projects.update':
          if (rejectUpdateAck) return {};
          final id = params['id'];
          projects[scope.profileName] = [
            for (final project in projects[scope.profileName]!)
              if (project['id'] == id)
                {
                  ...project,
                  if (params['name'] case final String name) 'label': name,
                  if (params.containsKey('color'))
                    'color': params['color'] == '' ? null : params['color'],
                  if (params.containsKey('icon'))
                    'icon': params['icon'] == '' ? null : params['icon'],
                }
              else
                project,
          ];
          return {
            'project': {
              ...projects[scope.profileName]!.firstWhere((p) => p['id'] == id),
              'name': projects[scope.profileName]!.firstWhere(
                (p) => p['id'] == id,
              )['label'],
              'primary_path': projects[scope.profileName]!.firstWhere(
                (p) => p['id'] == id,
              )['path'],
            },
          };
        case 'projects.delete':
          deleteStarted?.complete();
          await deleteGate?.future;
          if (rejectDeleteAck) return {};
          final id = params['id'];
          projects[scope.profileName] = [
            for (final project in projects[scope.profileName]!)
              if (project['id'] != id) project,
          ];
          if (failDeleteRefresh) failNextTree.add(scope.profileName);
          return {'projects': projects[scope.profileName], 'active_id': null};
        default:
          throw StateError('Unexpected RPC $method');
      }
    },
  );
}

void main() {
  late _ProjectHost host;
  late ProfileWorkspaceController controller;
  late AppPreferences appPreferences;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    host = _ProjectHost();
    final preferences = await SharedPreferences.getInstance();
    appPreferences = AppPreferences(preferences);
    controller = ProfileWorkspaceController(
      connectionIdentity: 'project-host',
      access: ConnectionAccess(
        connection: SavedConnection(
          id: 'host',
          label: 'Host',
          host: 'localhost',
          port: 1,
          apiKey: '',
        ),
        dashboardOAuth: null,
      ),
      preferences: preferences,
      appPreferences: appPreferences,
      gatewayFactory: host.gateway,
    );
    await controller.initialize();
  });

  tearDown(() {
    controller.dispose();
    appPreferences.dispose();
  });

  test(
    'creates the folder before registering the confirmed project path',
    () async {
      host.confirmedFolder = '/resolved/new';
      host.folderStarted = Completer<void>();
      host.folderGate = Completer<void>();
      final owner = controller.current!;
      final creating = controller.createProject(
        'New project',
        '/requested/new',
        color: '#112233',
        icon: 'folder',
        canDispatch: () => true,
      );
      await host.folderStarted!.future;
      expect(owner.creatingProject, isTrue);
      expect(host.calls.where((call) => call.$2 == 'projects.create'), isEmpty);
      expect(owner.projects, hasLength(1));
      host.folderGate!.complete();
      await creating;
      final mutations = host.calls
          .where(
            (call) =>
                call.$2.startsWith('files/mkdir') ||
                call.$2 == 'projects.create',
          )
          .toList();
      expect(mutations.map((call) => call.$2), [
        'files/mkdir?profile=a',
        'projects.create',
      ]);
      expect(mutations.first.$3, {'path': '/requested/new'});
      expect(mutations.last.$3, {
        'name': 'New project',
        'folders': ['/resolved/new'],
        'primary_path': '/resolved/new',
        'color': '#112233',
        'icon': 'folder',
        'profile': 'a',
      });
      expect(owner.projects.last['path'], '/resolved/new');
      expect(owner.creatingProject, isFalse);
    },
  );

  for (final rejectAck in [false, true]) {
    test(
      'folder ${rejectAck ? 'missing acknowledgement' : 'failure'} prevents project registration',
      () async {
        host.failFolder = !rejectAck;
        host.rejectFolderAck = rejectAck;
        await expectLater(
          controller.createProject(
            'New project',
            '/new',
            color: '#112233',
            icon: 'folder',
            canDispatch: () => true,
          ),
          throwsStateError,
        );
        expect(
          host.calls.where((call) => call.$2 == 'projects.create'),
          isEmpty,
        );
        expect(controller.current!.projects, hasLength(1));
        expect(controller.current!.creatingProject, isFalse);
      },
    );
  }

  test(
    'retirement after folder creation prevents project registration',
    () async {
      host.folderStarted = Completer<void>();
      host.folderGate = Completer<void>();
      var active = true;
      final creating = controller.createProject(
        'New project',
        '/new',
        color: '#112233',
        icon: 'folder',
        canDispatch: () => active,
      );
      final failure = expectLater(
        creating,
        throwsA(isA<DashboardRequestNotSentException>()),
      );
      await host.folderStarted!.future;
      active = false;
      host.folderGate!.complete();
      await failure;
      expect(host.calls.where((call) => call.$2 == 'projects.create'), isEmpty);
      expect(controller.current!.projects, hasLength(1));
      expect(controller.current!.creatingProject, isFalse);
    },
  );

  test(
    'browser publishes project creation through failure and retry',
    () async {
      final browser = ChatBrowserData(controller);
      addTearDown(browser.dispose);
      final pending = <bool>[];
      browser.addListener(() => pending.add(browser.workspace.mutating));
      host.failFolder = true;
      await browser.run(
        () => controller.createProject(
          'New project',
          '/new',
          color: '#112233',
          icon: 'folder',
          canDispatch: () => true,
        ),
      );
      expect(pending, contains(true));
      expect(pending.last, isFalse);
      expect(browser.notice, contains('project folder'));
      host.failFolder = false;
      expect(
        await browser.run(
          () => controller.createProject(
            'New project',
            '/new',
            color: '#112233',
            icon: 'folder',
            canDispatch: () => true,
          ),
        ),
        isTrue,
      );
      expect(browser.workspace.mutating, isFalse);
      expect(browser.notice, isNull);
    },
  );

  for (final acknowledgement in <Map<String, dynamic>>[
    {'path': ''},
    {'entry': null},
    {
      'entry': {'path': '/new', 'is_directory': false},
    },
    {
      'entry': {'path': '/different', 'is_directory': true},
    },
  ]) {
    test(
      'unconfirmed directory $acknowledgement prevents registration',
      () async {
        host.folderAckOverrides.addAll(acknowledgement);
        await expectLater(
          controller.createProject(
            'New project',
            '/new',
            color: '#112233',
            icon: 'folder',
            canDispatch: () => true,
          ),
          throwsStateError,
        );
        expect(
          host.calls.where((call) => call.$2 == 'projects.create'),
          isEmpty,
        );
        expect(controller.current!.creatingProject, isFalse);
      },
    );
  }

  test('duplicate creation does not dispatch another folder write', () async {
    host.folderStarted = Completer<void>();
    host.folderGate = Completer<void>();
    final creating = controller.createProject(
      'New project',
      '/new',
      color: '#112233',
      icon: 'folder',
      canDispatch: () => true,
    );
    await host.folderStarted!.future;
    await expectLater(
      controller.createProject(
        'Another project',
        '/another',
        color: '#112233',
        icon: 'folder',
        canDispatch: () => true,
      ),
      throwsStateError,
    );
    expect(
      host.calls.where((call) => call.$2.startsWith('files/mkdir')),
      hasLength(1),
    );
    host.folderGate!.complete();
    await creating;
    expect(controller.current!.creatingProject, isFalse);
  });

  test(
    'profile switch after mkdir does not register in either profile',
    () async {
      final original = controller.current!;
      host.folderStarted = Completer<void>();
      host.folderGate = Completer<void>();
      final creating = controller.createProject(
        'New project',
        '/new',
        color: '#112233',
        icon: 'folder',
        canDispatch: () => true,
      );
      final failure = expectLater(
        creating,
        throwsA(isA<DashboardRequestNotSentException>()),
      );
      await host.folderStarted!.future;
      await controller.navigateProfile('b');
      host.folderGate!.complete();
      await failure;
      expect(host.calls.where((call) => call.$2 == 'projects.create'), isEmpty);
      expect(original.projects, hasLength(1));
      expect(original.creatingProject, isFalse);
      expect(controller.current!.projects.single['id'], 'project-b');
    },
  );

  test(
    'registration failure settles progress and leaves confirmed projects unchanged',
    () async {
      host.failCreate = true;
      await expectLater(
        controller.createProject(
          'New project',
          '/new',
          color: '#112233',
          icon: 'folder',
          canDispatch: () => true,
        ),
        throwsStateError,
      );
      expect(
        host.calls.where((call) => call.$2.startsWith('files/mkdir')),
        hasLength(1),
      );
      expect(controller.current!.projects, hasLength(1));
      expect(controller.current!.creatingProject, isFalse);
      expect(host.calls.any((call) => call.$2.contains('delete')), isFalse);
    },
  );

  test('updates server appearance and refreshes selected metadata', () async {
    final resource = controller.current!;
    await controller.selectProject(resource.projects.single);
    await controller.openSession(ProfileSessionKey(resource.scope, 'a-chat'));

    await controller.updateProject(
      resource.scope,
      'project-a',
      name: 'Renamed',
      color: '',
      icon: 'rocket',
      canDispatch: () => true,
    );

    final call = host.calls.lastWhere((entry) => entry.$2 == 'projects.update');
    expect(call.$1, 'a');
    expect(call.$3, {
      'id': 'project-a',
      'name': 'Renamed',
      'color': '',
      'icon': 'rocket',
      'profile': 'a',
    });
    expect(resource.projects.single['name'], 'Renamed');
    expect(resource.projects.single['color'], isNull);
    expect(resource.projects.single['icon'], 'rocket');
    expect(resource.selectedProject, same(resource.projects.single));
    expect(resource.selectedSession, 'a-chat');
  });

  test(
    'late delete changes only its owner and preserves chat records',
    () async {
      final resourceA = controller.current!;
      host.history['a-chat'] = [
        {'id': 1, 'role': 'assistant', 'content': 'Keep this answer'},
      ];
      await controller.selectProject(resourceA.projects.single);
      final cachedChat = await openFixtureChat(
        controller: controller,
        key: ProfileSessionKey(resourceA.scope, 'a-chat'),
        title: 'A chat',
        select: false,
      );
      await cachedChat.composer.editText('Keep this draft');

      host.deleteStarted = Completer<void>();
      host.deleteGate = Completer<void>();

      final deleting = controller.deleteProject(
        resourceA.scope,
        'project-a',
        canDispatch: () => true,
      );
      await host.deleteStarted!.future;
      await controller.openSession(
        ProfileSessionKey(resourceA.scope, 'a-chat'),
      );
      await controller.navigateProfile('b');
      final resourceB = controller.current!;
      await controller.selectProject(resourceB.projects.single);

      host.deleteGate!.complete();
      await deleting;

      expect(controller.current, same(resourceB));
      expect(resourceB.selectedProject?['id'], 'project-b');
      expect(resourceB.projects.single['id'], 'project-b');
      expect(resourceA.projects, isEmpty);
      expect(resourceA.selectedProject, isNull);
      expect(resourceA.selectedSession, 'a-chat');
      expect(resourceA.sessions.single['id'], 'a-chat');
      expect(resourceA.visibleSessions.single['id'], 'a-chat');
      expect(cachedChat.projectId, isNull);
      expect(cachedChat.composer.observation.text, 'Keep this draft');
      expect(cachedChat.reading.messages.single['content'], 'Keep this answer');
    },
  );

  for (final operation in ['update', 'delete']) {
    test(
      'failed $operation acknowledgement retains project selection',
      () async {
        final resource = controller.current!;
        await controller.selectProject(resource.projects.single);
        final selected = resource.selectedProject;
        host.rejectUpdateAck = true;
        host.rejectDeleteAck = true;
        await expectLater(
          operation == 'update'
              ? controller.updateProject(
                  resource.scope,
                  'project-a',
                  name: 'Ignored',
                  canDispatch: () => true,
                )
              : controller.deleteProject(
                  resource.scope,
                  'project-a',
                  canDispatch: () => true,
                ),
          throwsA(isA<FormatException>()),
        );
        expect(resource.projects.single['id'], 'project-a');
        expect(resource.projects.single['name'], 'A project');
        expect(resource.selectedProject, same(selected));
      },
    );
  }

  test(
    'acknowledged delete finishes without a follow-up project read',
    () async {
      final resource = controller.current!;
      await controller.selectProject(resource.projects.single);
      host.failDeleteRefresh = true;
      host.calls.clear();

      await controller.deleteProject(
        resource.scope,
        'project-a',
        canDispatch: () => true,
      );

      expect(resource.projects, isEmpty);
      expect(resource.selectedProject, isNull);
      expect(resource.projectsError, isNull);
      expect(host.calls.where((call) => call.$2 == 'projects.tree'), isEmpty);
    },
  );

  group('U18 shared projects delete guard and agent sharing UI', () {
    test('parseProjectAgents and ChatBrowserData.projectAgents parse metadata', () async {
      expect(parseProjectAgents(null), isNull);
      expect(parseProjectAgents(['a', ' b ', '', 'a', 42]), ['a', 'b']);

      host.projects['a'] = [
        {
          ...host.projects['a']!.single,
          'agents': ['a', 'b'],
        },
      ];
      await controller.refresh();
      final browser = ChatBrowserData(controller);
      addTearDown(browser.dispose);
      expect(browser.projectAgents('a', 'project-a'), ['a', 'b']);
    });

    testWidgets(
      'shared project delete dialog defaults to unsharing with busy lock and error recovery',
      (tester) async {
        final browser = ChatBrowserData(controller);
        addTearDown(browser.dispose);
        final session = (await browser.projectActionsFor(
          controller.current!.scope,
          BrowserProject.fromWire(controller.current!.projects.single),
        ))!;
        addTearDown(session.dispose);

        var unshareCalls = 0;
        var failUnshare = true;
        Completer<void>? unshareGate;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => showProjectDeleteDialog(
                      context,
                      session,
                      sharedAgents: const ['a', 'b'],
                      onUnshareFromCurrentAgent: () async {
                        unshareCalls++;
                        await unshareGate?.future;
                        if (failUnshare) {
                          throw StateError('Unshare failed; retry');
                        }
                      },
                    ),
                    child: const Text('Open shared delete'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open shared delete'));
        await tester.pumpAndSettle();

        expect(find.text('Remove shared project?'), findsOneWidget);
        expect(find.textContaining('shared with b'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('project-unshare-confirm')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('project-delete-all-confirm')),
          findsOneWidget,
        );

        // Hold unshare: dialog stays open with busy progress and blocks pop/repeat.
        unshareGate = Completer<void>();
        await tester.tap(find.byKey(const ValueKey('project-unshare-confirm')));
        await tester.pump();
        expect(unshareCalls, 1);
        expect(find.bySemanticsLabel('Removing from this agent'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(find.text('Remove shared project?'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('project-unshare-confirm')));
        expect(unshareCalls, 1);

        // Fail unshare: inline error stays open without calling projects.delete.
        unshareGate.complete();
        await tester.pumpAndSettle();
        expect(find.text('Unshare failed; retry'), findsOneWidget);
        expect(host.calls.where((c) => c.$2 == 'projects.delete'), isEmpty);

        // Retry succeeds and dismisses dialog without deleting for all agents.
        failUnshare = false;
        unshareGate = null;
        await tester.tap(find.byKey(const ValueKey('project-unshare-confirm')));
        await tester.pumpAndSettle();
        expect(find.text('Remove shared project?'), findsNothing);
        expect(unshareCalls, 2);
        expect(host.calls.where((c) => c.$2 == 'projects.delete'), isEmpty);
      },
    );

    testWidgets(
      'shared project delete dialog offers explicit Delete for all agents',
      (tester) async {
        final browser = ChatBrowserData(controller);
        addTearDown(browser.dispose);
        final session = (await browser.projectActionsFor(
          controller.current!.scope,
          BrowserProject.fromWire(controller.current!.projects.single),
        ))!;
        addTearDown(session.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => showProjectDeleteDialog(
                      context,
                      session,
                      sharedAgents: const ['a', 'b'],
                      onUnshareFromCurrentAgent: () async {},
                    ),
                    child: const Text('Open shared delete'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open shared delete'));
        await tester.pumpAndSettle();

        host.deleteGate = Completer<void>();
        await tester.tap(
          find.byKey(const ValueKey('project-delete-all-confirm')),
        );
        await tester.pump();
        expect(
          find.bySemanticsLabel('Deleting project for all agents'),
          findsOneWidget,
        );
        host.deleteGate!.complete();
        await tester.pumpAndSettle();
        expect(find.text('Remove shared project?'), findsNothing);
        expect(host.calls.where((c) => c.$2 == 'projects.delete'), hasLength(1));
      },
    );

    testWidgets(
      'ProjectEditorDialog multi-select agent chips keep at least one selected and return agents',
      (tester) async {
        final browser = ChatBrowserData(controller);
        addTearDown(browser.dispose);
        final session = (await browser.projectActionsFor(
          controller.current!.scope,
          BrowserProject.fromWire(controller.current!.projects.single),
        ))!;
        addTearDown(session.dispose);

        ProjectEditorResult? dialogResult;
        List<String>? savedAgents;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () async {
                      dialogResult = await showDialog<ProjectEditorResult>(
                        context: context,
                        builder: (_) => ProjectEditorDialog.edit(
                          project: session.project!,
                          createFolders: session.createFilesBrowser,
                          availableAgents: const ['a', 'b', 'c'],
                          initialAgents: const ['a'],
                          save: (_) async {},
                          onSaveWithAgents: (draft, agents) async {
                            savedAgents = agents;
                          },
                        ),
                      );
                    },
                    child: const Text('Open editor'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open editor'));
        await tester.pumpAndSettle();

        final chipA = find.byKey(const ValueKey('project-agent-chip-a'));
        final chipB = find.byKey(const ValueKey('project-agent-chip-b'));
        await tester.ensureVisible(chipA);
        expect(tester.widget<FilterChip>(chipA).selected, isTrue);
        expect(tester.widget<FilterChip>(chipB).selected, isFalse);

        // Cannot deselect the last remaining agent.
        await tester.tap(chipA);
        await tester.pump();
        expect(tester.widget<FilterChip>(chipA).selected, isTrue);

        // Select b, then deselect a -> ['b'].
        await tester.tap(chipB);
        await tester.pump();
        expect(tester.widget<FilterChip>(chipB).selected, isTrue);
        await tester.tap(chipA);
        await tester.pump();
        expect(tester.widget<FilterChip>(chipA).selected, isFalse);

        await tester.tap(find.byKey(const ValueKey('project-edit-confirm')));
        await tester.pumpAndSettle();
        expect(savedAgents, ['b']);
        expect(dialogResult?.agents, ['b']);
      },
    );

    test(
      'createProject forwards agents, readProjectAgents inspects projects.get, and unshareProjectFromCurrentAgent detaches only current agent (U18)',
      () async {
        await controller.createProject(
          'Shared Work',
          '/shared',
          color: '#112233',
          icon: 'folder',
          agents: const ['a', 'b'],
          canDispatch: () => true,
        );
        final createCall = host.calls.lastWhere(
          (c) => c.$2 == 'projects.create',
        );
        expect(createCall.$3['agents'], ['a', 'b']);

        // Seed shared agents on project-a across profiles a and b.
        host.projects['a'] = [
          {
            ...host.projects['a']!.first,
            'agents': ['a', 'b'],
          },
        ];
        host.projects['b'] = [
          ...host.projects['b']!,
          {
            ...host.projects['a']!.first,
            'agents': ['a', 'b'],
          },
        ];

        final owner = controller.current!.scope;
        final agents = await controller.readProjectAgents(owner, 'project-a');
        expect(agents, ['a', 'b']);

        await controller.unshareProjectFromCurrentAgent(
          owner,
          'project-a',
          canDispatch: () => true,
        );
        final setCall = host.calls.lastWhere(
          (c) => c.$2 == 'projects.set_agents',
        );
        expect(setCall.$3, {'id': 'project-a', 'agents': ['b'], 'profile': 'a'});
        expect(
          controller.current!.projects.any((p) => p['id'] == 'project-a'),
          isFalse,
        );
        expect(host.projects['b']!.any((p) => p['id'] == 'project-a'), isTrue);
      },
    );

    test(
      'lookupProjectMembership distinguishes authoritative, unsupported, and transient failures (H1)',
      () async {
        final auth = await lookupProjectMembership(() async => ['a', 'b']);
        expect(auth.isAuthoritative, isTrue);
        expect(auth.isShared, isTrue);
        expect(auth.agents, ['a', 'b']);

        final single = await lookupProjectMembership(() async => ['a']);
        expect(single.isAuthoritative, isTrue);
        expect(single.isShared, isFalse);

        final omitted = await lookupProjectMembership(() async => null);
        expect(omitted.isUnsupported, isTrue);
        expect(omitted.isUnknown, isFalse);

        final unsupportedCode = await lookupProjectMembership(
          () async => throw JsonRpcError(
            'projects.get',
            'Method not found',
            code: -32601,
          ),
        );
        expect(unsupportedCode.isUnsupported, isTrue);

        final unsupportedReason = await lookupProjectMembership(
          () async => throw JsonRpcError(
            'projects.get',
            'not found',
            reason: 'method_not_found',
          ),
        );
        expect(unsupportedReason.isUnsupported, isTrue);

        final timedOut = await lookupProjectMembership(
          () async => throw TimeoutException('Request timed out'),
        );
        expect(timedOut.isUnknown, isTrue);
        expect(timedOut.error, contains('timed out'));

        final transientRpc = await lookupProjectMembership(
          () async => throw JsonRpcError(
            'projects.get',
            'Internal server error',
            code: -32000,
          ),
        );
        expect(transientRpc.isUnknown, isTrue);
        expect(transientRpc.error, isNotEmpty);
      },
    );

    testWidgets(
      'unknown membership disables global deletion and unlocks via inline retry (H1)',
      (tester) async {
        final browser = ChatBrowserData(controller);
        addTearDown(browser.dispose);
        final session = (await browser.projectActionsFor(
          controller.current!.scope,
          BrowserProject.fromWire(controller.current!.projects.single),
        ))!;
        addTearDown(session.dispose);

        var attempts = 0;
        Completer<ProjectMembershipLookup>? retryGate;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => showProjectDeleteDialog(
                      context,
                      session,
                      membershipUnknown: true,
                      membershipError:
                          'Could not verify which agents share this project before the request timed out. Retry before deleting.',
                      onVerifyMembership: () {
                        attempts++;
                        return retryGate!.future;
                      },
                      onUnshareFromCurrentAgent: () async {},
                    ),
                    child: const Text('Open unknown delete'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open unknown delete'));
        await tester.pumpAndSettle();

        expect(find.text('Delete project?'), findsOneWidget);
        expect(
          find.textContaining('Global deletion is disabled'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('project-membership-retry')),
          findsOneWidget,
        );
        final deleteBtn = find.byKey(const ValueKey('project-delete-confirm'));
        expect(tester.widget<IconButton>(deleteBtn).onPressed, isNull);
        await tester.tap(deleteBtn);
        await tester.pump();
        expect(host.calls.where((c) => c.$2 == 'projects.delete'), isEmpty);

        // Retry held: locks dismissal and shows inline busy cue.
        retryGate = Completer<ProjectMembershipLookup>();
        await tester.tap(find.byTooltip('Retry membership check'));
        await tester.pump();
        expect(attempts, 1);
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(find.text('Delete project?'), findsOneWidget);

        // First retry fails again: stays unknown with global delete disabled.
        retryGate.complete(
          const ProjectMembershipLookup.unknown('Still unreachable.'),
        );
        await tester.pumpAndSettle();
        expect(find.text('Still unreachable.'), findsOneWidget);
        expect(tester.widget<IconButton>(deleteBtn).onPressed, isNull);

        // Second retry succeeds with shared agents: transitions to shared remove dialog.
        retryGate = Completer<ProjectMembershipLookup>()
          ..complete(ProjectMembershipLookup.authoritative(const ['a', 'b']));
        await tester.tap(find.byTooltip('Retry membership check'));
        await tester.pumpAndSettle();
        expect(attempts, 2);
        expect(find.text('Remove shared project?'), findsOneWidget);
        expect(find.textContaining('shared with b'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('project-unshare-confirm')),
          findsOneWidget,
        );
        expect(host.calls.where((c) => c.$2 == 'projects.delete'), isEmpty);
      },
    );

    testWidgets(
      'confirming unshared delete re-verifies membership and rejects global delete when newly shared (H1)',
      (tester) async {
        final browser = ChatBrowserData(controller);
        addTearDown(browser.dispose);
        final session = (await browser.projectActionsFor(
          controller.current!.scope,
          BrowserProject.fromWire(controller.current!.projects.single),
        ))!;
        addTearDown(session.dispose);

        var verifyCalls = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => showProjectDeleteDialog(
                      context,
                      session,
                      sharedAgents: const ['a'],
                      onVerifyMembership: () async {
                        verifyCalls++;
                        return ProjectMembershipLookup.authoritative(
                          const ['a', 'b'],
                        );
                      },
                      onUnshareFromCurrentAgent: () async {},
                    ),
                    child: const Text('Open stale unshared delete'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open stale unshared delete'));
        await tester.pumpAndSettle();
        expect(find.text('Delete project?'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('project-delete-confirm')));
        await tester.pumpAndSettle();

        expect(verifyCalls, 1);
        expect(host.calls.where((c) => c.$2 == 'projects.delete'), isEmpty);
        expect(find.text('Remove shared project?'), findsOneWidget);
        expect(
          find.textContaining('now shared with b'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('project-unshare-confirm')),
          findsOneWidget,
        );
      },
    );
  });
}

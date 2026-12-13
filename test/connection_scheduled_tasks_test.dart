import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/screens/administration/admin_scheduled_task_detail_page.dart';
import 'package:wing/core/screens/administration/admin_scheduled_task_editor_page.dart';
import 'package:wing/core/screens/administration/connection_scheduled_tasks_page.dart';
import 'package:wing/core/screens/administration/scheduled_task_widgets.dart';
import 'package:wing/core/services/administration_repository.dart';
import 'package:wing/core/services/connection_scheduled_tasks_session.dart';
import 'package:wing/core/services/scheduled_tasks_controller.dart';
import 'package:wing/core/theme/profile_workspace_theme.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_error.dart';
import 'package:wing/core/widgets/studio_loading.dart';

import 'support/administration_fixture.dart';
import 'support/scheduled_tasks_fixture.dart';

class _MultiProfileTasksFixture {
  _MultiProfileTasksFixture({String serverId = 'Studio Server'})
    : admin = AdministrationFixture(serverId) {
    profiles = [
      {'name': 'default', 'display_name': 'Home', 'is_default': true},
      {'name': 'personal', 'display_name': 'Personal'},
      {'name': 'work', 'display_name': 'Work'},
    ];
    jobsByProfile['default'] = {
      'home-daily':
          taskJson(
              id: 'home-daily',
              name: 'Home status check',
              state: 'scheduled',
              profile: 'default',
            )
            ..['schedule_display'] = 'Daily at 08:00'
            ..['next_run_at'] = '2026-09-18T08:00:00Z',
      'home-done':
          taskJson(
              id: 'home-done',
              name: 'One-off migration',
              state: 'completed',
              profile: 'default',
            )
            ..['enabled'] = false
            ..['schedule_display'] = 'Once on Sep 15',
    };
    jobsByProfile['personal'] = {
      'personal-alert':
          taskJson(
              id: 'personal-alert',
              name: 'Sync notes',
              state: 'scheduled',
              profile: 'personal',
            )
            ..['last_error'] = 'Destination needs configuration.'
            ..['schedule_display'] = 'Every hour',
      'personal-paused': taskJson(
        id: 'personal-paused',
        name: 'Weekend digest',
        state: 'paused',
        profile: 'personal',
      )..['schedule_display'] = 'Sundays at 10:00',
    };
    jobsByProfile['work'] = {
      'work-running': taskJson(
        id: 'work-running',
        name: 'Build watcher',
        state: 'running',
        profile: 'work',
      )..['schedule_display'] = 'Every 15 minutes',
      'work-sched':
          taskJson(
              id: 'work-sched',
              name: 'Standup prep',
              state: 'scheduled',
              profile: 'work',
            )
            ..['schedule_display'] = 'Weekdays at 09:00'
            ..['next_run_at'] = '2026-09-18T09:00:00Z',
    };

    admin.override = _send;
    admin.rpcOverride = (method, params) async {
      if (method == 'groups.list') {
        return {'rooms': const <Map<String, dynamic>>[], 'next_offset': null};
      }
      throw StateError('Unexpected RPC $method');
    };
  }

  final AdministrationFixture admin;
  late List<Map<String, dynamic>> profiles;
  final Map<String, Map<String, Map<String, dynamic>>> jobsByProfile = {};
  final Set<String> failingProfiles = {};
  bool failDiscovery = false;
  Completer<void>? listGate;
  int createdCount = 0;

  Future<Map<String, dynamic>> _send(
    String method,
    String path,
    Map<String, String> query,
    Map<String, dynamic>? body,
  ) async {
    if (path == 'profiles') {
      if (failDiscovery) throw StateError('Discovery offline');
      return {
        'profiles': profiles.map((p) => {...p}).toList(),
      };
    }
    if (path == 'profiles/active') {
      if (failDiscovery) throw StateError('Discovery offline');
      return {'current': 'default', 'active': 'default'};
    }
    final profile = query['profile'] ?? body?['profile'] as String? ?? '';
    if (path == 'cron/jobs' && method == 'GET') {
      if (listGate != null) await listGate!.future;
      if (failingProfiles.contains(profile)) {
        throw const AdministrationFailure(
          'Could not load tasks for this profile.',
        );
      }
      final jobs = jobsByProfile[profile] ?? const {};
      return {
        'data': jobs.values.map((j) => {...j}).toList(),
      };
    }
    if (path == 'cron/jobs' && method == 'POST') {
      createdCount++;
      final id = 'created-$createdCount';
      final created = taskJson(
        id: id,
        name: (body?['name'] as String?) ?? 'Created task',
        profile: profile,
      )..addAll(body ?? const {});
      created['profile'] = profile;
      created['profile_name'] = profile;
      created['schedule'] = {'kind': 'cron', 'expr': '0 9 * * *'};
      created['schedule_display'] = 'Daily at 09:00';
      jobsByProfile.putIfAbsent(profile, () => {})[id] = created;
      return {...created};
    }
    if (path == 'cron/delivery-targets') {
      return {
        'targets': [
          {'id': 'local', 'name': 'Local (save only)', 'home_target_set': true},
        ],
      };
    }
    if (path == 'cron/blueprints') {
      return {'blueprints': const <Map<String, dynamic>>[]};
    }
    if (path == 'model/options') {
      return {'providers': const <Map<String, dynamic>>[]};
    }
    if (path.endsWith('/runs')) {
      return {
        'runs': [
          {
            'id': 'run-$profile-1',
            'source': 'cron',
            'title': 'Run for $profile',
            'started_at': 1789606800,
            'is_active': false,
          },
        ],
        'limit': int.tryParse(query['limit'] ?? '20') ?? 20,
      };
    }
    throw StateError('Unexpected request $method $path ($query)');
  }
}

class _CountingLeaseController extends ScheduledTasksController {
  _CountingLeaseController(super.repository, super.preferences, this.onRelease);
  final VoidCallback onRelease;
  int releaseCount = 0;

  @override
  void release() {
    releaseCount++;
    onRelease();
    super.release();
  }
}

void main() {
  late SharedPreferences prefs;
  late _MultiProfileTasksFixture fixture;
  var fixtureSeq = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    fixture = _MultiProfileTasksFixture(
      serverId: 'Studio Server ${++fixtureSeq}',
    );
  });

  Future<void> pumpApp(
    WidgetTester tester,
    Widget home, {
    Brightness brightness = Brightness.light,
    double width = 390,
    double height = 900,
    double scale = 1.0,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: profileWorkspaceTheme(
          wingTheme(brightness),
          accent: WorkspaceAccent.teal,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: home,
      ),
    );
    await tester.pumpAndSettle();
  }

  group('ConnectionScheduledTasksSession', () {
    test(
      'aggregates profiles, groups in priority order, filters and searches',
      () async {
        final session = ConnectionScheduledTasksSession(
          server: fixture.admin.server,
          preferences: prefs,
        );
        addTearDown(session.dispose);

        await session.refresh();

        expect(session.error, isNull);
        expect(session.profileErrors, isEmpty);
        expect(session.profiles.map((p) => p.name), [
          'default',
          'personal',
          'work',
        ]);
        expect(session.entries, hasLength(6));
        expect(session.needsAttentionCount, 1);

        final groups = session.groupedEntries();
        expect(groups.map((g) => g.label), [
          'Needs attention',
          'Running',
          'Scheduled',
          'Paused',
          'Finished',
        ]);
        expect(
          groups[0].entries.map((e) => e.task.title),
          ['Sync notes'],
        );
        expect(
          groups[1].entries.map((e) => e.task.title),
          ['Build watcher'],
        );
        expect(
          groups[2].entries.map((e) => e.task.title),
          ['Home status check', 'Standup prep'],
        );
        expect(
          groups[3].entries.map((e) => e.task.title),
          ['Weekend digest'],
        );
        expect(
          groups[4].entries.map((e) => e.task.title),
          ['One-off migration'],
        );

        // Single-profile filter
        session.selectProfile('work');
        final workGroups = session.groupedEntries();
        expect(workGroups.map((g) => g.label), ['Running', 'Scheduled']);
        expect(
          workGroups.expand((g) => g.entries).map((e) => e.profileName).toSet(),
          {'work'},
        );

        // Search across all profiles
        session.selectProfile(null);
        session.setSearchQuery('migration');
        final searchGroups = session.groupedEntries();
        expect(searchGroups, hasLength(1));
        expect(searchGroups.single.label, 'Finished');
        expect(searchGroups.single.entries.single.task.title, 'One-off migration');

        // Clear filters
        session.clearFilters();
        expect(session.selectedProfile, isNull);
        expect(session.searchQuery, isEmpty);
        expect(session.groupedEntries(), hasLength(5));
      },
    );

    test(
      'retains healthy profiles on partial failure and recovers on retry',
      () async {
        fixture.failingProfiles.add('work');
        final session = ConnectionScheduledTasksSession(
          server: fixture.admin.server,
          preferences: prefs,
        );
        addTearDown(session.dispose);

        await session.refresh();

        expect(session.error, isNull);
        expect(session.profileErrors.keys, {'work'});
        expect(
          session.entries.map((e) => e.profileName).toSet(),
          {'default', 'personal'},
        );

        // Recover failed profile
        fixture.failingProfiles.remove('work');
        await session.refresh();

        expect(session.profileErrors, isEmpty);
        expect(
          session.entries.map((e) => e.profileName).toSet(),
          {'default', 'personal', 'work'},
        );

        // Subsequent failure of one profile keeps already-loaded tasks intact
        fixture.failingProfiles.add('personal');
        await session.refresh();

        expect(session.profileErrors.keys, {'personal'});
        expect(session.entries, hasLength(6));
      },
    );

    test(
      'acquires one controller per profile and releases every lease on dispose',
      () async {
        final acquired = <String, int>{};
        final released = <String, int>{};

        final session = ConnectionScheduledTasksSession(
          server: fixture.admin.server,
          preferences: prefs,
          acquireController: (profile) {
            acquired[profile.name] = (acquired[profile.name] ?? 0) + 1;
            final base = ScheduledTasksController.acquire(profile, prefs);
            // Release the registry lease via a counting wrapper that delegates.
            base.release();
            final tracked = _CountingLeaseController(
              base.repository,
              prefs,
              () {
                released[profile.name] = (released[profile.name] ?? 0) + 1;
              },
            );
            return tracked;
          },
        );

        await session.refresh();
        await session.refresh();

        // Never creates duplicate controllers across repeated refreshes.
        expect(acquired, {'default': 1, 'personal': 1, 'work': 1});
        expect(released, isEmpty);

        session.dispose();

        expect(released, {'default': 1, 'personal': 1, 'work': 1});
      },
    );

    test(
      'reuses shared ScheduledTasksController registry without duplicating instances',
      () async {
        final external = ScheduledTasksController.acquire(
          fixture.admin.server.profile('work'),
          prefs,
        );
        addTearDown(external.release);

        final session = ConnectionScheduledTasksSession(
          server: fixture.admin.server,
          preferences: prefs,
        );
        addTearDown(session.dispose);

        await session.refresh();

        expect(identical(session.controllerFor('work'), external), isTrue);
      },
    );

    test(
      'surfaces discovery error without breaking recovery and handles early dispose',
      () async {
        fixture.failDiscovery = true;
        final session = ConnectionScheduledTasksSession(
          server: fixture.admin.server,
          preferences: prefs,
        );
        addTearDown(session.dispose);

        await session.refresh();
        expect(session.error, isNotNull);
        expect(session.profiles, isEmpty);

        fixture.failDiscovery = false;
        await session.refresh();
        expect(session.error, isNull);
        expect(session.profiles, hasLength(3));
        expect(session.entries, hasLength(6));

        // Early dispose during in-flight discovery never acquires leaked leases.
        final gate = Completer<List<HermesProfile>>();
        var acquiredCount = 0;
        final early = ConnectionScheduledTasksSession(
          server: fixture.admin.server,
          preferences: prefs,
          discoverProfiles: () => gate.future,
          acquireController: (profile) {
            acquiredCount++;
            return ScheduledTasksController.acquire(profile, prefs);
          },
        );
        final pending = early.refresh();
        early.dispose();
        gate.complete(const [HermesProfile(name: 'default', isDefault: true)]);
        await pending;
        expect(acquiredCount, 0);
      },
    );
  });

  group('ConnectionScheduledTasksPage', () {
    testWidgets(
      'shows grouped routines, agent chips, trailing badges, search and filters',
      (tester) async {
        var menuOpened = false;
        await pumpApp(
          tester,
          ConnectionScheduledTasksPage(
            createSession: () => ConnectionScheduledTasksSession(
              server: fixture.admin.server,
              preferences: prefs,
            ),
            onOpenMenu: () => menuOpened = true,
            onOpenSession: (_) async {},
          ),
        );

        expect(find.text('Routines'), findsOneWidget);
        expect(find.text('Needs attention'), findsOneWidget);
        expect(find.text('Running'), findsOneWidget);
        expect(find.text('Scheduled'), findsOneWidget);
        expect(find.text('Paused'), findsOneWidget);
        expect(find.text('Finished'), findsOneWidget);

        // Trailing 20dp agent badges appear when All agents is selected.
        expect(
          find.byKey(const ValueKey('routine-badge-default-home-daily')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('routine-badge-work-work-running')),
          findsOneWidget,
        );

        // Menu button works
        await tester.tap(find.byTooltip('Open navigation menu'));
        expect(menuOpened, isTrue);

        // Filter to a single agent ("Work")
        final workChip = find.byKey(const ValueKey('routines-filter-work'));
        await tester.ensureVisible(workChip);
        await tester.pumpAndSettle();
        await tester.tap(workChip);
        await tester.pumpAndSettle();
        expect(tester.widget<ChoiceChip>(workChip).side?.width, 2);
        expect(
          tester
              .widget<ChoiceChip>(
                find.byKey(const ValueKey('routines-filter-all')),
              )
              .side
              ?.width,
          1,
        );

        expect(find.text('Build watcher'), findsOneWidget);
        expect(find.text('Standup prep'), findsOneWidget);
        expect(find.text('Home status check'), findsNothing);
        expect(find.text('Sync notes'), findsNothing);
        // Trailing agent badge is hidden when a single agent is selected.
        expect(
          find.byKey(const ValueKey('routine-badge-work-work-running')),
          findsNothing,
        );

        // Return to All agents
        final allChip = find.byKey(const ValueKey('routines-filter-all'));
        await tester.ensureVisible(allChip);
        await tester.pumpAndSettle();
        await tester.tap(allChip);
        await tester.pumpAndSettle();
        expect(find.text('Home status check'), findsOneWidget);

        // Search filtering + empty state + Clear filters
        await tester.enterText(find.byType(TextField), 'no-such-routine');
        await tester.pumpAndSettle();
        expect(find.text('No matching routines'), findsOneWidget);

        await tester.tap(find.text('Clear filters'));
        await tester.pumpAndSettle();
        expect(find.text('Home status check'), findsOneWidget);
      },
    );

    testWidgets(
      'partial profile failure keeps healthy routines usable and icon-only Retry recovers',
      (tester) async {
        fixture.failingProfiles.add('work');
        await pumpApp(
          tester,
          ConnectionScheduledTasksPage(
            createSession: () => ConnectionScheduledTasksSession(
              server: fixture.admin.server,
              preferences: prefs,
            ),
            onOpenSession: (_) async {},
          ),
        );

        expect(find.byType(StudioRetryNotice), findsOneWidget);
        expect(find.textContaining('Work'), findsWidgets);
        expect(find.text('Home status check'), findsOneWidget);
        expect(find.text('Sync notes'), findsOneWidget);
        expect(find.byTooltip('Retry'), findsOneWidget);

        fixture.failingProfiles.remove('work');
        await tester.tap(find.byTooltip('Retry'));
        await tester.pumpAndSettle();

        expect(find.byType(StudioRetryNotice), findsNothing);
        expect(find.text('Build watcher'), findsOneWidget);
      },
    );

    testWidgets(
      'explicit Refresh pulses shared header Wing over retained routines',
      (tester) async {
        await pumpApp(
          tester,
          ConnectionScheduledTasksPage(
            createSession: () => ConnectionScheduledTasksSession(
              server: fixture.admin.server,
              preferences: prefs,
            ),
            onOpenSession: (_) async {},
          ),
        );

        expect(find.text('Home status check'), findsOneWidget);
        expect(find.byType(StudioLoading), findsNothing);

        fixture.listGate = Completer<void>();
        await tester.tap(find.byTooltip('Refresh routines'));
        await tester.pump();
        await tester.pump();

        // Shared header Wing is active while routines remain visible.
        expect(find.byType(StudioLoading), findsOneWidget);
        expect(find.text('Home status check'), findsOneWidget);
        expect(
          tester
              .widget<IconButton>(
                find.byWidgetPredicate(
                  (w) => w is IconButton && w.tooltip == 'Refresh routines',
                ),
              )
              .onPressed,
          isNull,
        );

        fixture.listGate!.complete();
        fixture.listGate = null;
        await tester.pumpAndSettle();

        expect(find.byType(StudioLoading), findsNothing);
      },
    );

    testWidgets(
      'tapping a row opens AdminScheduledTaskDetailPage bound to that exact profile',
      (tester) async {
        ProfileSessionKey? opened;
        await pumpApp(
          tester,
          ConnectionScheduledTasksPage(
            createSession: () => ConnectionScheduledTasksSession(
              server: fixture.admin.server,
              preferences: prefs,
            ),
            onOpenSession: (key) async => opened = key,
          ),
        );

        await tester.tap(find.text('Standup prep'));
        await tester.pumpAndSettle();

        expect(find.byType(AdminTaskRoute), findsOneWidget);
        expect(find.byType(AdminScheduledTaskDetailPage), findsOneWidget);
        expect(find.textContaining('work'), findsWidgets);

        final runsRequests = fixture.admin.requests
            .where((r) => r.$2 == 'cron/jobs/work-sched/runs')
            .toList();
        expect(runsRequests, isNotEmpty);
        expect(runsRequests.last.$3['profile'], 'work');

        await tester.scrollUntilVisible(
          find.text('Run for work'),
          250,
          scrollable: find
              .descendant(
                of: find.byKey(const ValueKey('task-detail-scroll')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.tap(find.text('Run for work'));
        await tester.pumpAndSettle();

        expect(opened, isNotNull);
        expect(opened!.workspace.profileName, 'work');
        expect(opened!.sessionId, 'run-work-1');
      },
    );

    testWidgets(
      'FAB opens agent picker in All agents mode and opens direct editor when filtered',
      (tester) async {
        await pumpApp(
          tester,
          ConnectionScheduledTasksPage(
            createSession: () => ConnectionScheduledTasksSession(
              server: fixture.admin.server,
              preferences: prefs,
            ),
            onOpenSession: (_) async {},
          ),
        );

        // In All agents mode with multiple profiles, FAB opens agent picker.
        await tester.tap(find.byTooltip('New routine'));
        await tester.pumpAndSettle();

        expect(find.text('Choose agent'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('routines-create-agent-work')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AdminScheduledTaskEditorPage), findsOneWidget);
        expect(find.textContaining('work'), findsWidgets);

        // Collapsible Advanced section starts collapsed for new routine!
        expect(
          find.byKey(const ValueKey('task-editor-advanced')),
          findsOneWidget,
        );
        expect(
          find.widgetWithText(TextFormField, 'Schedule timezone'),
          findsNothing,
        );

        // Expanding Advanced reveals policy fields.
        final advancedTile = find.byKey(const ValueKey('task-editor-advanced'));
        await tester.scrollUntilVisible(
          advancedTile,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Advanced'));
        await tester.pumpAndSettle();
        expect(
          find.widgetWithText(TextFormField, 'Schedule timezone'),
          findsOneWidget,
        );

        // Cancel editor back to Routines.
        await tester.tap(find.byTooltip('Cancel'));
        await tester.pumpAndSettle();

        // Filter to Personal -> FAB opens editor directly for Personal.
        final personalChip = find.byKey(
          const ValueKey('routines-filter-personal'),
        );
        await tester.ensureVisible(personalChip);
        await tester.pumpAndSettle();
        await tester.tap(personalChip);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('New routine'));
        await tester.pumpAndSettle();

        expect(find.text('Choose agent'), findsNothing);
        expect(find.byType(AdminScheduledTaskEditorPage), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Instructions'),
          'Check personal inbox.',
        );
        await tester.tap(find.byTooltip('Create task'));
        await tester.pumpAndSettle();

        final createReq = fixture.admin.requests.singleWhere(
          (r) => r.$1 == 'POST' && r.$2 == 'cron/jobs',
        );
        expect(createReq.$3['profile'], 'personal');
      },
    );

    testWidgets(
      'initialProfile pre-selects agent and pushed route shows Back',
      (tester) async {
        await pumpApp(
          tester,
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => ConnectionScheduledTasksPage(
                      createSession: () => ConnectionScheduledTasksSession(
                        server: fixture.admin.server,
                        preferences: prefs,
                        initialProfile: 'work',
                      ),
                      onOpenSession: (_) async {},
                    ),
                  ),
                ),
                child: const Text('Open routines'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open routines'));
        await tester.pumpAndSettle();

        expect(find.byTooltip('Back'), findsOneWidget);
        expect(find.text('Build watcher'), findsOneWidget);
        expect(find.text('Home status check'), findsNothing);
      },
    );

    for (final brightness in Brightness.values) {
      for (final scale in [1.0, 2.0]) {
        testWidgets(
          'renders cleanly in ${brightness.name} at ${scale}x with partial failure',
          (tester) async {
            fixture.failingProfiles.add('work');
            await pumpApp(
              tester,
              ConnectionScheduledTasksPage(
                createSession: () => ConnectionScheduledTasksSession(
                  server: fixture.admin.server,
                  preferences: prefs,
                ),
                onOpenMenu: () {},
                onOpenSession: (_) async {},
              ),
              brightness: brightness,
              width: scale == 2.0 ? 320 : 390,
              scale: scale,
            );

            expect(find.text('Routines'), findsOneWidget);
            expect(find.byTooltip('Refresh routines'), findsOneWidget);
            expect(find.byTooltip('New routine'), findsOneWidget);
            expect(find.byTooltip('Retry'), findsOneWidget);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });
}

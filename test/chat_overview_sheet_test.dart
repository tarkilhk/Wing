import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/profile_overview_summary.dart';
import 'package:wing/core/screens/administration/admin_profile_overview.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_overview_session.dart';
import 'package:wing/core/services/scheduled_tasks_controller.dart';
import 'package:wing/core/theme/profile_workspace_theme.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/chat_overview_sheet.dart';
import 'package:wing/core/widgets/compact_switch.dart';

import 'support/administration_design_fixture.dart';
import 'support/administration_fixture.dart';
import 'support/scheduled_tasks_fixture.dart';

void main() {
  late SharedPreferences preferences;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });

  group('AdminProfileOverview operational attention and quick routes', () {
    testWidgets(
      'surfaces operational attention banner from existing observations and routes to owning destinations',
      (tester) async {
        final fixture = AdministrationDesignFixture();
        fixture.jobs.add(
          taskJson(id: 'watch', name: 'Release watch')
            ..['last_error'] = 'Missing home channel',
        );
        final session = ProfileOverviewSession(
          fixture.server.profile('personal'),
          preferences,
          refreshWorkspace: () async {},
          now: () => DateTime.utc(2026, 10, 4),
        );
        addTearDown(session.dispose);

        final opened = <ProfileOverviewDestination>[];
        unawaited(session.load());

        await tester.pumpWidget(
          MaterialApp(
            theme: profileWorkspaceTheme(wingTheme(Brightness.dark)),
            home: Scaffold(
              body: AdminProfileOverview(
                metadata: null,
                session: session,
                selector: const Text('Personal profile'),
                search: const Text('Search settings'),
                destinations: {
                  for (final dest in ProfileOverviewDestination.values)
                    dest: () {
                      opened.add(dest);
                    },
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final requestsAfterLoad = fixture.requests.length;
        final summary = session.summary;
        expect(
          () => summary.operationalAttention.clear(),
          throwsUnsupportedError,
        );
        expect(summary.operationalAttention.map((item) => item.destination), [
          ProfileOverviewDestination.scheduledTasks,
          ProfileOverviewDestination.access,
          ProfileOverviewDestination.skills,
        ]);
        // Deriving operational attention performs zero additional requests.
        expect(fixture.requests.length, requestsAfterLoad);

        expect(
          find.byKey(const ValueKey('operational-attention-banner')),
          findsOneWidget,
        );
        expect(find.text('Routine needs attention'), findsOneWidget);
        expect(find.text('Expired provider sign-in'), findsOneWidget);
        expect(find.text('Tool requires setup'), findsOneWidget);
        // Active & upcoming stays hidden when optional callbacks are omitted.
        expect(find.text('Active & upcoming'), findsNothing);
        expect(
          find.byKey(const ValueKey('Models and reasoning')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('operational-attention-scheduledTasks')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('operational-attention-access')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('operational-attention-skills')),
        );
        await tester.pumpAndSettle();

        expect(opened, [
          ProfileOverviewDestination.scheduledTasks,
          ProfileOverviewDestination.access,
          ProfileOverviewDestination.skills,
        ]);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'renders optional Active & upcoming group and preserves existing cards',
      (tester) async {
        final fixture = AdministrationFixture('Operational overview');
        fixture.override = (_, path, _, _) async => switch (path) {
          'cron/jobs' => {
            'data': [
              taskJson(id: 'morning', name: 'Morning brief')
                ..['next_run_at'] = '2026-10-05T09:00:00Z',
              taskJson(id: 'paused', name: 'Paused check', state: 'paused'),
            ],
          },
          'providers/oauth' => {'providers': []},
          'mcp/servers' => {'servers': []},
          'model/info' => {'provider': 'anthropic', 'model': 'claude-sonnet'},
          'config' => {
            'agent': {'reasoning_effort': 'medium'},
            'memory': {'memory_enabled': true, 'memory_char_limit': 2000},
            'approvals': {'mode': 'smart'},
            'compression': {'enabled': true},
          },
          _ => {'data': []},
        };
        final session = ProfileOverviewSession(
          fixture.server.profile('personal'),
          preferences,
          refreshWorkspace: () async {},
          now: () => DateTime.utc(2026, 10, 4),
        );
        addTearDown(session.dispose);

        var botChatOpened = 0;
        var routinesOpened = 0;
        var libraryOpened = 0;
        unawaited(session.load());

        await tester.pumpWidget(
          MaterialApp(
            theme: profileWorkspaceTheme(wingTheme(Brightness.light)),
            home: Scaffold(
              body: AdminProfileOverview(
                metadata: null,
                session: session,
                selector: const Text('Personal profile'),
                search: const Text('Search settings'),
                destinations: const {},
                onOpenBotChat: () => botChatOpened++,
                onOpenRoutines: () => routinesOpened++,
                onOpenLibrary: () => libraryOpened++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Healthy observations show no operational attention banner.
        expect(
          find.byKey(const ValueKey('operational-attention-banner')),
          findsNothing,
        );
        expect(find.text('Active & upcoming'), findsOneWidget);
        expect(find.text('Open Bot Chat'), findsOneWidget);
        expect(find.text('Routines'), findsOneWidget);
        expect(find.textContaining('1 active'), findsOneWidget);
        expect(find.text('Recent outputs'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('Models and reasoning')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('overview-open-bot-chat')));
        await tester.tap(find.byKey(const ValueKey('overview-open-routines')));
        await tester.tap(find.byKey(const ValueKey('overview-open-library')));
        await tester.pumpAndSettle();

        expect(botChatOpened, 1);
        expect(routinesOpened, 1);
        expect(libraryOpened, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ChatOverviewSheet', () {
    ChatOverviewSnapshot sampleSnapshot({
      bool isDefaultProfile = false,
      List<ChatOverviewNeed> needs = const [],
      int? chatItemsCount = 3,
    }) => ChatOverviewSnapshot(
      agentName: 'Research Bot',
      profileName: isDefaultProfile ? 'default' : 'personal',
      isDefaultProfile: isDefaultProfile,
      connectionLabel: 'Home server',
      modelLabel: 'claude-sonnet-4-5',
      contextSummary: '38% context',
      needs: needs,
      chatItemsCount: chatItemsCount,
    );

    testWidgets(
      'renders Needs you, quick actions, Bot overview button and pops cleanly on tap',
      (tester) async {
        var reviewCalls = 0;
        var chatItemsCalls = 0;
        var screenCalls = 0;
        var routinesCalls = 0;
        var botOverviewCalls = 0;

        Future<void> openSheet({
          List<ChatOverviewNeed> needs = const [],
          VoidCallback? onOpenScreen,
        }) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(Brightness.dark),
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () => showChatOverviewSheet(
                        context,
                        snapshot: sampleSnapshot(needs: needs),
                        onReviewNeed: () => reviewCalls++,
                        onOpenChatItems: () => chatItemsCalls++,
                        onOpenRoutines: () => routinesCalls++,
                        onOpenBotOverview: () => botOverviewCalls++,
                        onOpenScreen: onOpenScreen,
                      ),
                      child: const Text('Open overview'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Open overview'));
          await tester.pumpAndSettle();
        }

        // Without needs or View screen.
        await openSheet();
        expect(find.text('Research Bot'), findsOneWidget);
        expect(
          find.text('claude-sonnet-4-5 · 38% context · Home server'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('chat-overview-needs-card')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('chat-overview-view-screen')),
          findsNothing,
        );
        expect(find.text('3 items in this chat'), findsOneWidget);

        // Verify 48dp icon-only header actions.
        expect(
          tester.getSize(find.byTooltip('Bot overview')).height,
          greaterThanOrEqualTo(48),
        );
        expect(
          tester.getSize(find.byTooltip('Close')).height,
          greaterThanOrEqualTo(48),
        );

        await tester.tap(find.byTooltip('Bot overview'));
        await tester.pumpAndSettle();
        expect(botOverviewCalls, 1);
        expect(find.byType(ChatOverviewSheet), findsNothing);

        // With needs and View screen.
        await openSheet(
          needs: const [
            ChatOverviewNeed(
              title: 'Approve shell command',
              detail: 'git status --short',
              kind: 'approval',
            ),
            ChatOverviewNeed(
              title: 'Clarification needed',
              detail: 'Which environment should I target?',
              kind: 'question',
            ),
          ],
          onOpenScreen: () => screenCalls++,
        );
        expect(find.text('Needs you'), findsOneWidget);
        expect(find.text('Approve shell command'), findsOneWidget);
        expect(find.text('git status --short'), findsOneWidget);
        expect(find.text('Clarification needed'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('chat-overview-view-screen')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('chat-overview-need-0')));
        await tester.pumpAndSettle();
        expect(reviewCalls, 1);
        expect(find.byType(ChatOverviewSheet), findsNothing);

        // Tap Chat items.
        await tester.tap(find.text('Open overview'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('chat-overview-chat-items')),
        );
        await tester.pumpAndSettle();
        expect(chatItemsCalls, 1);
        expect(find.byType(ChatOverviewSheet), findsNothing);

        // Tap View screen.
        await tester.tap(find.text('Open overview'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('chat-overview-view-screen')),
        );
        await tester.pumpAndSettle();
        expect(screenCalls, 1);
        expect(find.byType(ChatOverviewSheet), findsNothing);

        // Tap Routines.
        await tester.tap(find.text('Open overview'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('chat-overview-routines')));
        await tester.pumpAndSettle();
        expect(routinesCalls, 1);
        expect(find.byType(ChatOverviewSheet), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'renders optional Files quick action with custom subtitle and keeps sheet open when returning from Files',
      (tester) async {
        var filesCalls = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => showChatOverviewSheet(
                      context,
                      snapshot: sampleSnapshot(),
                      onOpenFiles: () {
                        filesCalls++;
                        unawaited(
                          Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => const Scaffold(
                                body: Center(child: Text('Files route')),
                              ),
                            ),
                          ),
                        );
                      },
                      filesSubtitle: '/srv/project',
                    ),
                    child: const Text('Open files overview'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open files overview'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('chat-overview-files')),
          findsOneWidget,
        );
        expect(find.text('Files'), findsOneWidget);
        expect(find.text('/srv/project'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('chat-overview-files')));
        await tester.pumpAndSettle();
        expect(filesCalls, 1);
        expect(find.text('Files route'), findsOneWidget);

        // Returning from Files leaves the chat overview sheet still open.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Files route'), findsNothing);
        expect(find.byType(ChatOverviewSheet), findsOneWidget);
        expect(
          find.byKey(const ValueKey('chat-overview-files')),
          findsOneWidget,
        );

        // Next Back closes the chat overview sheet back to the underlying screen.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(ChatOverviewSheet), findsNothing);
        expect(find.text('Open files overview'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'lists up to 4 routines, shows held pending toggle feedback, recovers from server refusal and releases lease on close',
      (tester) async {
        final fixture = ScheduledTasksFixture(serverId: 'Overview routines');
        fixture.jobs['extra-1'] = taskJson(id: 'extra-1', name: 'Nightly index')
          ..['schedule_display'] = 'Daily at 02:00';
        fixture.jobs['extra-2'] = taskJson(
          id: 'extra-2',
          name: 'Monthly archive',
          state: 'paused',
        )..['schedule_display'] = 'First of month';

        ScheduledTasksController? leasedController;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => showChatOverviewSheet(
                      context,
                      snapshot: sampleSnapshot(),
                      acquireTasks: () {
                        leasedController = ScheduledTasksController.acquire(
                          fixture.profile,
                          preferences,
                        );
                        return leasedController;
                      },
                      onOpenChatItems: () {},
                      onOpenRoutines: () {},
                    ),
                    child: const Text('Open sheet'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open sheet'));
        await tester.pumpAndSettle();

        expect(find.text('Agent routines'), findsOneWidget);
        expect(find.text('Showing 4 of 5'), findsOneWidget);
        expect(find.text('Morning briefing'), findsOneWidget);
        expect(find.text('Watch the release notes'), findsOneWidget);
        expect(find.text('3 routines'), findsNothing);
        expect(find.textContaining('5 routines'), findsOneWidget);

        // Hold pause request and verify immediate pending feedback + disabled switch.
        final pauseGate = Completer<void>();
        fixture.gate = pauseGate;

        final morningSwitch = find.byKey(
          const ValueKey('chat-overview-routine-switch-morning'),
        );
        final watchSwitch = find.byKey(
          const ValueKey('chat-overview-routine-switch-watch'),
        );
        expect(tester.widget<CompactSwitch>(morningSwitch).value, isTrue);

        await tester.ensureVisible(morningSwitch);
        await tester.pumpAndSettle();
        await tester.tap(morningSwitch);
        await tester.pump();

        expect(
          find.byKey(const ValueKey('chat-overview-routine-pending-morning')),
          findsOneWidget,
        );
        expect(tester.widget<CompactSwitch>(morningSwitch).onChanged, isNull);
        // Unrelated routine remains operable while morning is busy.
        expect(tester.widget<CompactSwitch>(watchSwitch).onChanged, isNotNull);

        pauseGate.complete();
        fixture.gate = null;
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('chat-overview-routine-pending-morning')),
          findsNothing,
        );
        expect(tester.widget<CompactSwitch>(morningSwitch).value, isFalse);
        expect(
          tester.widget<CompactSwitch>(morningSwitch).onChanged,
          isNotNull,
        );

        // Server refuses resume -> inline error displayed and switch stays paused.
        fixture.mutationError = const CronHttpException(
          422,
          'cron/jobs/morning/resume',
          'Scheduler paused by policy',
        );
        await tester.tap(morningSwitch);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('chat-overview-routine-error-morning')),
          findsOneWidget,
        );
        expect(
          find.textContaining('Scheduler paused by policy'),
          findsOneWidget,
        );
        expect(tester.widget<CompactSwitch>(morningSwitch).value, isFalse);
        expect(
          tester.widget<CompactSwitch>(morningSwitch).onChanged,
          isNotNull,
        );

        // Retry resume succeeds and clears inline error.
        fixture.mutationError = null;
        await tester.tap(morningSwitch);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('chat-overview-routine-error-morning')),
          findsNothing,
        );
        expect(tester.widget<CompactSwitch>(morningSwitch).value, isTrue);

        // Close sheet and confirm lease was released (next acquire creates a fresh controller).
        final beforeClose = leasedController!;
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.byType(ChatOverviewSheet), findsNothing);

        final afterClose = ScheduledTasksController.acquire(
          fixture.profile,
          preferences,
        );
        addTearDown(afterClose.release);
        expect(identical(beforeClose, afterClose), isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    for (final brightness in Brightness.values) {
      for (final (scale, width) in [(1.0, 390.0), (2.0, 320.0)]) {
        testWidgets(
          'renders cleanly in ${brightness.name} theme at ${scale}x (${width.toInt()}dp)',
          (tester) async {
            tester.view.physicalSize = Size(width, 844);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);

            final fixture = ScheduledTasksFixture(
              serverId: 'Theme-${brightness.name}-$scale',
            );

            await tester.pumpWidget(
              MaterialApp(
                theme: wingTheme(brightness),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: Builder(
                  builder: (context) => Scaffold(
                    body: Center(
                      child: ElevatedButton(
                        onPressed: () => showChatOverviewSheet(
                          context,
                          snapshot: sampleSnapshot(
                            isDefaultProfile: scale == 2.0,
                            needs: const [
                              ChatOverviewNeed(
                                title: 'Confirm sensitive API token entry',
                                detail:
                                    'Required before syncing repository notes',
                                kind: 'secret',
                              ),
                            ],
                          ),
                          acquireTasks: () => ScheduledTasksController.acquire(
                            fixture.profile,
                            preferences,
                          ),
                          onReviewNeed: () {},
                          onOpenChatItems: () {},
                          onOpenRoutines: () {},
                          onOpenBotOverview: () {},
                          onOpenScreen: () {},
                        ),
                        child: const Text('Open'),
                      ),
                    ),
                  ),
                ),
              ),
            );

            await tester.tap(find.text('Open'));
            await tester.pumpAndSettle();

            expect(find.text('Research Bot'), findsOneWidget);
            expect(find.text('Needs you'), findsOneWidget);
            expect(find.text('Chat items'), findsOneWidget);
            expect(find.text('View screen'), findsOneWidget);
            expect(find.text('Agent routines'), findsOneWidget);
            if (scale == 2.0) {
              expect(find.byIcon(Icons.home_outlined), findsOneWidget);
            }
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/services/scheduled_tasks_controller.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/theme/wing_window_class.dart';
import 'package:wing/core/widgets/adaptive_workspace_shell.dart';
import 'package:wing/core/widgets/app_drawer.dart';
import 'package:wing/core/widgets/chat_overview_inspector.dart';
import 'package:wing/core/widgets/chat_overview_sheet.dart';
import 'package:wing/core/widgets/compact_switch.dart';
import 'package:wing/core/widgets/selection_viewport.dart';

import 'support/scheduled_tasks_fixture.dart';

class _DraftTracker {
  int initCount = 0;
  int disposeCount = 0;
  TextEditingController? controller;
}

class _StatefulComposerDetail extends StatefulWidget {
  const _StatefulComposerDetail({required this.tracker});

  final _DraftTracker tracker;

  @override
  State<_StatefulComposerDetail> createState() =>
      _StatefulComposerDetailState();
}

class _StatefulComposerDetailState extends State<_StatefulComposerDetail> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    widget.tracker.initCount++;
    _controller = TextEditingController();
    widget.tracker.controller = _controller;
  }

  @override
  void dispose() {
    widget.tracker.disposeCount++;
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(WingSpacing.md),
        child: Column(
          children: [
            const Text('Active conversation'),
            const SizedBox(height: WingSpacing.sm),
            viewportSelection(
              TextField(
                key: const ValueKey('detail-composer-field'),
                controller: _controller,
                maxLines: null,
                decoration: const InputDecoration(hintText: 'Write a message'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

void main() {
  group('WingWindowClass & WingWindowLayout', () {
    test('classifies all 4 Material 3 / Samsung DeX breakpoints', () {
      expect(wingWindowClassForWidth(320), WingWindowClass.compact);
      expect(wingWindowClassForWidth(599.9), WingWindowClass.compact);
      expect(wingWindowClassForWidth(600), WingWindowClass.medium);
      expect(wingWindowClassForWidth(839.9), WingWindowClass.medium);
      expect(wingWindowClassForWidth(840), WingWindowClass.expanded);
      expect(wingWindowClassForWidth(1199.9), WingWindowClass.expanded);
      expect(wingWindowClassForWidth(1200), WingWindowClass.wide);
      expect(wingWindowClassForWidth(1440), WingWindowClass.wide);
    });

    test('computes layout flags and pane dimensions accurately', () {
      final compact = WingWindowLayout.fromWidth(390);
      expect(compact.isCompact, isTrue);
      expect(compact.showsRail, isFalse);
      expect(compact.isTwoPane, isFalse);
      expect(compact.supportsInspector, isFalse);
      expect(compact.railWidth, 72);
      expect(compact.masterPaneWidth, 320);
      expect(compact.inspectorPaneWidth, 320);
      expect(compact.maxReadingWidth, 840);

      final medium = WingWindowLayout.fromWidth(720);
      expect(medium.isCompact, isFalse);
      expect(medium.showsRail, isTrue);
      expect(medium.isTwoPane, isFalse);
      expect(medium.supportsInspector, isFalse);
      expect(medium.masterPaneWidth, 320);

      final expanded = WingWindowLayout.fromWidth(900);
      expect(expanded.isCompact, isFalse);
      expect(expanded.showsRail, isTrue);
      expect(expanded.isTwoPane, isTrue);
      expect(expanded.supportsInspector, isFalse);
      expect(expanded.masterPaneWidth, 320);

      final wide = WingWindowLayout.fromWidth(1440);
      expect(wide.isCompact, isFalse);
      expect(wide.showsRail, isTrue);
      expect(wide.isTwoPane, isTrue);
      expect(wide.supportsInspector, isTrue);
      expect(wide.masterPaneWidth, 340);
      expect(wide.inspectorPaneWidth, 320);
      expect(wide.maxReadingWidth, 840);
    });

    testWidgets('WingWindowLayout.of reads current MediaQuery width', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      late WingWindowLayout captured;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              captured = WingWindowLayout.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(captured.windowClass, WingWindowClass.wide);
      expect(captured.width, 1280);
    });
  });

  group('AdaptiveNavigationRail', () {
    testWidgets(
      'renders icon-only 48dp buttons, 3 divider groups, badges, and scrolls at 480dp height',
      (tester) async {
        tester.view.physicalSize = const Size(840, 480);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        AppDestination? tapped;
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: Scaffold(
              body: AdaptiveNavigationRail(
                items: AdaptiveNavigationRail.defaultItems(
                  badgedDestinations: const {AppDestination.activity},
                ),
                selected: AppDestination.chats,
                onSelected: (destination) => tapped = destination,
              ),
            ),
          ),
        );

        expect(
          tester.getSize(find.byType(AdaptiveNavigationRail)).width,
          72,
        );
        // 3 groups separated by 2 dividers.
        expect(find.byType(Divider), findsNWidgets(2));
        // Icon-only: destination text labels are tooltips, never visible Text widgets.
        expect(find.text('Chats'), findsNothing);
        expect(find.text('Recents'), findsNothing);
        expect(find.byTooltip('Chats'), findsOneWidget);
        expect(find.byTooltip('Recents'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('rail-badge-activity')),
          findsOneWidget,
        );
        expect(
          tester.getSize(find.byKey(const ValueKey('rail-chats'))),
          const Size(48, 48),
        );

        await tester.tap(find.byKey(const ValueKey('rail-activity')));
        await tester.pumpAndSettle();
        expect(tapped, AppDestination.activity);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('AdaptiveSplitWorkspace', () {
    testWidgets(
      'preserves detailPane draft text and controller state across 1440dp -> 900dp -> 390dp -> 1280dp',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1440, 900);
        addTearDown(tester.view.reset);

        final tracker = _DraftTracker();
        final detail = _StatefulComposerDetail(tracker: tracker);

        Widget buildApp() => MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Builder(
            builder: (context) => AdaptiveSplitWorkspace(
              layout: WingWindowLayout.of(context),
              rail: AdaptiveNavigationRail(
                items: AdaptiveNavigationRail.defaultItems(),
                selected: AppDestination.chats,
                onSelected: (_) {},
              ),
              masterPane: const Scaffold(body: Center(child: Text('Chat list'))),
              detailPane: detail,
              inspectorPane: const Scaffold(
                body: Center(child: Text('Inspector body')),
              ),
              showingDetail: true,
              showInspector: true,
            ),
          ),
        );

        await tester.pumpWidget(buildApp());
        await tester.pumpAndSettle();

        // Wide (1440dp): rail + master + detail + inspector all visible.
        expect(find.byType(AdaptiveNavigationRail), findsOneWidget);
        expect(find.text('Chat list'), findsOneWidget);
        expect(find.text('Active conversation'), findsOneWidget);
        expect(find.text('Inspector body'), findsOneWidget);

        const draft = 'Keep this Samsung DeX draft across every resize!';
        await tester.enterText(
          find.byKey(const ValueKey('detail-composer-field')),
          draft,
        );
        await tester.pump();
        final originalController = tracker.controller;
        expect(originalController?.text, draft);

        // Resize to expanded (900dp): rail + master + detail; inspector hidden.
        tester.view.physicalSize = const Size(900, 800);
        await tester.pumpAndSettle();
        expect(find.byType(AdaptiveNavigationRail), findsOneWidget);
        expect(find.text('Chat list'), findsOneWidget);
        expect(find.text('Active conversation'), findsOneWidget);
        expect(find.text('Inspector body'), findsNothing);
        expect(tracker.initCount, 1);
        expect(tracker.disposeCount, 0);
        expect(identical(tracker.controller, originalController), isTrue);
        expect(tracker.controller?.text, draft);

        // Resize to medium (650dp): rail + detail only; master & inspector hidden.
        tester.view.physicalSize = const Size(650, 800);
        await tester.pumpAndSettle();
        expect(find.byType(AdaptiveNavigationRail), findsOneWidget);
        expect(find.text('Chat list'), findsNothing);
        expect(find.text('Active conversation'), findsOneWidget);
        expect(find.text('Inspector body'), findsNothing);
        expect(tracker.initCount, 1);
        expect(tracker.disposeCount, 0);
        expect(identical(tracker.controller, originalController), isTrue);
        expect(tracker.controller?.text, draft);

        // Resize to compact (390dp): detail is sole visible pane; rail & master hidden.
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(find.byType(AdaptiveNavigationRail), findsNothing);
        expect(find.text('Chat list'), findsNothing);
        expect(find.text('Active conversation'), findsOneWidget);
        expect(find.text('Inspector body'), findsNothing);
        expect(tracker.initCount, 1);
        expect(tracker.disposeCount, 0);
        expect(identical(tracker.controller, originalController), isTrue);
        expect(tracker.controller?.text, draft);

        // Resize back to wide (1280dp): all panes return with zero state loss.
        tester.view.physicalSize = const Size(1280, 800);
        await tester.pumpAndSettle();
        expect(find.byType(AdaptiveNavigationRail), findsOneWidget);
        expect(find.text('Chat list'), findsOneWidget);
        expect(find.text('Active conversation'), findsOneWidget);
        expect(find.text('Inspector body'), findsOneWidget);
        expect(tracker.initCount, 1);
        expect(tracker.disposeCount, 0);
        expect(identical(tracker.controller, originalController), isTrue);
        expect(tracker.controller?.text, draft);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'keeps detailPane draft alive even when compact width temporarily shows masterPane',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1440, 900);
        addTearDown(tester.view.reset);

        final tracker = _DraftTracker();
        final detail = _StatefulComposerDetail(tracker: tracker);

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Builder(
              builder: (context) => AdaptiveSplitWorkspace(
                layout: WingWindowLayout.of(context),
                masterPane: const Scaffold(body: Center(child: Text('Master'))),
                detailPane: detail,
                showingDetail: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        const draft = 'Survives compact master-only view too';
        await tester.enterText(
          find.byKey(const ValueKey('detail-composer-field')),
          draft,
        );
        await tester.pump();
        final originalController = tracker.controller;

        // Compact width with showingDetail == false hides detail offstage.
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(find.text('Master'), findsOneWidget);
        expect(find.text('Active conversation'), findsNothing);
        expect(tracker.disposeCount, 0);

        // Resizing back to expanded restores detail with exact same controller/text.
        tester.view.physicalSize = const Size(900, 800);
        await tester.pumpAndSettle();
        expect(find.text('Master'), findsOneWidget);
        expect(find.text('Active conversation'), findsOneWidget);
        expect(tracker.initCount, 1);
        expect(tracker.disposeCount, 0);
        expect(identical(tracker.controller, originalController), isTrue);
        expect(tracker.controller?.text, draft);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('shows emptyDetailPane in two-pane mode when detailPane is null', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(960, 800);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Builder(
            builder: (context) => AdaptiveSplitWorkspace(
              layout: WingWindowLayout.of(context),
              masterPane: const Scaffold(body: Text('Master pane')),
              emptyDetailPane: const Scaffold(
                body: Center(child: Text('Select a chat')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Master pane'), findsOneWidget);
      expect(find.text('Select a chat'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('WingWorkspaceShortcuts & isHardwareSendShortcut', () {
    testWidgets(
      'dispatches Ctrl+K, Ctrl+N, Ctrl+., Esc, and Ctrl+2 hardware shortcuts',
      (tester) async {
        var searchCalls = 0;
        var newChatCalls = 0;
        var inspectorCalls = 0;
        var escapeCalls = 0;
        final selectedIndices = <int>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: WingWorkspaceShortcuts(
              autofocus: true,
              onSearch: () => searchCalls++,
              onNewChat: () => newChatCalls++,
              onToggleInspector: () => inspectorCalls++,
              onEscape: () => escapeCalls++,
              onSelectDestinationIndex: selectedIndices.add,
              child: const Scaffold(body: Center(child: Text('Workspace'))),
            ),
          ),
        );
        await tester.pump();

        Future<void> pressWithCtrl(LogicalKeyboardKey key) async {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyEvent(key);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pump();
        }

        await pressWithCtrl(LogicalKeyboardKey.keyK);
        await pressWithCtrl(LogicalKeyboardKey.keyN);
        await pressWithCtrl(LogicalKeyboardKey.period);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await pressWithCtrl(LogicalKeyboardKey.digit2);

        expect(searchCalls, 1);
        expect(newChatCalls, 1);
        expect(inspectorCalls, 1);
        expect(escapeCalls, 1);
        expect(selectedIndices, [1]);
      },
    );

    testWidgets(
      'isHardwareSendShortcut returns true for Ctrl+Enter / Meta+Enter and false for plain Enter',
      (tester) async {
        final results = <(String, bool)>[];
        late String currentCase;

        await tester.pumpWidget(
          MaterialApp(
            home: Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event.logicalKey == LogicalKeyboardKey.enter) {
                  results.add((currentCase, isHardwareSendShortcut(event)));
                }
                return KeyEventResult.handled;
              },
              child: const SizedBox.expand(),
            ),
          ),
        );
        await tester.pump();

        // Plain Enter -> false (inserts newline).
        currentCase = 'plain-enter';
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();

        // Shift+Enter -> false.
        currentCase = 'shift-enter';
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();

        // Ctrl+Enter -> true on KeyDown, false on KeyUp.
        currentCase = 'ctrl-enter';
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();

        // Meta+Enter -> true on KeyDown, false on KeyUp.
        currentCase = 'meta-enter';
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();

        expect(
          results.where((entry) => entry.$1 == 'plain-enter').map((e) => e.$2),
          everyElement(isFalse),
        );
        expect(
          results.where((entry) => entry.$1 == 'shift-enter').map((e) => e.$2),
          everyElement(isFalse),
        );
        expect(
          results.where((entry) => entry.$1 == 'ctrl-enter').map((e) => e.$2),
          [true, false],
        );
        expect(
          results.where((entry) => entry.$1 == 'meta-enter').map((e) => e.$2),
          [true, false],
        );
      },
    );
  });

  group('ChatOverviewInspector', () {
    late SharedPreferences preferences;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      preferences = await SharedPreferences.getInstance();
    });

    ChatOverviewSnapshot sampleSnapshot({
      bool isDefaultProfile = false,
      List<ChatOverviewNeed> needs = const [],
      int? chatItemsCount = 4,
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
      'invokes all docked callbacks without popping route and leases/releases routines cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final fixture = ScheduledTasksFixture(serverId: 'Inspector routines');
        ScheduledTasksController? leasedController;

        var reviewCalls = 0;
        var chatItemsCalls = 0;
        var filesCalls = 0;
        var screenCalls = 0;
        var routinesCalls = 0;
        var botOverviewCalls = 0;
        var closeCalls = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: Scaffold(
              body: Align(
                alignment: Alignment.centerRight,
                child: ChatOverviewInspector(
                  snapshot: sampleSnapshot(
                    needs: const [
                      ChatOverviewNeed(
                        title: 'Approve shell command',
                        detail: 'git status --short',
                        kind: 'approval',
                      ),
                    ],
                  ),
                  acquireTasks: () {
                    leasedController = ScheduledTasksController.acquire(
                      fixture.profile,
                      preferences,
                    );
                    return leasedController;
                  },
                  onReviewNeed: () => reviewCalls++,
                  onOpenChatItems: () => chatItemsCalls++,
                  onOpenFiles: () => filesCalls++,
                  filesSubtitle: '/srv/project',
                  onOpenScreen: () => screenCalls++,
                  onOpenRoutines: () => routinesCalls++,
                  onOpenBotOverview: () => botOverviewCalls++,
                  onCloseInspector: () => closeCalls++,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester.getSize(find.byType(ChatOverviewInspector)).width,
          320,
        );
        expect(
          tester.getSize(find.byTooltip('Bot overview')).height,
          greaterThanOrEqualTo(48),
        );
        expect(
          tester.getSize(find.byTooltip('Close inspector')).height,
          greaterThanOrEqualTo(48),
        );

        await tester.tap(find.byKey(const ValueKey('chat-inspector-need-0')));
        await tester.tap(
          find.byKey(const ValueKey('chat-inspector-chat-items')),
        );
        await tester.tap(find.byKey(const ValueKey('chat-inspector-files')));
        await tester.tap(
          find.byKey(const ValueKey('chat-inspector-view-screen')),
        );
        await tester.tap(find.byKey(const ValueKey('chat-inspector-routines')));
        await tester.tap(find.byTooltip('Bot overview'));
        await tester.tap(find.byTooltip('Close inspector'));
        await tester.pumpAndSettle();

        expect(reviewCalls, 1);
        expect(chatItemsCalls, 1);
        expect(filesCalls, 1);
        expect(screenCalls, 1);
        expect(routinesCalls, 1);
        expect(botOverviewCalls, 1);
        expect(closeCalls, 1);
        // Inspector remains mounted until parent toggles showInspector.
        expect(find.byType(ChatOverviewInspector), findsOneWidget);

        // Hold routine toggle and verify immediate pending feedback.
        final pauseGate = Completer<void>();
        fixture.gate = pauseGate;
        final morningSwitch = find.byKey(
          const ValueKey('chat-inspector-routine-switch-morning'),
        );
        expect(tester.widget<CompactSwitch>(morningSwitch).value, isTrue);

        await tester.ensureVisible(morningSwitch);
        await tester.pumpAndSettle();
        await tester.tap(morningSwitch);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('chat-inspector-routine-pending-morning')),
          findsOneWidget,
        );

        pauseGate.complete();
        fixture.gate = null;
        await tester.pumpAndSettle();
        expect(tester.widget<CompactSwitch>(morningSwitch).value, isFalse);

        // Unmount inspector and verify ScheduledTasksController lease is released.
        final beforeDispose = leasedController!;
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: const Scaffold(body: SizedBox.shrink()),
          ),
        );
        await tester.pumpAndSettle();

        final afterDispose = ScheduledTasksController.acquire(
          fixture.profile,
          preferences,
        );
        addTearDown(afterDispose.release);
        expect(identical(beforeDispose, afterDispose), isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    for (final brightness in Brightness.values) {
      for (final scale in [1.0, 2.0]) {
        testWidgets(
          'renders cleanly in ${brightness.name} theme at ${scale}x text scale',
          (tester) async {
            tester.view.physicalSize = const Size(1280, 900);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);

            final fixture = ScheduledTasksFixture(
              serverId: 'Inspector-${brightness.name}-$scale',
            );
            fixture.jobs['extra-1'] = taskJson(
              id: 'extra-1',
              name: 'Nightly index',
            )..['schedule_display'] = 'Daily at 02:00';
            fixture.jobs['extra-2'] = taskJson(
              id: 'extra-2',
              name: 'Monthly archive',
              state: 'paused',
            )..['schedule_display'] = 'First of month';

            await tester.pumpWidget(
              MaterialApp(
                theme: wingTheme(brightness),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: Scaffold(
                  body: Align(
                    alignment: Alignment.centerRight,
                    child: ChatOverviewInspector(
                      snapshot: sampleSnapshot(
                        isDefaultProfile: scale == 2.0,
                        needs: const [
                          ChatOverviewNeed(
                            title: 'Confirm sensitive API token entry',
                            detail: 'Required before syncing repository notes',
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
                      onOpenFiles: () {},
                      filesSubtitle: '/workspace/hermes',
                      onOpenRoutines: () {},
                      onOpenBotOverview: () {},
                      onOpenScreen: () {},
                      onCloseInspector: () {},
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(find.text('Research Bot'), findsOneWidget);
            expect(find.text('Needs you'), findsOneWidget);
            expect(find.text('Chat items'), findsOneWidget);
            expect(find.text('Files'), findsOneWidget);
            expect(find.text('View screen'), findsOneWidget);
            expect(find.text('Agent routines'), findsOneWidget);
            expect(find.text('Showing 4 of 5'), findsOneWidget);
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

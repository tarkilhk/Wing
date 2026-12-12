import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/theme/wing_window_class.dart';
import 'package:wing/core/widgets/adaptive_workspace_shell.dart';
import 'package:wing/core/widgets/app_drawer.dart';
import 'package:wing/core/widgets/chat_overview_inspector.dart';
import 'package:wing/core/widgets/chat_overview_sheet.dart';
import 'package:wing/core/widgets/selection_viewport.dart';
import 'package:wing/core/widgets/wing_wordmark.dart';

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
      expect(compact.supportsExpandedRail, isFalse);
      expect(compact.railWidth, 72);
      expect(compact.expandedRailWidth, 220);
      expect(compact.masterPaneWidth, 320);
      expect(compact.inspectorPaneWidth, 320);
      expect(compact.maxReadingWidth, 840);
      expect(compact.readingColumnWidth, 760);

      final medium = WingWindowLayout.fromWidth(720);
      expect(medium.isCompact, isFalse);
      expect(medium.showsRail, isTrue);
      expect(medium.isTwoPane, isFalse);
      expect(medium.supportsInspector, isFalse);
      expect(medium.supportsExpandedRail, isFalse);
      expect(medium.masterPaneWidth, 320);

      final expanded = WingWindowLayout.fromWidth(900);
      expect(expanded.isCompact, isFalse);
      expect(expanded.showsRail, isTrue);
      expect(expanded.isTwoPane, isTrue);
      expect(expanded.supportsInspector, isFalse);
      expect(expanded.supportsExpandedRail, isFalse);
      expect(expanded.masterPaneWidth, 320);

      final wide = WingWindowLayout.fromWidth(1440);
      expect(wide.isCompact, isFalse);
      expect(wide.showsRail, isTrue);
      expect(wide.isTwoPane, isTrue);
      expect(wide.supportsInspector, isTrue);
      expect(wide.supportsExpandedRail, isTrue);
      expect(wide.railWidth, 72);
      expect(wide.expandedRailWidth, 220);
      expect(wide.masterPaneWidth, 340);
      expect(wide.inspectorPaneWidth, 320);
      expect(wide.maxReadingWidth, 840);
      expect(wide.readingColumnWidth, 760);
      expect(wide.readingColumnWidth, lessThanOrEqualTo(wide.maxReadingWidth));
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

    testWidgets(
      'expanded rail shows brand header, labels, numeric/alert badges, bottom-pinned utilities, and header actions',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        AppDestination? tapped;
        var toggleCalls = 0;
        var searchCalls = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: Scaffold(
              body: AdaptiveNavigationRail(
                items: AdaptiveNavigationRail.defaultItems(
                  badgeCounts: const {
                    AppDestination.activity: 12,
                    AppDestination.health: 120,
                  },
                ),
                selected: AppDestination.chats,
                onSelected: (destination) => tapped = destination,
                expanded: true,
                showBrandHeader: true,
                bottomPinUtilities: true,
                onToggleExpanded: () => toggleCalls++,
                onSearch: () => searchCalls++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester.getSize(find.byType(AdaptiveNavigationRail)).width,
          220,
        );
        expect(find.byType(WingWordmark), findsOneWidget);
        expect(find.text('Chats'), findsOneWidget);
        expect(find.text('Recents'), findsOneWidget);
        expect(find.text('Hermes health'), findsOneWidget);
        expect(find.text('App settings'), findsOneWidget);
        expect(find.text('12'), findsOneWidget);
        expect(find.text('99+'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('rail-badge-activity')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('rail-badge-health')),
          findsOneWidget,
        );
        // Single hairline divider between primary list and bottom-pinned utility group.
        expect(find.byType(Divider), findsOneWidget);
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('rail-settings'))).dy,
          greaterThan(
            tester.getBottomLeft(find.byKey(const ValueKey('rail-bots'))).dy,
          ),
        );
        expect(
          tester.getSize(find.byKey(const ValueKey('rail-chats'))).height,
          greaterThanOrEqualTo(44),
        );

        await tester.tap(find.byTooltip('Collapse navigation'));
        await tester.tap(find.byTooltip('Search workspace'));
        await tester.tap(find.byKey(const ValueKey('rail-library')));
        await tester.pumpAndSettle();

        expect(toggleCalls, 1);
        expect(searchCalls, 1);
        expect(tapped, AppDestination.library);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'collapsed rail with showBrandHeader and onToggleExpanded shows Expand navigation tooltip',
      (tester) async {
        tester.view.physicalSize = const Size(900, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        var toggleCalls = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Scaffold(
              body: AdaptiveNavigationRail(
                items: AdaptiveNavigationRail.defaultItems(
                  badgeCounts: const {AppDestination.health: 2},
                ),
                selected: AppDestination.chats,
                onSelected: (_) {},
                expanded: false,
                showBrandHeader: true,
                bottomPinUtilities: true,
                onToggleExpanded: () => toggleCalls++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester.getSize(find.byType(AdaptiveNavigationRail)).width,
          72,
        );
        expect(find.byType(WingFeathers), findsOneWidget);
        expect(find.byTooltip('Expand navigation'), findsOneWidget);
        expect(find.byKey(const ValueKey('rail-badge-health')), findsOneWidget);

        await tester.tap(find.byTooltip('Expand navigation'));
        await tester.pumpAndSettle();
        expect(toggleCalls, 1);
        expect(tester.takeException(), isNull);
      },
    );

    for (final brightness in Brightness.values) {
      for (final scale in [1.0, 2.0]) {
        testWidgets(
          'expanded rail renders cleanly in ${brightness.name} theme at ${scale}x text scale',
          (tester) async {
            tester.view.physicalSize = const Size(1280, 900);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);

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
                  body: AdaptiveNavigationRail(
                    items: AdaptiveNavigationRail.defaultItems(
                      badgeCounts: const {
                        AppDestination.activity: 5,
                        AppDestination.health: 2,
                      },
                    ),
                    selected: AppDestination.chats,
                    onSelected: (_) {},
                    expanded: true,
                    showBrandHeader: true,
                    bottomPinUtilities: true,
                    onToggleExpanded: () {},
                    onSearch: () {},
                    showRightBorder: false,
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(find.text('Chats'), findsOneWidget);
            expect(find.text('Hermes health'), findsOneWidget);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });

  group('AdaptiveDesktopFrame & AdaptiveDesktopStatusStrip', () {
    testWidgets('passes child through directly on compact viewports', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Builder(
            builder: (context) => AdaptiveDesktopFrame(
              layout: WingWindowLayout.of(context),
              rail: AdaptiveNavigationRail(
                items: AdaptiveNavigationRail.defaultItems(),
                selected: AppDestination.chats,
                onSelected: (_) {},
              ),
              statusStrip: const AdaptiveDesktopStatusStrip(
                statusLabel: 'Connected',
                scopeLabel: 'Home server',
                metadataTags: ['v1.4.2', 'cached'],
              ),
              child: const Scaffold(body: Center(child: Text('Phone screen'))),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Phone screen'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('adaptive-desktop-chassis')),
        findsNothing,
      );
      expect(find.byType(AdaptiveNavigationRail), findsNothing);
      expect(find.byType(AdaptiveDesktopStatusStrip), findsNothing);
      expect(tester.takeException(), isNull);
    });

    for (final brightness in Brightness.values) {
      for (final scale in [1.0, 2.0]) {
        testWidgets(
          'renders framed canvas and status strip on wide viewports in ${brightness.name} at ${scale}x',
          (tester) async {
            tester.view.physicalSize = const Size(1440, 900);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);

            var statusTaps = 0;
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
                  builder: (context) {
                    final layout = WingWindowLayout.of(context);
                    return AdaptiveDesktopFrame(
                      layout: layout,
                      railWidth: layout.expandedRailWidth,
                      rail: AdaptiveNavigationRail(
                        items: AdaptiveNavigationRail.defaultItems(),
                        selected: AppDestination.library,
                        onSelected: (_) {},
                        expanded: true,
                        showBrandHeader: true,
                        bottomPinUtilities: true,
                        backgroundColor: Colors.transparent,
                        showRightBorder: false,
                      ),
                      statusStrip: AdaptiveDesktopStatusStrip(
                        statusLabel: 'Connected',
                        scopeLabel: 'Home server',
                        metadataTags: const ['Hermes 0.9.4', 'Cache fresh'],
                        onTapStatus: () => statusTaps++,
                      ),
                      child: const Scaffold(
                        body: Center(child: Text('Library canvas')),
                      ),
                    );
                  },
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(
              find.byKey(const ValueKey('adaptive-desktop-chassis')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('adaptive-desktop-canvas')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('adaptive-desktop-status-strip')),
              findsOneWidget,
            );
            expect(find.text('Library canvas'), findsOneWidget);
            expect(find.text('Connected'), findsOneWidget);
            expect(find.text('Home server'), findsOneWidget);
            expect(find.text('Hermes 0.9.4 · Cache fresh'), findsOneWidget);
            expect(
              tester.getTopLeft(
                find.byKey(const ValueKey('adaptive-desktop-canvas')),
              ).dx,
              220,
            );

            await tester.tap(find.text('Connected'));
            await tester.pump();
            expect(statusTaps, 1);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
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
      'supports expanded railWidth (220dp) + framed canvas + statusStrip while preserving draft state across resizes',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1440, 900);
        addTearDown(tester.view.reset);

        final tracker = _DraftTracker();
        final detail = _StatefulComposerDetail(tracker: tracker);

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: Builder(
              builder: (context) {
                final layout = WingWindowLayout.of(context);
                final expandedRail = layout.supportsExpandedRail;
                return AdaptiveSplitWorkspace(
                  layout: layout,
                  railWidth: expandedRail
                      ? layout.expandedRailWidth
                      : layout.railWidth,
                  framed: true,
                  statusStrip: const AdaptiveDesktopStatusStrip(
                    statusLabel: 'Online',
                    scopeLabel: 'default',
                    metadataTags: ['Wing 2.0'],
                  ),
                  rail: AdaptiveNavigationRail(
                    items: AdaptiveNavigationRail.defaultItems(),
                    selected: AppDestination.chats,
                    onSelected: (_) {},
                    expanded: expandedRail,
                    showBrandHeader: true,
                    bottomPinUtilities: true,
                    backgroundColor: Colors.transparent,
                    showRightBorder: false,
                  ),
                  masterPane: const Scaffold(
                    key: ValueKey('framed-master'),
                    body: Center(child: Text('Master chats')),
                  ),
                  detailPane: detail,
                  inspectorPane: const Scaffold(
                    body: Center(child: Text('Docked inspector')),
                  ),
                  showingDetail: true,
                  showInspector: true,
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Wide (1440dp): 220dp expanded rail, master begins after rail without overlap.
        expect(
          tester.getSize(find.byKey(const ValueKey('adaptive-rail-slot'))).width,
          220,
        );
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('framed-master'))).dx,
          greaterThanOrEqualTo(220),
        );
        expect(
          find.byKey(const ValueKey('adaptive-desktop-status-strip')),
          findsOneWidget,
        );

        const draft = 'Framed desktop draft survives every resize';
        await tester.enterText(
          find.byKey(const ValueKey('detail-composer-field')),
          draft,
        );
        await tester.pump();
        final originalController = tracker.controller;

        // Resize 1440 -> 900 -> 390 -> 1280.
        for (final size in const [
          Size(900, 800),
          Size(390, 844),
          Size(1280, 800),
        ]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expect(tracker.initCount, 1);
          expect(tracker.disposeCount, 0);
          expect(identical(tracker.controller, originalController), isTrue);
          expect(tracker.controller?.text, draft);
        }

        // Back at 1280dp wide: rail + status strip + inspector are restored.
        expect(
          tester.getSize(find.byKey(const ValueKey('adaptive-rail-slot'))).width,
          220,
        );
        expect(find.text('Docked inspector'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('adaptive-desktop-status-strip')),
          findsOneWidget,
        );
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
      'dispatches Ctrl+K, Ctrl+N, Ctrl+., Ctrl+B/Cmd+B, Esc, and Ctrl+2 hardware shortcuts',
      (tester) async {
        var searchCalls = 0;
        var newChatCalls = 0;
        var inspectorCalls = 0;
        var railToggleCalls = 0;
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
              onToggleRail: () => railToggleCalls++,
              onEscape: () => escapeCalls++,
              onSelectDestinationIndex: selectedIndices.add,
              child: const Scaffold(body: Center(child: Text('Workspace'))),
            ),
          ),
        );
        await tester.pump();

        Future<void> pressWithModifier(
          LogicalKeyboardKey modifier,
          LogicalKeyboardKey key,
        ) async {
          await tester.sendKeyDownEvent(modifier);
          await tester.sendKeyEvent(key);
          await tester.sendKeyUpEvent(modifier);
          await tester.pump();
        }

        await pressWithModifier(
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.keyK,
        );
        await pressWithModifier(
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.keyN,
        );
        await pressWithModifier(
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.period,
        );
        await pressWithModifier(
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.keyB,
        );
        await pressWithModifier(
          LogicalKeyboardKey.metaLeft,
          LogicalKeyboardKey.keyB,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await pressWithModifier(
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.digit2,
        );

        expect(searchCalls, 1);
        expect(newChatCalls, 1);
        expect(inspectorCalls, 1);
        expect(railToggleCalls, 2);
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
      'is strictly chat-scoped (no Routines) and invokes all docked callbacks without popping route',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        var reviewCalls = 0;
        var chatItemsCalls = 0;
        var filesCalls = 0;
        var screenCalls = 0;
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
                  onReviewNeed: () => reviewCalls++,
                  onOpenChatItems: () => chatItemsCalls++,
                  onOpenFiles: () => filesCalls++,
                  filesSubtitle: '/srv/project',
                  onOpenScreen: () => screenCalls++,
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

        // Strictly chat-scoped: no agent-wide Routines UI.
        expect(find.text('Agent routines'), findsNothing);
        expect(find.text('Routines'), findsNothing);
        expect(
          find.byKey(const ValueKey('chat-inspector-routines')),
          findsNothing,
        );

        // Session summary card shows Instance, Model, and Context.
        expect(
          find.byKey(const ValueKey('chat-inspector-session-card')),
          findsOneWidget,
        );
        expect(find.text('Session'), findsOneWidget);
        expect(find.text('Home server'), findsOneWidget);
        expect(find.text('claude-sonnet-4-5'), findsOneWidget);
        expect(find.text('38% context'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('chat-inspector-need-0')));
        await tester.tap(
          find.byKey(const ValueKey('chat-inspector-chat-items')),
        );
        await tester.tap(find.byKey(const ValueKey('chat-inspector-files')));
        await tester.tap(
          find.byKey(const ValueKey('chat-inspector-view-screen')),
        );
        await tester.tap(find.byTooltip('Bot overview'));
        await tester.tap(find.byTooltip('Close inspector'));
        await tester.pumpAndSettle();

        expect(reviewCalls, 1);
        expect(chatItemsCalls, 1);
        expect(filesCalls, 1);
        expect(screenCalls, 1);
        expect(botOverviewCalls, 1);
        expect(closeCalls, 1);
        // Inspector remains mounted until parent toggles showInspector.
        expect(find.byType(ChatOverviewInspector), findsOneWidget);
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
                      onReviewNeed: () {},
                      onOpenChatItems: () {},
                      onOpenFiles: () {},
                      filesSubtitle: '/workspace/hermes',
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
            expect(find.text('Session'), findsOneWidget);
            expect(find.text('Chat actions'), findsOneWidget);
            expect(find.text('Chat items'), findsOneWidget);
            expect(find.text('Files'), findsOneWidget);
            expect(find.text('View screen'), findsOneWidget);
            expect(find.text('Agent routines'), findsNothing);
            expect(find.text('Routines'), findsNothing);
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

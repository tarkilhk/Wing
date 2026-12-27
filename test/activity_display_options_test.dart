import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/app_preferences.dart';
import 'package:wing/core/models/chat_runtime.dart';
import 'package:wing/core/models/gateway_activity.dart';
import 'package:wing/core/models/hermes_question.dart';
import 'package:wing/core/presentation/tool_call_presentation.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/activity_display_scope.dart';
import 'package:wing/core/widgets/activity_display_settings_card.dart';
import 'package:wing/core/widgets/activity_time.dart';
import 'package:wing/core/widgets/compact_switch.dart';
import 'package:wing/core/widgets/profile_live_execution.dart';
import 'package:wing/core/widgets/profile_tool_call.dart';
import 'package:wing/core/widgets/studio_error.dart';

import 'helpers/pump_markdown_widget.dart';

void main() {
  ToolCallPresentation readFileCall() => ToolCallPresentation.live(
    GatewayToolActivity.fromGatewayEvent('tool.complete', {
      'tool_id': 'read-1',
      'name': 'read_file',
      'args': {'path': 'lib/main.dart'},
      'result': {'content': '1|void main() {}'},
      'duration_s': 0.25,
    })!,
  );

  ToolCallPresentation patchCall() => ToolCallPresentation.live(
    GatewayToolActivity.fromGatewayEvent('tool.complete', {
      'tool_id': 'patch-1',
      'name': 'patch',
      'args': {
        'path': '/workspace/report.py',
        'old_string': 'print(len(lines))',
        'new_string': 'print(checked)',
      },
      'result': {
        'success': true,
        'diff':
            '--- a/report.py\n+++ b/report.py\n@@ -5 +5 @@\n-print(len(lines))\n+print(checked)',
      },
      'duration_s': 0.14,
    })!,
  );

  ChatToolEntry liveTool(String id) => ChatToolEntry(
    GatewayToolActivity(
      toolId: id,
      name: 'read_file',
      phase: GatewayToolActivityPhase.completed,
      arguments: '{"path":"$id.md"}',
      result: 'Result $id',
      durationSeconds: 0.4,
    ),
  );

  ChatReasoningEntry liveReasoning(String id, String text) =>
      ChatReasoningEntry(
        identity: id,
        text: text,
        source: 'reasoning.available',
      );

  Widget frame(
    Widget child, {
    ActivityDisplayOptions options = ActivityDisplayOptions.defaults,
    Brightness brightness = Brightness.dark,
    double scale = 1.0,
  }) => MaterialApp(
    theme: wingTheme(brightness),
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale)),
      child: inner!,
    ),
    home: ActivityDisplayScope(
      options: options,
      child: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: child,
        ),
      ),
    ),
  );

  testWidgets('curated style shows human title and omits Raw details', (
    tester,
  ) async {
    await tester.pumpWidget(
      frame(
        ProfileToolCall(call: readFileCall(), initiallyExpanded: true),
        options: const ActivityDisplayOptions(
          detailStyle: ActivityDetailStyle.curated,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Read file'), findsOneWidget);
    expect(find.text('read_file'), findsNothing);
    expect(find.text('Raw details'), findsNothing);
  });

  testWidgets(
    'technical style shows raw tool name and collapsible Raw details',
    (tester) async {
      await tester.pumpWidget(
        frame(
          ProfileToolCall(call: readFileCall(), initiallyExpanded: true),
          options: const ActivityDisplayOptions(
            detailStyle: ActivityDetailStyle.technical,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('read_file'), findsOneWidget);
      expect(find.text('Read file'), findsNothing);
      expect(find.text('Raw details'), findsOneWidget);
      await tester.ensureVisible(find.text('Raw details'));
      await tester.tap(find.text('Raw details'));
      await tester.pumpAndSettle();
      expect(find.text('Call ID'), findsOneWidget);
      expect(find.text('Output'), findsOneWidget);
    },
  );

  testWidgets(
    'technical style keeps readable question title while showing Raw details',
    (tester) async {
      final question = HermesQuestion(
        id: 'approval/1',
        requestId: 'req-1',
        kind: HermesQuestionKind.approval,
        status: HermesQuestionStatus.approved,
        timestamp: DateTime(2026, 10, 15, 13, 27),
        description: 'Run check',
        command: 'echo ok',
      );
      await tester.pumpWidget(
        frame(
          ProfileToolCall(
            call: ToolCallPresentation.question(question),
            initiallyExpanded: true,
          ),
          options: const ActivityDisplayOptions(
            detailStyle: ActivityDetailStyle.technical,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Asked a question'), findsOneWidget);
      expect(find.text('Raw details'), findsOneWidget);
    },
  );

  testWidgets(
    'minimal style collapses live execution to compact summary until expanded',
    (tester) async {
      const minimal = ActivityDisplayOptions(
        detailStyle: ActivityDetailStyle.minimal,
      );
      await tester.pumpWidget(
        frame(
          ProfileLiveExecution(
            entries: [
              liveReasoning('r1', '## Inspecting workspace\n\nDetails.'),
              liveTool('t1'),
              liveTool('t2'),
            ],
            running: true,
          ),
          options: minimal,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Activity · 2 tools'), findsOneWidget);
      expect(find.text('Inspecting workspace'), findsNothing);
      expect(find.text('2 tools'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('live-activity-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('Inspecting workspace'), findsOneWidget);
      expect(find.byType(ProfileToolCall), findsNWidgets(2));
      expect(
        find.byKey(const ValueKey('live-activity-minimal-collapse')),
        findsOneWidget,
      );

      // Tapping Focus Card header inside expanded Minimal opens reasoning
      // without collapsing the entire Minimal view.
      await tester.tap(find.byKey(const ValueKey('live-activity-toggle')));
      await tester.pumpAndSettle();
      await tester.settleMarkdown();
      expect(find.text('Details.', findRichText: true), findsOneWidget);
      expect(find.byType(ProfileToolCall), findsNWidgets(2));

      // Tapping the dedicated Minimal collapse toggle collapses back to 1 row.
      await tester.tap(
        find.byKey(const ValueKey('live-activity-minimal-collapse')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Activity · 2 tools'), findsOneWidget);
      expect(find.text('Inspecting workspace'), findsNothing);

      // Minimal + collapseLiveThinking still allows expanding active reasoning.
      await tester.pumpWidget(
        frame(
          ProfileLiveExecution(
            key: const ValueKey('minimal-plus-quiet-thinking'),
            entries: [
              liveReasoning('r1', '## Deep check\n\nHidden body.'),
              liveTool('t1'),
            ],
            running: true,
          ),
          options: const ActivityDisplayOptions(
            detailStyle: ActivityDetailStyle.minimal,
            collapseLiveThinking: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Activity · 1 tool'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('live-activity-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('Thinking'), findsOneWidget);
      expect(find.text('Deep check'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('live-activity-toggle')));
      await tester.pumpAndSettle();
      await tester.settleMarkdown();
      expect(find.text('Deep check'), findsWidgets);
      expect(find.text('Hidden body.', findRichText: true), findsOneWidget);

      // Single tool singular grammar
      await tester.pumpWidget(
        frame(
          ProfileLiveExecution(
            key: const ValueKey('one-tool'),
            entries: [liveTool('t1')],
            running: true,
          ),
          options: minimal,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Activity · 1 tool'), findsOneWidget);

      // Running with 0 tools shows Working
      await tester.pumpWidget(
        frame(
          ProfileLiveExecution(
            key: const ValueKey('zero-tools-running'),
            entries: [liveReasoning('r1', 'Hidden thought')],
            running: true,
          ),
          options: minimal,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Working'), findsOneWidget);
      expect(find.text('Hidden thought'), findsNothing);
    },
  );

  testWidgets(
    'collapseLiveThinking replaces collapsed live heading with quiet Thinking',
    (tester) async {
      await tester.pumpWidget(
        frame(
          ProfileLiveExecution(
            entries: [
              liveReasoning('r1', '## Deep analysis\n\nBody text.'),
              liveTool('t1'),
            ],
            running: true,
          ),
          options: const ActivityDisplayOptions(collapseLiveThinking: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Thinking'), findsOneWidget);
      expect(find.text('Deep analysis'), findsNothing);
      expect(find.text('Body text.'), findsNothing);
      expect(find.byType(ProfileToolCall), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('live-activity-toggle')));
      await tester.pumpAndSettle();
      await tester.settleMarkdown();
      expect(find.text('Deep analysis'), findsWidgets);
      expect(find.text('Body text.', findRichText: true), findsOneWidget);
    },
  );

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'inlineDiffs off folds diff with full-view action in ${brightness.name} at $scale',
        (tester) async {
          tester.view.physicalSize = const Size(320, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            frame(
              ProfileToolCall(call: patchCall(), initiallyExpanded: true),
              options: const ActivityDisplayOptions(inlineDiffs: false),
              brightness: brightness,
              scale: scale,
            ),
          );
          await tester.pumpAndSettle();
          expect(
            find.text('Inline diff folded · Open full view or Git review'),
            findsOneWidget,
          );
          expect(find.textContaining('@@ -5 +5 @@'), findsNothing);
          expect(find.byTooltip('Open Reported diff'), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.ensureVisible(find.byTooltip('Open Reported diff'));
          await tester.tap(find.byTooltip('Open Reported diff'));
          await tester.pumpAndSettle();
          expect(
            find.textContaining('+print(checked)', findRichText: true),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'stepTimestamps prefixes 24h local wall-clock time only when available',
    (tester) async {
      final start = DateTime(2026, 10, 20, 9, 5);
      final backendUnix = start.millisecondsSinceEpoch / 1000.0;
      final now = start.add(const Duration(seconds: 4));

      await tester.pumpWidget(
        frame(
          Column(
            children: [
              ActivityTime(
                backendStartedAt: backendUnix,
                durationSeconds: 2.5,
                wallClock: () => now,
              ),
              ActivityTime(backendStartedAt: backendUnix, wallClock: () => now),
              ActivityTime.interval(
                start: start,
                end: start.add(const Duration(seconds: 12)),
                wallClock: () => now,
              ),
              ActivityTime(
                startedAt: const Duration(seconds: 10),
                clock: () => const Duration(seconds: 12),
              ),
            ],
          ),
          options: const ActivityDisplayOptions(stepTimestamps: true),
        ),
      );
      await tester.pump();
      expect(find.text('09:05 · 2.5 s'), findsOneWidget);
      expect(find.text('09:05 · ≈ 4.0 s'), findsOneWidget);
      expect(find.text('· 09:05 · 12 s'), findsOneWidget);
      // Monotonic Stopwatch duration has no wall-clock timestamp.
      expect(find.text('≈ 2.0 s'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'ActivityDisplaySettingsCard updates preferences in ${brightness.name} at $scale',
        (tester) async {
          tester.view.physicalSize = const Size(320, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final appPreferences = AppPreferences(prefs);
          addTearDown(appPreferences.dispose);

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
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: ValueListenableBuilder<AppPreferencesState>(
                    valueListenable: appPreferences.state,
                    builder: (context, state, _) =>
                        ActivityDisplaySettingsCard(state: state),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Activity display'), findsOneWidget);
          expect(find.text('Curated'), findsOneWidget);
          expect(find.text('Technical'), findsOneWidget);
          expect(find.text('Minimal'), findsOneWidget);
          expect(find.text('Inline file diffs'), findsOneWidget);
          expect(find.text('Keep live thinking collapsed'), findsOneWidget);
          expect(find.text('Step timestamps'), findsOneWidget);
          expect(find.byType(CompactSwitchListTile), findsNWidgets(3));

          for (final chip in tester.widgetList<ChoiceChip>(
            find.byType(ChoiceChip),
          )) {
            expect(chip.showCheckmark, isFalse);
          }

          await tester.ensureVisible(find.text('Technical'));
          await tester.tap(find.text('Technical'));
          await tester.pumpAndSettle();
          expect(
            appPreferences.current.activityDisplayOptions.detailStyle,
            ActivityDetailStyle.technical,
          );
          expect(
            appPreferences.current.activityDisplayOptions.showRawDetails,
            isTrue,
          );

          await tester.ensureVisible(find.text('Inline file diffs'));
          await tester.tap(find.text('Inline file diffs'));
          await tester.pumpAndSettle();
          expect(
            appPreferences.current.activityDisplayOptions.inlineDiffs,
            isFalse,
          );

          await tester.ensureVisible(find.text('Keep live thinking collapsed'));
          await tester.tap(find.text('Keep live thinking collapsed'));
          await tester.pumpAndSettle();
          expect(
            appPreferences.current.activityDisplayOptions.collapseLiveThinking,
            isTrue,
          );

          await tester.ensureVisible(find.text('Step timestamps'));
          await tester.tap(find.text('Step timestamps'));
          await tester.pumpAndSettle();
          expect(
            appPreferences.current.activityDisplayOptions.stepTimestamps,
            isTrue,
          );

          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('ActivityDisplaySettingsCard surfaces and repairs invalid data', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      AppPreferenceField.activityDetailStyle.storageKey: 'unknown_style',
      AppPreferenceField.activityInlineDiffs.storageKey: 'not_a_bool',
    });
    final prefs = await SharedPreferences.getInstance();
    final appPreferences = AppPreferences(prefs);
    addTearDown(appPreferences.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ValueListenableBuilder<AppPreferencesState>(
              valueListenable: appPreferences.state,
              builder: (context, state, _) =>
                  ActivityDisplaySettingsCard(state: state),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(StudioError), findsNWidgets(2));
    await tester.tap(find.text('Minimal'));
    await tester.pumpAndSettle();
    expect(
      appPreferences.current.activityDetailStyle.selected,
      ActivityDetailStyle.minimal,
    );

    await tester.tap(find.text('Off'));
    await tester.pumpAndSettle();
    expect(appPreferences.current.activityInlineDiffs.selected, isFalse);
    expect(find.byType(StudioError), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

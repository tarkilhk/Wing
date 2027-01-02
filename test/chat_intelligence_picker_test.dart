import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:wing/core/widgets/chat_model_controls.dart';
import 'package:wing/core/models/chat_intelligence.dart';
import 'package:wing/core/models/model_choice.dart';
import 'package:wing/core/models/model_catalog.dart';
import 'package:wing/core/models/model_catalog_details.dart';
import 'package:wing/core/models/model_selection_preferences.dart';
import 'package:wing/core/models/models_dev_prices.dart';
import 'package:wing/core/presentation/chat_model_labels.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/chat_intelligence_picker.dart';
import 'package:wing/core/widgets/model_card.dart';

void main() {
  final catalog = ModelCatalog.fromOptions(
    {
      'providers': [
        {
          'slug': 'openai-codex',
          'name': 'OpenAI subscription',
          'models': ['gpt-6-astra', 'gpt-5.6-sol'],
          'capabilities': {
            for (final id in ['gpt-6-astra', 'gpt-5.6-sol'])
              id: {'reasoning': true, 'fast': true},
          },
        },
        {
          'slug': 'openrouter',
          'name': 'OpenRouter',
          'models': ['openai/gpt-5.6-sol'],
        },
      ],
    },
    apiPrices: ModelsDevPrices.fromJson({
      'openai': {
        'models': {
          'gpt-6-astra': {
            'cost': {'input': 5, 'output': 25, 'cache_read': 0.5},
          },
        },
      },
    }),
  );
  final choices = catalog.choices;
  Future<void> open(
    WidgetTester tester, {
    Future<bool> Function(ChatIntelligenceSelection)? commit,
    ValueChanged<ChatIntelligenceSelection>? apply,
    VoidCallback? cancel,
    List<ModelChoice>? rows,
    String initialEffort = 'high',
  }) => tester.pumpWidget(
    MaterialApp(
      theme: wingTheme(Brightness.dark),
      home: Scaffold(
        body: ChatIntelligenceSheet(
          choices: rows ?? choices,
          initialChoice: (rows ?? choices).first,
          initialReasoningEffort: initialEffort,
          initialFastMode: ChatFastMode.normal,
          defaultModel: choices.first.model,
          profileName: 'personal',
          onRefreshModels: () async => rows ?? choices,
          onReviewProviderAccess: () {},
          onApply: apply ?? (_) {},
          onCancel: cancel ?? () {},
          onCommit: commit ?? (_) async => true,
        ),
      ),
    ),
  );

  test('composer formatting leaves route identity intact', () {
    expect(compactChatModelLabel('openai/gpt-5.6-sol'), '5.6 Sol');
    expect(catalogModelLabel('gpt-6-astra'), 'GPT-6 Astra');
  });

  test('composer reasoning badges stay short', () {
    const expected = {
      'none': 'O',
      'minimal': 'Min',
      'low': 'L',
      'medium': 'Med',
      'high': 'H',
      'xhigh': 'X',
      'max': 'Max',
      'ultra': 'U',
      'default': 'D',
      '': 'D',
    };
    for (final entry in expected.entries) {
      expect(compactChatReasoningLabel(entry.key), entry.value);
    }
  });

  testWidgets(
    'held reasoning retires when disabled; unavailable Off stays absent',
    (tester) async {
      final writes = <String>[];
      Future<void> render(bool enabled) => tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ChatReasoningScrubControl(
                effort: 'high',
                choices: const ['low', 'high'],
                onChanged: enabled ? writes.add : null,
              ),
            ),
          ),
        ),
      );
      await render(true);
      final control = find.byKey(const Key('composer-reasoning-control'));
      final held = await tester.startGesture(tester.getCenter(control));
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        find.byKey(const Key('composer-reasoning-selector')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('composer-reasoning-choice-none')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('composer-reasoning-choice-medium')),
        findsNothing,
      );
      await held.moveTo(
        tester.getCenter(
          find.byKey(const Key('composer-reasoning-choice-low')),
        ),
      );
      await render(false);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('composer-reasoning-selector')),
        findsNothing,
      );
      await held.up();
      await tester.pumpAndSettle();
      expect(writes, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  Future<void> renderReasoning(
    WidgetTester tester,
    List<String> writes, {
    bool enabled = true,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: wingTheme(Brightness.dark),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: ChatReasoningScrubControl(
            effort: 'high',
            choices: const ['low', 'medium', 'high'],
            onChanged: enabled ? writes.add : null,
          ),
        ),
      ),
    ),
  );

  testWidgets('reasoning tap selects one level and closes the selector', (
    tester,
  ) async {
    final writes = <String>[];
    await renderReasoning(tester, writes);
    await tester.tap(find.byKey(const Key('composer-reasoning-control')));
    await tester.pump(const Duration(milliseconds: 200));
    final medium = find.byKey(const Key('composer-reasoning-choice-medium'));
    expect(medium.hitTestable(), findsOneWidget);
    expect(
      find.byKey(const Key('composer-reasoning-choice-none')),
      findsNothing,
    );
    expect(writes, isEmpty);
    await tester.tap(medium);
    await tester.pumpAndSettle();
    expect(writes, ['medium']);
    expect(find.byKey(const Key('composer-reasoning-selector')), findsNothing);
  });

  for (final dismissal in ['Escape', 'outside tap', 'disabled control']) {
    testWidgets('reasoning $dismissal dismisses without committing', (
      tester,
    ) async {
      final writes = <String>[];
      await renderReasoning(tester, writes);
      final control = find.byKey(const Key('composer-reasoning-control'));
      await tester.tap(control);
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.byKey(const Key('composer-reasoning-selector')),
        findsOneWidget,
      );
      switch (dismissal) {
        case 'Escape':
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        case 'outside tap':
          await tester.tapAt(
            tester.getTopLeft(find.byType(Scaffold)) + const Offset(8, 8),
          );
        case 'disabled control':
          await renderReasoning(tester, writes, enabled: false);
      }
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('composer-reasoning-selector')),
        findsNothing,
      );
      expect(writes, isEmpty);
      if (dismissal == 'disabled control') {
        await tester.tap(control);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('composer-reasoning-selector')),
          findsNothing,
        );
        expect(writes, isEmpty);
      }
    });
  }

  testWidgets(
    'reasoning keyboard uses the same selector and commits with Enter',
    (tester) async {
      final writes = <String>[];
      await renderReasoning(tester, writes);
      final control = find.byKey(const Key('composer-reasoning-control'));
      FocusScope.of(tester.element(control)).nextFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.byKey(const Key('composer-reasoning-choice-none')),
        findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(writes, ['medium']);
      expect(
        find.byKey(const Key('composer-reasoning-selector')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('one ledger stages all settings, then applies once', (
    tester,
  ) async {
    ChatIntelligenceSelection? result;
    await open(tester, apply: (value) => result = value);
    expect(find.text('Models'), findsOneWidget);
    expect(find.byKey(const Key('reasoning-high')), findsNothing);
    await tester.tap(find.byKey(const Key('model-openai-codex-gpt-5.6-sol')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('model-search')), findsOneWidget);
    await tester.tap(find.byKey(const Key('chat-reasoning-control')));
    await tester.pumpAndSettle();
    for (final effort in chatReasoningEffortLabels.keys) {
      expect(
        find.byKey(Key('reasoning-$effort')).hitTestable(),
        findsOneWidget,
      );
      expect(
        tester.getSize(find.byKey(Key('reasoning-$effort'))).height,
        greaterThanOrEqualTo(48),
      );
    }
    await tester.tap(find.byKey(const Key('reasoning-ultra')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-fast-control')));
    await tester.pump();
    expect(result, isNull);
    expect(find.text('On'), findsOneWidget);
    await tester.tap(find.byTooltip('Apply model settings'));
    await tester.pumpAndSettle();
    expect(result?.choice.model, 'gpt-5.6-sol');
    expect(result?.reasoningEffort, 'ultra');
    expect(result?.fastMode, ChatFastMode.fast);
  });

  testWidgets('missing metadata hides controls and card shows supplied facts', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('info-openai-codex-gpt-6-astra')));
    await tester.pumpAndSettle();
    expect(find.byType(ModelCard), findsOneWidget);
    expect(find.text(r'$5.00'), findsWidgets);
    expect(find.text('Vision'), findsNothing);
    expect(find.text('Context window'), findsNothing);
    await tester.tap(find.byTooltip('Close model card'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('model-filter-all')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('model-openrouter-openai/gpt-5.6-sol')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat-reasoning-control')), findsNothing);
    expect(find.byKey(const Key('chat-fast-control')), findsNothing);
  });

  testWidgets('failure retains draft; pending commit locks all editing', (
    tester,
  ) async {
    final pending = Completer<bool>();
    addTearDown(() {
      if (!pending.isCompleted) pending.complete(false);
    });
    var calls = 0;
    ChatIntelligenceSelection? applied;
    await open(
      tester,
      commit: (_) {
        calls++;
        return calls == 1 ? pending.future : Future.value(true);
      },
      apply: (value) => applied = value,
    );
    await tester.tap(find.byKey(const Key('model-openai-codex-gpt-5.6-sol')));
    await tester.tap(find.byTooltip('Apply model settings'));
    await tester.pump();
    expect(find.byTooltip('Apply model settings'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const Key('info-openai-codex-gpt-5.6-sol')),
          )
          .onPressed,
      isNull,
    );
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == 'Close',
            ),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byTooltip('Apply model settings'));
    await tester.pump(const Duration(seconds: 2));
    expect(calls, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    pending.completeError(StateError('Fast setting rejected'));
    await tester.pumpAndSettle();
    expect(find.text('Fast setting rejected'), findsOneWidget);
    expect(
      find.byKey(const Key('model-openai-codex-gpt-5.6-sol')),
      findsOneWidget,
    );
    expect(find.byTooltip('Apply model settings'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.tap(find.byTooltip('Apply model settings'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(applied?.choice.model, 'gpt-5.6-sol');
  });

  testWidgets('cancel never commits a changed draft', (tester) async {
    var commits = 0, cancels = 0;
    await open(
      tester,
      commit: (_) async {
        commits++;
        return true;
      },
      cancel: () => cancels++,
    );
    await tester.tap(find.byKey(const Key('chat-fast-control')));
    await tester.tap(find.byTooltip('Close'));
    expect(commits, 0);
    expect(cancels, 1);
  });

  testWidgets('cannot-disable metadata removes only Off', (tester) async {
    final rows = ModelCatalog.fromOptions({
      'providers': [
        {
          'slug': 'openai',
          'name': 'OpenAI',
          'models': ['gpt-6-astra'],
          'capabilities': {
            'gpt-6-astra': {
              'reasoning': true,
              'fast': false,
              'can_disable_reasoning': false,
            },
          },
        },
      ],
    }).choices;
    await open(tester, rows: rows);
    await tester.tap(find.byKey(const Key('chat-reasoning-control')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reasoning-none')), findsNothing);
    expect(find.byKey(const Key('reasoning-minimal')), findsOneWidget);
  });
  testWidgets(
    'manual model stays staged and cannot contain gateway command flags',
    (tester) async {
      ChatIntelligenceSelection? selected;
      await open(tester, apply: (value) => selected = value);
      await tester.tap(find.byTooltip('More model options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enter model ID'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('manual-model-id')),
        'model --global',
      );
      await tester.pump();
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (widget) =>
                    widget is IconButton && widget.tooltip == 'Use model',
              ),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(
        find.byKey(const Key('manual-model-id')),
        'my/model',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Use model'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(selected, isNull);
      await tester.tap(find.byTooltip('Apply model settings'));
      await tester.pumpAndSettle();
      expect(selected!.choice.model, 'my/model');
      expect(selected!.choice.provider, 'openai-codex');
      expect(selected!.fastMode, ChatFastMode.normal);
    },
  );

  testWidgets(
    'shows chat scope subtitle, favorites wiring, and Profile defaults & routing menu item',
    (tester) async {
      final prefsNotifier = ValueNotifier(
        ModelSelectionPreferencesFact(
          validity: ModelSelectionPreferencesValidity.valid,
          confirmed: ModelSelectionPreferences(
            favorites: const [
              ModelRouteKey(
                provider: 'openrouter',
                model: 'openai/gpt-5.6-sol',
              ),
            ],
            recents: const [],
          ),
          display: ModelSelectionPreferences(
            favorites: const [
              ModelRouteKey(
                provider: 'openrouter',
                model: 'openai/gpt-5.6-sol',
              ),
            ],
            recents: const [],
          ),
          busy: false,
          error: null,
        ),
      );
      addTearDown(prefsNotifier.dispose);
      final toggled = <ModelChoice>[];
      var openedDefaults = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: ChatIntelligenceSheet(
              choices: choices,
              initialChoice: choices.first,
              initialReasoningEffort: 'high',
              initialFastMode: ChatFastMode.normal,
              defaultModel: choices.first.model,
              defaultProvider: choices.first.provider,
              profileName: 'personal',
              onRefreshModels: () async => choices,
              onReviewProviderAccess: () {},
              onApply: (_) {},
              onCancel: () {},
              onCommit: (_) async => true,
              modelPreferences: prefsNotifier,
              onToggleFavorite: toggled.add,
              onOpenProfileDefaults: () => openedDefaults++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scope subtitle starts using profile default.
      expect(find.byKey(const Key('chat-model-scope-summary')), findsOneWidget);
      expect(
        find.text('This chat only · Using personal default'),
        findsOneWidget,
      );
      // Profile default metadata badge appears on default route.
      expect(
        find.descendant(
          of: find.byKey(const Key('model-openai-codex-gpt-6-astra')),
          matching: find.text('Profile default'),
        ),
        findsOneWidget,
      );
      // Favorite section renders cross-provider route.
      expect(
        find.byKey(const Key('model-favorite-openrouter-openai/gpt-5.6-sol')),
        findsOneWidget,
      );

      // Star button on active provider row invokes onToggleFavorite.
      await tester.tap(
        find.byKey(const Key('favorite-openai-codex-gpt-6-astra')),
      );
      await tester.pump();
      expect(toggled, [choices.first]);

      // Selecting another model updates scope subtitle to show override.
      await tester.tap(
        find.byKey(const Key('model-favorite-openrouter-openai/gpt-5.6-sol')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('This chat only · Overrides personal default (6 Astra)'),
        findsOneWidget,
      );

      // More model options keeps Use profile default and exposes Profile defaults & routing.
      await tester.tap(find.byTooltip('More model options'));
      await tester.pumpAndSettle();
      expect(find.text('Use profile default'), findsOneWidget);
      expect(find.text('Profile defaults & routing'), findsOneWidget);
      await tester.tap(find.text('Profile defaults & routing'));
      await tester.pumpAndSettle();
      expect(openedDefaults, 1);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'U11 persistent reasoning is strictly capability-gated and normalized on switch',
    () {
      expect(reasoningEffortLadder.last, 'persistent');

      final defaultControls = ModelControls.fromJson({
        'reasoning': true,
        'fast': false,
      });
      expect(defaultControls.persistentReasoning, isFalse);
      expect(defaultControls.reasoningChoices, isNot(contains('persistent')));

      // Even if a stray 'persistent' string appears in reasoning_efforts,
      // non-Astra routes never expose it without persistent_reasoning == true.
      final strayControls = ModelControls.fromJson({
        'reasoning': true,
        'fast': false,
        'reasoning_efforts': ['low', 'high', 'persistent'],
      });
      expect(strayControls.persistentReasoning, isFalse);
      expect(strayControls.reasoningChoices, ['none', 'low', 'high']);

      final topLevelAstra = ModelControls.fromJson({
        'reasoning': true,
        'fast': true,
        'can_disable_reasoning': false,
        'reasoning_efforts': ['low', 'medium', 'high', 'xhigh', 'max'],
        'persistent_reasoning': true,
      });
      expect(topLevelAstra.persistentReasoning, isTrue);
      expect(topLevelAstra.reasoningChoices, [
        'low',
        'medium',
        'high',
        'xhigh',
        'max',
        'persistent',
      ]);

      final nestedCapabilityAstra = ModelControls.fromJson({
        'reasoning': true,
        'capabilities': {'persistent_reasoning': true},
      });
      expect(nestedCapabilityAstra.persistentReasoning, isTrue);
      expect(nestedCapabilityAstra.reasoningChoices, contains('persistent'));

      // Switching away from Astra clears 'persistent', preserving other levels.
      expect(topLevelAstra.normalizeEffortForModel('persistent'), 'persistent');
      expect(defaultControls.normalizeEffortForModel('persistent'), isNull);
      expect(defaultControls.normalizeEffortForModel('high'), 'high');
      expect(
        ModelControls.normalizeEffort('persistent', controls: null),
        isNull,
      );
      expect(ModelControls.normalizeEffort('medium', controls: null), 'medium');
      expect(
        ModelControls.normalizeEffort('persistent', controls: topLevelAstra),
        'persistent',
      );
    },
  );

  testWidgets(
    'U11 persistent reasoning renders label, short badge, and stays hidden on non-Astra routes',
    (tester) async {
      final astraCatalog = ModelCatalog.fromOptions({
        'providers': [
          {
            'slug': 'openai-codex',
            'name': 'OpenAI subscription',
            'models': ['gpt-6.3-astra', 'gpt-5.6-sol'],
            'capabilities': {
              'gpt-6.3-astra': {
                'reasoning': true,
                'fast': true,
                'can_disable_reasoning': false,
                'reasoning_efforts': ['low', 'medium', 'high', 'xhigh', 'max'],
                'persistent_reasoning': true,
              },
              'gpt-5.6-sol': {'reasoning': true, 'fast': true},
            },
          },
        ],
      });
      ChatIntelligenceSelection? applied;
      await open(
        tester,
        rows: astraCatalog.choices,
        apply: (value) => applied = value,
      );

      // Astra exposes Persistent with tooltip 'Persistent' and selects 'persistent'.
      await tester.tap(find.byKey(const Key('chat-reasoning-control')));
      await tester.pumpAndSettle();
      final persistentButton = find.byKey(const Key('reasoning-persistent'));
      expect(persistentButton.hitTestable(), findsOneWidget);
      expect(find.byTooltip('Persistent'), findsOneWidget);
      await tester.tap(persistentButton);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Reasoning: Persistent'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('chat-reasoning-control')),
          matching: find.text('P'),
        ),
        findsOneWidget,
      );

      // Applying on Astra commits 'persistent'.
      await tester.tap(find.byTooltip('Apply model settings'));
      await tester.pumpAndSettle();
      expect(applied?.choice.model, 'gpt-6.3-astra');
      expect(applied?.reasoningEffort, 'persistent');

      // Reopen and verify non-Astra route never offers 'persistent'.
      await open(tester, rows: astraCatalog.choices);
      await tester.tap(find.byKey(const Key('model-openai-codex-gpt-5.6-sol')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chat-reasoning-control')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('reasoning-persistent')), findsNothing);
      await tester.tap(find.byKey(const Key('reasoning-high')));
      await tester.pumpAndSettle();

      // Composer scrub control also labels 'persistent' cleanly.
      final scrubWrites = <String>[];
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ChatReasoningScrubControl(
                effort: 'persistent',
                choices: const ['low', 'high', 'persistent'],
                onChanged: scrubWrites.add,
              ),
            ),
          ),
        ),
      );
      expect(find.text('P'), findsOneWidget);
      await tester.tap(find.byKey(const Key('composer-reasoning-control')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.byKey(const Key('composer-reasoning-choice-persistent')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'model brand resolution prefers model family and falls back to provider',
    () {
      expect(resolveModelBrandKey(model: 'gemini-4-neon'), 'gemini');
      expect(resolveModelBrandKey(model: 'gpt-6.3-astra'), 'openai');
      expect(resolveModelBrandKey(model: 'o3-mini'), 'openai');
      expect(
        resolveModelBrandKey(
          model: 'anthropic/claude-opus-4-6',
          provider: 'openrouter',
        ),
        'claude',
      );
      expect(
        resolveModelBrandKey(
          model: 'openai/gpt-5.6-sol',
          provider: 'openrouter',
        ),
        'openai',
      );
      expect(resolveModelBrandKey(model: 'deepseek-r1'), 'deepseek');
      expect(resolveModelBrandKey(model: 'grok-4'), 'grok');
      expect(resolveModelBrandKey(model: 'qwen3-235b'), 'qwen');
      expect(resolveModelBrandKey(model: 'kimi-k2'), 'kimi');
      expect(resolveModelBrandKey(model: 'glm-4.7'), 'zhipu');
      expect(
        resolveModelBrandKey(model: 'my-local-finetune', provider: 'ollama'),
        'ollama',
      );
      expect(
        resolveModelBrandKey(model: 'custom-model', provider: 'antigravity'),
        'gemini',
      );
      expect(resolveModelBrandKey(model: 'Model'), isNull);
      expect(resolveModelBrandKey(model: 'unknown-local-model'), isNull);
    },
  );

  testWidgets(
    'composer intelligence button renders resolved brand icon and fallback across themes',
    (tester) async {
      Future<void> pumpButton({
        required Brightness brightness,
        required String model,
        String? provider,
        bool enabled = true,
      }) => tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(brightness),
          home: Scaffold(
            body: Center(
              child: ChatIntelligenceButton(
                model: model,
                provider: provider,
                reasoningEffort: 'high',
                fastMode: null,
                observation: null,
                onPressed: enabled ? () {} : null,
                onReasoningChanged: null,
                onFastChanged: null,
              ),
            ),
          ),
        ),
      );

      for (final brightness in Brightness.values) {
        await pumpButton(
          brightness: brightness,
          model: 'gemini-4-neon',
          provider: 'google-gemini-cli',
        );
        expect(
          find.byKey(const ValueKey('model-brand-gemini')),
          findsOneWidget,
        );
        expect(find.text('Gemini 4 Neon'), findsOneWidget);

        await pumpButton(
          brightness: brightness,
          model: 'gpt-6.3-astra',
          provider: 'openai-codex',
        );
        expect(
          find.byKey(const ValueKey('model-brand-openai')),
          findsOneWidget,
        );
        expect(find.text('6.3 Astra'), findsOneWidget);

        await pumpButton(
          brightness: brightness,
          model: 'grok-4',
          provider: 'xai',
          enabled: false,
        );
        expect(find.byKey(const ValueKey('model-brand-grok')), findsOneWidget);

        await pumpButton(
          brightness: brightness,
          model: 'my-local-finetune',
          provider: 'ollama',
        );
        expect(
          find.byKey(const ValueKey('model-brand-ollama')),
          findsOneWidget,
        );

        await pumpButton(brightness: brightness, model: 'Model');
        expect(
          find.byKey(const ValueKey('model-brand-fallback')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.memory_rounded), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'curved reasoning arc updates live composer badge, cancels in lower-left past arc tip, and settles under reduced motion',
    (tester) async {
      final writes = <String>[];
      const allChoices = [
        'none',
        'minimal',
        'low',
        'medium',
        'high',
        'xhigh',
        'max',
        'ultra',
        'persistent',
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: Align(
              alignment: const Alignment(0.45, 0.92),
              child: ChatReasoningScrubControl(
                effort: 'high',
                choices: allChoices,
                onChanged: writes.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final control = find.byKey(const Key('composer-reasoning-control'));
      expect(
        find.descendant(of: control, matching: find.text('H')),
        findsOneWidget,
      );

      // Hold & drag to Persistent -> live composer badge updates to 'P' before release.
      final held = await tester.startGesture(tester.getCenter(control));
      await tester.pump(const Duration(milliseconds: 600));
      final persistChip = find.byKey(
        const Key('composer-reasoning-choice-persistent'),
      );
      expect(persistChip, findsOneWidget);
      final persistCenter = tester.getCenter(persistChip);
      await held.moveTo(persistCenter);
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.descendant(of: control, matching: find.text('P')),
        findsOneWidget,
      );
      expect(writes, isEmpty);

      // Extending horizontally left of the arc end stays on Persistent (does not cancel).
      await held.moveTo(Offset(16, persistCenter.dy));
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.descendant(of: control, matching: find.text('P')),
        findsOneWidget,
      );

      // Pulling significantly down while left of the arc end cancels and reverts live badge to 'H'.
      await held.moveTo(const Offset(16, 560));
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.descendant(of: control, matching: find.text('H')),
        findsOneWidget,
      );
      await held.up();
      await tester.pumpAndSettle();
      expect(writes, isEmpty);

      // Reduced motion disables continuous ticking so tap-open settles cleanly.
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: const Alignment(0.45, 0.92),
              child: ChatReasoningScrubControl(
                effort: 'high',
                choices: allChoices,
                onChanged: writes.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('composer-reasoning-selector')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('composer-reasoning-choice-max')));
      await tester.pumpAndSettle();
      expect(writes, ['max']);

      // Tapping directly on the arc track beside a chip also selects that level.
      await tester.tap(control);
      await tester.pumpAndSettle();
      final ultraChip = tester.getCenter(
        find.byKey(const Key('composer-reasoning-choice-ultra')),
      );
      await tester.tapAt(ultraChip + const Offset(-26, 16));
      await tester.pumpAndSettle();
      expect(writes.last, 'ultra');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'picker previews target model configured_effort, marks unreachable providers, and surfaces selection_warnings',
    (tester) async {
      final catalog = ModelCatalog.fromOptions({
        'providers': [
          {
            'slug': 'openai',
            'name': 'OpenAI',
            'models': ['gpt-fast', 'gpt-flagship', 'gpt-plain'],
            'capabilities': {
              'gpt-fast': {'reasoning': true, 'configured_effort': 'low'},
              'gpt-flagship': {'reasoning': true, 'configured_effort': 'high'},
              'gpt-plain': {'reasoning': true},
            },
            'selection_warnings': {
              'gpt-flagship': 'Higher cost tier — verify budget.',
            },
          },
          {
            'slug': 'ollama',
            'name': 'Ollama Local',
            'unreachable': true,
            'models': ['llama3.3'],
            'capabilities': {
              'llama3.3': {'reasoning': false},
            },
          },
        ],
      });
      ChatIntelligenceSelection? committed;
      await open(
        tester,
        rows: catalog.choices,
        initialEffort: 'medium',
        apply: (selection) => committed = selection,
      );

      // Selecting gpt-flagship without editing effort previews its configured_effort ('high')
      // and displays its selection_warning inline.
      await tester.tap(find.byKey(const Key('model-openai-gpt-flagship')));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Reasoning: High'), findsOneWidget);
      expect(
        find.byKey(const Key('chat-model-selection-warning')),
        findsOneWidget,
      );
      expect(
        find.text('Higher cost tier — verify budget.'),
        findsAtLeastNWidgets(1),
      );

      // Then tapping an unconfigured model without editing effort resets preview
      // back to initial effort ('medium'), not inheriting gpt-flagship's 'high'.
      await tester.tap(find.byKey(const Key('model-openai-gpt-plain')));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Reasoning: Medium'), findsOneWidget);

      // Switch back to gpt-flagship and apply without editing effort.
      await tester.tap(find.byKey(const Key('model-openai-gpt-flagship')));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Reasoning: High'), findsOneWidget);

      await tester.tap(find.byTooltip('Apply model settings'));
      await tester.pumpAndSettle();
      expect(committed?.choice.model, 'gpt-flagship');
      expect(committed?.reasoningEffort, 'high');
      expect(committed?.effortExplicitlyEdited, isFalse);

      // Reopen, pick gpt-flagship AND explicitly override effort to 'low'.
      await open(
        tester,
        rows: catalog.choices,
        apply: (selection) => committed = selection,
      );
      await tester.tap(find.byKey(const Key('model-openai-gpt-flagship')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chat-reasoning-control')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('reasoning-low')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Apply model settings'));
      await tester.pumpAndSettle();
      expect(committed?.choice.model, 'gpt-flagship');
      expect(committed?.reasoningEffort, 'low');
      expect(committed?.effortExplicitlyEdited, isTrue);

      // Unreachable provider is marked cleanly in the chooser.
      await open(tester, rows: catalog.choices);
      await tester.tap(find.byKey(const Key('model-filter-ollama')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Unreachable'), findsAtLeastNWidgets(1));
    },
  );
}

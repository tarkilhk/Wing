import 'package:wing/core/models/model_choice.dart';
import 'package:wing/core/models/model_selection_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/model_catalog_details.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/model_card.dart';
import 'package:wing/core/widgets/model_chooser.dart';

Future<FocusNode> focusModelRow(WidgetTester tester, Key key) async {
  final radio = tester.widget<RawRadio<ModelSelection>>(
    find.descendant(
      of: find.byKey(key),
      matching: find.byType(RawRadio<ModelSelection>),
    ),
  );
  final focus = radio.focusNode;
  focus.requestFocus();
  await tester.pump();
  expect(focus.hasPrimaryFocus, isTrue);
  return focus;
}

void main() {
  const first = ModelChoice(provider: 'alpha', model: 'shared');
  const second = ModelChoice(provider: 'beta', model: 'shared');

  for (final grouped in [false, true]) {
    testWidgets(
      'API units remain visible with an unpriced first choice, grouped $grouped',
      (tester) async {
        const unknown = ModelChoice(provider: 'subscription', model: 'unknown');
        final known = ModelChoice(
          provider: 'subscription',
          model: 'known',
          prices: ModelPrices.api(input: 2, output: 10, cache: 0.2),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: Scaffold(
              body: ModelChooser(
                choices: [unknown, known],
                selected: const ModelSelection.model(unknown),
                onSelected: (_) {},
                groupByProvider: grouped,
                scopeLabel: 'Subscription models',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('API equivalent · per 1M tokens'), findsOneWidget);
        expect(find.text(r'$2.00'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('arrow keys traverse models and named special choices', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      ModelSelection selected = const ModelSelection.model(first);
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => ModelChooser(
                choices: const [first, second],
                selected: selected,
                onSelected: (value) => update(() => selected = value),
                groupByProvider: false,
                specialOptions: const [
                  ModelSpecialOption(ModelSpecialChoice.automatic, 'Automatic'),
                  ModelSpecialOption(
                    ModelSpecialChoice.profileDefault,
                    'Profile default',
                  ),
                ],
                scopeLabel: 'Model keyboard navigation',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final firstRow = find.byKey(const Key('model-alpha-shared'));
      expect(
        tester.getSemantics(firstRow),
        isSemantics(
          isChecked: true,
          isSelected: true,
          isInMutuallyExclusiveGroup: true,
        ),
      );
      await focusModelRow(tester, const Key('model-alpha-shared'));
      for (final step in [
        (LogicalKeyboardKey.arrowDown, const ModelSelection.model(second)),
        (
          LogicalKeyboardKey.arrowDown,
          const ModelSelection.special(ModelSpecialChoice.automatic),
        ),
        (
          LogicalKeyboardKey.arrowDown,
          const ModelSelection.special(ModelSpecialChoice.profileDefault),
        ),
        (
          LogicalKeyboardKey.arrowUp,
          const ModelSelection.special(ModelSpecialChoice.automatic),
        ),
        (LogicalKeyboardKey.arrowUp, const ModelSelection.model(second)),
        (LogicalKeyboardKey.arrowLeft, const ModelSelection.model(first)),
        (LogicalKeyboardKey.arrowRight, const ModelSelection.model(second)),
      ]) {
        await tester.sendKeyEvent(step.$1);
        await tester.pumpAndSettle();
        expect(selected, step.$2);
      }
      expect(
        tester.getSemantics(firstRow),
        isSemantics(isChecked: false, isSelected: false),
      );
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('Tab reaches separate info without changing the model', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      final selections = <ModelSelection>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: Scaffold(
            body: ModelChooser(
              choices: const [first, second],
              selected: const ModelSelection.model(first),
              onSelected: selections.add,
              groupByProvider: false,
              scopeLabel: 'Model info keyboard navigation',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await focusModelRow(tester, const Key('model-alpha-shared'));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final info = find.byKey(const Key('info-alpha-shared'));
      expect(tester.getSemantics(info), isSemantics(isFocused: true));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(
        tester.getSemantics(find.byKey(const Key('model-alpha-shared'))),
        isSemantics(isFocused: true),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.byType(ModelCard), findsOneWidget);
      expect(tester.widget<ModelCard>(find.byType(ModelCard)).choice, first);
      expect(selections, isEmpty);
      await tester.tap(find.byTooltip('Close model card'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('model-beta-shared')));
      expect(selections, [const ModelSelection.model(second)]);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'disabled chooser retires focus and blocks model and info input',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final selections = <ModelSelection>[];
        Future<void> render(bool enabled) => tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: Scaffold(
              body: ModelChooser(
                choices: const [first, second],
                selected: const ModelSelection.model(first),
                onSelected: selections.add,
                groupByProvider: false,
                enabled: enabled,
                scopeLabel: 'Disabled model input',
              ),
            ),
          ),
        );
        await render(true);
        await tester.pumpAndSettle();
        final focus = await focusModelRow(
          tester,
          const Key('model-alpha-shared'),
        );
        await render(false);
        await tester.pumpAndSettle();
        expect(focus.canRequestFocus, isFalse);
        expect(focus.hasFocus, isFalse);
        expect(
          tester.getSemantics(find.byKey(const Key('model-alpha-shared'))),
          isSemantics(isChecked: true, isSelected: true, isEnabled: false),
        );
        await tester.tap(find.byKey(const Key('model-beta-shared')));
        await tester.tap(find.byKey(const Key('info-alpha-shared')));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(selections, isEmpty);
        expect(find.byType(ModelCard), findsNothing);
      } finally {
        semantics.dispose();
      }
    },
  );

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets('model prices and selection remain usable '
          'in $brightness at $scale text scale', (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        const priced = ModelChoice(
          provider: 'alpha',
          model: 'first',
          prices: ModelPrices(input: r'$1', output: r'$2', free: false),
        );
        const long = ModelChoice(
          provider: 'alpha',
          model: 'long-model-name',
          displayName: 'A long model name with supplied price information',
          prices: ModelPrices(input: r'$3', output: r'$4', free: false),
        );
        ModelSelection? selected;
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
              body: ModelChooser(
                choices: const [priced, long],
                selected: const ModelSelection.model(priced),
                onSelected: (value) => selected = value,
                groupByProvider: false,
                scopeLabel: 'Priced models',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final row = find.byKey(const Key('model-alpha-first'));
        if (scale == 1) {
          for (final price in [r'$1', r'$2']) {
            expect(
              find.descendant(of: row, matching: find.text(price)),
              findsOneWidget,
            );
          }
        } else {
          expect(
            find.descendant(of: row, matching: find.text(r'In $1 · Out $2')),
            findsOneWidget,
          );
        }
        final alternative = find.byKey(
          const Key('model-alpha-long-model-name'),
        );
        await tester.ensureVisible(alternative);
        await tester.pumpAndSettle();
        await tester.tap(alternative);
        await tester.pump();
        expect(selected, const ModelSelection.model(long));
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
    'opens on the active route even when it is last in a long catalog',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        const active = ModelChoice(
          provider: 'openai-codex',
          providerLabel: 'ChatGPT or Codex Subscription',
          model: 'gpt-6.1-sol',
        );
        final choices = [
          for (var i = 0; i < 45; i++)
            ModelChoice(provider: 'openrouter', model: 'other-$i'),
          const ModelChoice(provider: 'openrouter', model: 'gpt-6.1-sol'),
          for (var i = 0; i < 25; i++)
            ModelChoice(provider: active.provider, model: 'codex-$i'),
          active,
        ];
        ModelSelection selected = const ModelSelection.model(active);
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, update) => ModelChooser(
                  choices: choices,
                  selected: selected,
                  onSelected: (value) => update(() => selected = value),
                  scopeLabel: 'Chat models',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final row = find.byKey(const Key('model-openai-codex-gpt-6.1-sol'));
        expect(row.hitTestable(), findsOneWidget);
        expect(
          find.byKey(const Key('model-openrouter-gpt-6.1-sol')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('model-provider-openai-codex')),
          findsNothing,
        );
        final tab = find.byKey(const Key('model-filter-openai-codex'));
        expect(tab.hitTestable(), findsOneWidget);
        expect(tester.getSemantics(tab), isSemantics(isSelected: true));
        expect(tester.getSemantics(row), isSemantics(isSelected: true));

        await tester.tap(find.byKey(const Key('model-filter-all')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('model-openrouter-other-0')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('model-openrouter-other-44')),
          findsNothing,
        );
        expect(selected.choice, active);
        await tester.enterText(
          find.byKey(const Key('model-search')),
          'gpt-6.1-sol',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('model-openrouter-gpt-6.1-sol')),
          findsOneWidget,
        );
        expect(row, findsOneWidget);
        await tester.tap(find.byKey(const Key('model-openrouter-gpt-6.1-sol')));
        await tester.pumpAndSettle();
        expect(selected.choice?.provider, 'openrouter');
        expect(selected.choice?.model, active.model);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'duplicate IDs keep provider identity and a failed refresh keeps the draft',
    (tester) async {
      ModelSelection selected = const ModelSelection.model(first);
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => SizedBox(
                height: 600,
                child: ModelChooser(
                  choices: const [first, second],
                  selected: selected,
                  onSelected: (value) => update(() => selected = value),
                  onRefresh: () async => throw StateError('offline'),
                  scopeLabel: 'Models for test profile',
                ),
              ),
            ),
          ),
        ),
      );

      await tester.enterText(find.byKey(const Key('model-search')), 'shared');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('model-alpha-shared')), findsOneWidget);
      expect(find.byKey(const Key('model-beta-shared')), findsOneWidget);
      await tester.tap(find.byKey(const Key('model-beta-shared')));
      await tester.pumpAndSettle();
      expect(selected.choice?.provider, 'beta');

      await tester.tap(find.byKey(const Key('refresh-models')));
      await tester.pumpAndSettle();
      expect(find.text('Refresh failed. Previous list shown.'), findsOneWidget);
      expect(find.byKey(const Key('model-beta-shared')), findsOneWidget);
      expect(selected.choice?.provider, 'beta');
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('model-search')))
            .controller
            ?.text,
        'shared',
      );
    },
  );

  testWidgets(
    'refresh reveals matching groups and keeps a missing selection visible',
    (tester) async {
      ModelSelection selected = const ModelSelection.model(second);
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => SizedBox(
                height: 600,
                child: ModelChooser(
                  choices: const [first, second],
                  selected: selected,
                  onSelected: (value) => update(() => selected = value),
                  onRefresh: () async => const [
                    first,
                    ModelChoice(provider: 'gamma', model: 'new-model'),
                  ],
                  scopeLabel: 'Models for test profile',
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('refresh-models')));
      await tester.pumpAndSettle();
      expect(find.textContaining('availability unconfirmed'), findsOneWidget);
      expect(selected.choice?.provider, 'beta');

      await tester.enterText(
        find.byKey(const Key('model-search')),
        'new-model',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('model-gamma-new-model')), findsOneWidget);
      expect(selected.choice?.provider, 'beta');
    },
  );

  testWidgets(
    'favorites, recents deduplication, star toggle, and profile default badge work cleanly',
    (tester) async {
      const alpha = ModelChoice(
        provider: 'alpha',
        providerLabel: 'Alpha Cloud',
        model: 'shared',
        prices: ModelPrices(input: r'$1', output: r'$2', free: false),
      );
      const beta = ModelChoice(
        provider: 'beta',
        providerLabel: 'Beta Cloud',
        model: 'shared',
        prices: ModelPrices(input: r'$3', output: r'$6', free: false),
      );
      const gamma = ModelChoice(
        provider: 'gamma',
        providerLabel: 'Gamma Cloud',
        model: 'fast-mini',
        prices: ModelPrices(input: r'$0.50', output: r'$1', free: false),
      );
      ModelSelection selected = const ModelSelection.model(alpha);
      final toggled = <ModelChoice>[];
      var favorites = const [ModelRouteKey(provider: 'beta', model: 'shared')];
      const recents = [
        ModelRouteKey(provider: 'beta', model: 'shared'),
        ModelRouteKey(provider: 'gamma', model: 'fast-mini'),
        ModelRouteKey(provider: 'missing', model: 'gone'),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => SizedBox(
                height: 640,
                child: ModelChooser(
                  choices: const [alpha, beta, gamma],
                  selected: selected,
                  onSelected: (value) => update(() => selected = value),
                  favorites: favorites,
                  recents: recents,
                  defaultRoute: const ModelRouteKey(
                    provider: 'alpha',
                    model: 'shared',
                  ),
                  onToggleFavorite: (choice) {
                    toggled.add(choice);
                    update(() {
                      final key = ModelRouteKey.fromChoice(choice);
                      favorites = favorites.contains(key)
                          ? favorites.where((r) => r != key).toList()
                          : [...favorites, key];
                    });
                  },
                  scopeLabel: 'Models with favorites',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Quick-access Favorites and Recent sections appear; Beta is deduplicated out of Recent.
      expect(find.byKey(const Key('model-section-favorites')), findsOneWidget);
      expect(find.byKey(const Key('model-section-recent')), findsOneWidget);
      expect(
        find.byKey(const Key('model-favorite-beta-shared')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('model-recent-beta-shared')), findsNothing);
      expect(
        find.byKey(const Key('model-recent-gamma-fast-mini')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('model-recent-missing-gone')), findsNothing);

      // Quick-access metadata includes route label; default row shows Profile default.
      expect(
        find.descendant(
          of: find.byKey(const Key('model-favorite-beta-shared')),
          matching: find.text('Beta Cloud'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('model-alpha-shared')),
          matching: find.text('Profile default'),
        ),
        findsOneWidget,
      );

      // Tapping a quick-access row selects that exact route without duplicating it below.
      await tester.tap(find.byKey(const Key('model-recent-gamma-fast-mini')));
      await tester.pumpAndSettle();
      expect(selected, const ModelSelection.model(gamma));
      expect(find.byKey(const Key('model-gamma-fast-mini')), findsNothing);
      expect(find.text('No models available for this profile'), findsNothing);

      // Tapping the recent-row star button moves gamma to Favorites without leaving duplicates.
      final gammaRecentStar = find.byKey(
        const Key('model-recent-favorite-gamma-fast-mini'),
      );
      expect(
        tester.widget<IconButton>(gammaRecentStar).tooltip,
        'Favorite fast-mini',
      );
      await tester.tap(gammaRecentStar);
      await tester.pumpAndSettle();
      expect(toggled, [gamma]);
      expect(
        find.byKey(const Key('model-favorite-gamma-fast-mini')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('model-section-recent')), findsNothing);
      expect(find.byKey(const Key('model-gamma-fast-mini')), findsNothing);
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const Key('model-favorite-favorite-gamma-fast-mini')),
            )
            .tooltip,
        'Remove fast-mini from favorites',
      );

      // Unstarring beta (which is in recents) returns it to Recent, still omitted from All/Beta below.
      await tester.tap(
        find.byKey(const Key('model-favorite-favorite-beta-shared')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('model-favorite-beta-shared')), findsNothing);
      expect(find.byKey(const Key('model-recent-beta-shared')), findsOneWidget);
      await tester.tap(find.byKey(const Key('model-filter-all')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('model-alpha-shared')), findsOneWidget);
      expect(find.byKey(const Key('model-beta-shared')), findsNothing);
      expect(find.byKey(const Key('model-gamma-fast-mini')), findsNothing);

      // Searching hides Favorites & Recent sections and shows every matching route once.
      await tester.enterText(find.byKey(const Key('model-search')), 'shared');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('model-section-favorites')), findsNothing);
      expect(find.byKey(const Key('model-section-recent')), findsNothing);
      expect(find.byKey(const Key('model-alpha-shared')), findsOneWidget);
      expect(find.byKey(const Key('model-beta-shared')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'recent and favorite models are omitted from the active provider list without hiding siblings or same-ID other providers',
    (tester) async {
      const codexDefault = ModelChoice(
        provider: 'openai-codex',
        providerLabel: 'ChatGPT or Codex Subscription',
        model: 'gpt-6.1-sol',
        displayName: 'GPT-6.1 Sol',
        prices: ModelPrices(input: r'$2.00', output: r'$10.00', free: false),
      );
      const codexAstra = ModelChoice(
        provider: 'openai-codex',
        providerLabel: 'ChatGPT or Codex Subscription',
        model: 'gpt-6.3-astra',
        displayName: 'GPT-6.3 Astra',
        prices: ModelPrices(input: r'$8.00', output: r'$40.00', free: false),
      );
      const openRouterAstra = ModelChoice(
        provider: 'openrouter',
        providerLabel: 'OpenRouter',
        model: 'gpt-6.3-astra',
        displayName: 'GPT-6.3 Astra',
        prices: ModelPrices(input: r'$9.00', output: r'$45.00', free: false),
      );
      const googleNeon = ModelChoice(
        provider: 'google',
        providerLabel: 'Google AI Ultra plan',
        model: 'gemini-4-neon',
        displayName: 'Gemini 4 Neon',
      );
      ModelSelection selected = const ModelSelection.model(codexAstra);
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => SizedBox(
                height: 640,
                child: ModelChooser(
                  choices: const [
                    codexDefault,
                    codexAstra,
                    openRouterAstra,
                    googleNeon,
                  ],
                  selected: selected,
                  onSelected: (value) => update(() => selected = value),
                  defaultRoute: ModelRouteKey.fromChoice(codexDefault),
                  recents: [
                    ModelRouteKey.fromChoice(codexAstra),
                    ModelRouteKey.fromChoice(googleNeon),
                  ],
                  scopeLabel: 'Models deduplication',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Active provider tab starts on openai-codex: GPT-6.3 Astra appears once (in Recent).
      expect(
        find.byKey(const Key('model-recent-openai-codex-gpt-6.3-astra')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('model-openai-codex-gpt-6.3-astra')),
        findsNothing,
      );
      expect(find.text('GPT-6.3 Astra'), findsOneWidget);
      expect(
        find.byKey(const Key('model-openai-codex-gpt-6.1-sol')),
        findsOneWidget,
      );

      // Arrow key moves from the selected Recent row to the next Recent row,
      // and switching back to openai-codex traverses into the remaining provider list.
      await focusModelRow(
        tester,
        const Key('model-recent-openai-codex-gpt-6.3-astra'),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(selected, const ModelSelection.model(googleNeon));
      expect(
        find.byKey(const Key('model-google-gemini-4-neon')),
        findsNothing,
      );
      expect(find.text('No models available for this profile'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(selected, const ModelSelection.model(codexAstra));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(selected, const ModelSelection.model(codexDefault));

      // Switching to OpenRouter still shows OpenRouter's GPT-6.3 Astra (different provider).
      await tester.tap(find.byKey(const Key('model-filter-openrouter')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('model-openrouter-gpt-6.3-astra')),
        findsOneWidget,
      );

      // Switching to Google (whose only model is already in Recent) shows no duplicate and no empty notice.
      await tester.tap(find.byKey(const Key('model-filter-google')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('model-recent-google-gemini-4-neon')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('model-google-gemini-4-neon')),
        findsNothing,
      );
      expect(find.text('No models available for this profile'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

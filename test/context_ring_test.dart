import 'package:wing/core/widgets/studio_loading.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:wing/core/models/context_occupancy.dart';
import 'package:wing/core/widgets/context_ring.dart';
import 'package:wing/core/theme/wing_theme.dart';

final _sample = {
  'context_used': 132762,
  'context_max': 272000,
  'config_context_length': 272000,
  'context_percent': 49,
  'context_estimated': true,
  'categories': [
    {'id': 'system_prompt', 'label': 'System prompt', 'tokens': 6634},
    {'id': 'tool_definitions', 'label': 'Tool definitions', 'tokens': 10718},
    {'id': 'rules', 'label': 'Rules', 'tokens': 1400},
    {
      'id': 'subagent_definitions',
      'label': 'Subagent definitions',
      'tokens': 1166,
    },
    {'id': 'memory', 'label': 'Memory', 'tokens': 995},
    {'id': 'conversation', 'label': 'Conversation', 'tokens': 111849},
  ],
};

void main() {
  test(
    'cache reports preserve independent facts, optional flags and zero epoch',
    () {
      final supplied = <String, dynamic>{
        'guaranteed_until': 0,
        'estimated_until': double.infinity,
        'refreshed_at': 1.25,
        'confidence': 'assumed',
        'tier': '5m',
        'coverage': {'5m': 0, '1h': 3600, 'bad': double.nan, 'text': '3600'},
        'learned': 'unrecognized-rule',
      };
      final cache = PromptCacheWindow.fromJson(supplied)!;
      expect(cache.guaranteedUntil, DateTime.utc(1970));
      expect(cache.estimatedUntil, isNull);
      expect(cache.refreshedAt!.millisecondsSinceEpoch, 1250);
      expect(cache.confidence, PromptCacheConfidence.assumed);
      expect(cache.warmingOff, isNull);
      expect(cache.tierPending, isNull);
      expect(cache.learned, 'unrecognized-rule');
      expect(cache.coverage.keys, ['5m', '1h']);
      (supplied['coverage'] as Map)['5m'] = 700;
      expect(cache.coverage['5m'], DateTime.utc(1970));
      expect(() => cache.coverage.clear(), throwsUnsupportedError);
      for (final invalid in [
        double.nan,
        double.negativeInfinity,
        18446744073709552,
        -9223372036854775808,
        8640000000001,
        '123',
      ]) {
        expect(
          PromptCacheWindow.fromJson({
            'guaranteed_until': invalid,
          })!.guaranteedUntil,
          isNull,
        );
      }
      for (final confidence in PromptCacheConfidence.values) {
        expect(
          PromptCacheWindow.fromJson({
            'confidence': confidence.name,
          })!.confidence,
          confidence,
        );
      }
      expect(
        PromptCacheWindow.fromJson({'confidence': 'new'})!.confidence,
        PromptCacheConfidence.unknown,
      );
      expect(PromptCacheWindow.fromJson(null), isNull);
      expect(PromptCacheWindow.fromJson('invalid'), isNull);
      expect(
        PromptCacheWindow.fromJson({
          'warming_off': false,
          'tier_pending': true,
        })!.warmingOff,
        isFalse,
      );
      expect(
        PromptCacheWindow.fromJson({
          'warming_off': false,
          'tier_pending': true,
        })!.tierPending,
        isTrue,
      );
    },
  );

  testWidgets('cache timing remains a report beside unknown occupancy', (
    tester,
  ) async {
    final cache = PromptCacheWindow.fromJson({
      'guaranteed_until': 0,
      'estimated_until': 86400,
      'confidence': 'unknown',
      'reason': 'storage_unavailable',
      'warming_off': true,
      'tier_pending': true,
      'learned': 'write-on-hit',
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomLeft,
            child: ContextRing(promptCache: cache),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('context-ring-details')));
    await tester.pumpAndSettle();
    expect(find.text('Context usage unknown'), findsOneWidget);
    expect(find.text('Prompt cache'), findsOneWidget);
    expect(find.text('Unknown'), findsOneWidget);
    expect(find.text('Guaranteed until'), findsOneWidget);
    expect(find.text('Retention upper bound'), findsOneWidget);
    expect(find.text('01/01/1970 00:00:00 UTC'), findsOneWidget);
    expect(find.text('01/02/1970 00:00:00 UTC'), findsOneWidget);
    expect(find.text('Saved cache timing could not be read.'), findsOneWidget);
    expect(find.text('Cache warming is off for this session.'), findsOneWidget);
    expect(find.text('Cache hits also rewrite the prefix.'), findsOneWidget);
    expect(find.textContaining('expired'), findsNothing);
    expect(find.textContaining('Warm now'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a guarantee without an upper bound never invents expiry or warming',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomLeft,
              child: ContextRing(
                promptCache: PromptCacheWindow.fromJson({
                  'guaranteed_until': 0,
                  'confidence': 'declared',
                }),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('context-ring-details')));
      await tester.pumpAndSettle();
      expect(find.text('Declared'), findsOneWidget);
      expect(find.text('Not reported'), findsOneWidget);
      expect(find.textContaining('warming'), findsNothing);
      expect(find.textContaining('expired'), findsNothing);
    },
  );

  for (final brightness in const [Brightness.dark]) {
    testWidgets(
      'cache Retry stays visible above keyboard with long values ${brightness.name}',
      (tester) async {
        tester.view.physicalSize = const Size(320, 844);
        tester.view.devicePixelRatio = 1;
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        addTearDown(tester.view.reset);
        var loading = false;
        var reads = 0;
        const longTier =
            'A supplied tier label that wraps across several lines';
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomLeft,
                child: StatefulBuilder(
                  builder: (context, update) => ContextRing(
                    occupancy: ContextOccupancy.fromJson(_sample),
                    promptCache: PromptCacheWindow.fromJson({
                      'confidence': 'proven',
                      'tier': longTier,
                      'coverage': {longTier: 0},
                      'learned': 'unknown-new-rule',
                    }),
                    error: 'Couldn’t load the context breakdown.',
                    loading: loading,
                    onRefresh: () {
                      if (++reads > 1) update(() => loading = true);
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('context-ring-details')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(longTier));
        await tester.pump();
        expect(find.text(longTier), findsOneWidget);
        expect(find.text('Proven'), findsOneWidget);
        expect(find.text('unknown-new-rule'), findsNothing);
        final retry = find.byTooltip('Retry');
        await tester.ensureVisible(retry);
        await tester.pump();
        await tester.tap(retry);
        await tester.pump();
        expect(
          find.byType(CircularProgressIndicator).hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('context details can be reached and opened with a keyboard', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.light),
        home: const Scaffold(body: Center(child: ContextRing(occupancy: null))),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final button = tester.widget<IconButton>(
      find.byKey(const ValueKey('context-ring-details')),
    );
    expect(button.focusNode!.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('context-usage-popover')), findsOneWidget);
  });

  test('parses and clamps server occupancy', () {
    final value = ContextOccupancy.fromJson({
      'context_used': 1200,
      'context_max': 1000,
      'context_percent': 125.5,
      'context_estimated': true,
    });
    expect(value, isNotNull);
    expect(value!.used, 1200);
    expect(value.max, 1000);
    expect(value.percent, 100);
    expect(value.estimated, isTrue);
  });

  test('returns unknown for missing, zero, or nonfinite server values', () {
    expect(ContextOccupancy.fromJson(null), isNull);
    expect(
      ContextOccupancy.fromJson({
        'context_used': 1,
        'context_max': 0,
        'context_percent': 1,
      }),
      isNull,
    );
    expect(
      ContextOccupancy.fromJson({
        'context_used': 1,
        'context_max': 10,
        'context_percent': double.nan,
      }),
      isNull,
    );
  });

  testWidgets('unknown context is static, accessible and never reports zero', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: ContextRing())),
      ),
    );
    expect(find.byType(StudioLoading), findsNothing);
    expect(find.bySemanticsLabel('Context usage unknown'), findsOneWidget);
    final paint = tester.widget<CustomPaint>(
      find.byKey(const ValueKey('context-ring-paint')),
    );
    expect((paint.painter! as ContextRingPainter).progress, isNull);
    await tester.tap(find.byKey(const ValueKey('context-ring-details')));
    await tester.pumpAndSettle();
    expect(find.text('Context usage unknown'), findsOneWidget);
    expect(find.textContaining('0 percent'), findsNothing);
  });

  testWidgets('tap reveals exact server usage and its estimate qualifier', (
    tester,
  ) async {
    final occupancy = ContextOccupancy(
      used: 800,
      max: 1000,
      percent: 80,
      estimated: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(child: ContextRing(occupancy: occupancy)),
        ),
      ),
    );
    expect(
      find.bySemanticsLabel(
        'Approximately 800 of 1000 tokens, 80 percent used',
      ),
      findsOneWidget,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('context-ring-paint'))),
      const Size.square(32),
    );
    await tester.tap(find.byKey(const ValueKey('context-ring-details')));
    await tester.pumpAndSettle();
    expect(find.text('800 / 1,000'), findsOneWidget);
    expect(find.text('~80% full'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(find.byKey(const ValueKey('context-ring-details')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('context-usage-popover')), findsNothing);
  });

  testWidgets(
    'context popover stays anchored without dismissing the keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(412, 823);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.reset);
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomLeft,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(focusNode: focus),
                  Row(
                    children: [
                      const SizedBox(width: 60),
                      ContextRing(
                        occupancy: ContextOccupancy(
                          used: 94090,
                          max: 272000,
                          percent: 35,
                          estimated: true,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.showKeyboard(find.byType(TextField));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(find.byKey(const ValueKey('context-ring-details')));
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('context-usage-popover'));
      final ring = tester.getRect(
        find.byKey(const ValueKey('context-ring-paint')),
      );
      final bounds = tester.getRect(card);
      expect(bounds.left, closeTo(ring.left, .1));
      expect(bounds.bottom, closeTo(ring.top - 8, .1));
      expect(bounds.width, lessThanOrEqualTo(320));
      expect(bounds.height, lessThan(200));
      expect(find.byType(AlertDialog), findsNothing);
      expect(focus.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(find.text('94,090 / 272,000'));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      expect(focus.hasFocus, isTrue);
      await tester.tapAt(
        tester.getTopLeft(find.byType(TextField)) + const Offset(8, 8),
      );
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      expect(focus.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'occupancy keeps the existing warning thresholds in both themes',
    (tester) async {
      for (final brightness in Brightness.values) {
        final tokens = WingTokens.forBrightness(brightness);
        for (final percent in [0.0, 64.9, 65.0, 84.9, 85.0, 100.0]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(brightness),
              home: Scaffold(
                body: Center(
                  child: ContextRing(
                    occupancy: ContextOccupancy(
                      used: percent.round(),
                      max: 100,
                      percent: percent,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final painter =
              tester
                      .widget<CustomPaint>(
                        find.byKey(const ValueKey('context-ring-paint')),
                      )
                      .painter!
                  as ContextRingPainter;
          expect(painter.progress, percent / 100);
          expect(
            painter.color,
            percent >= 85
                ? tokens.danger
                : percent >= 65
                ? tokens.warning
                : tokens.accent,
          );
        }
      }
    },
  );
  test(
    'category observations are copied and do not replace measured occupancy',
    () {
      final payload = <String, dynamic>{
        ..._sample,
        'categories': [
          for (final category in _sample['categories'] as List)
            Map<String, dynamic>.from(category as Map),
        ],
        'context_used': 150000,
        'context_percent': 55,
      };
      final value = ContextOccupancy.fromJson(payload)!;
      (payload['categories'] as List).add({
        'id': 'mcp',
        'label': 'MCP',
        'tokens': 800,
      });
      expect(value.used, 150000);
      expect(value.percent, 55);
      expect(value.categories, hasLength(6));
      expect(() => value.categories.clear(), throwsUnsupportedError);
      expect(value.withoutCategories().categories, isEmpty);
      expect(value.withoutCategories().used, 150000);
    },
  );

  test(
    'invalid categories are ignored; a zero conversation is a measurement',
    () {
      final value = ContextOccupancy.fromJson({
        ..._sample,
        'categories': [
          {'id': 'conversation', 'label': 'Conversation', 'tokens': 0},
          {'id': 'skills', 'label': 'Skills', 'tokens': -1},
          {'id': 'rules', 'label': 'Rules', 'tokens': double.infinity},
          {'id': '', 'label': 'Unknown', 'tokens': 12},
          {'id': 'mcp', 'tokens': 12},
        ],
      })!;
      expect(value.categories.single.id, 'conversation');
      expect(value.categories.single.tokens, 0);
    },
  );

  testWidgets(
    'keyboard Escape closes details and refresh remains an owner command',
    (tester) async {
      var refreshes = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: Scaffold(
            body: Center(child: ContextRing(onRefresh: () => refreshes++)),
          ),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(refreshes, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('context-usage-popover')), findsNothing);
    },
  );

  testWidgets('unavailable composition can be retried without a fake zero', (
    tester,
  ) async {
    var retries = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.dark),
        home: Scaffold(
          body: Center(
            child: ContextRing(
              error: 'Couldn’t load the context breakdown.',
              onRefresh: () => retries++,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('context-ring-details')));
    await tester.pumpAndSettle();
    expect(find.text('Couldn’t load the context breakdown.'), findsOneWidget);
    await tester.tap(find.byTooltip('Retry'));
    expect(retries, 2); // Open and explicit Retry each forward the intent.
    expect(find.textContaining('0%'), findsNothing);
  });
}

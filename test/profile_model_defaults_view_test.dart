import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/screens/administration/admin_defaults_page.dart';

import 'support/model_defaults_fixture.dart';

void main() {
  testWidgets(
    'helper picker cannot overwrite an endpoint changed while it is open',
    (tester) async {
      final fixture = ModelDefaultsFixture();
      await tester.pumpWidget(
        MaterialApp(
          home: AdminDefaultsPage(profile: fixture.server.profile('personal')),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('vision'));
      await tester.tap(find.text('vision'));
      await tester.pumpAndSettle();
      // This route-visible field was never represented in the former pending
      // ModelSelection. The server value changes after opening, before Apply.
      fixture.vision['base_url'] = 'https://external.invalid';
      await tester.tap(find.byKey(const Key('admin-model-p-after')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Set helper model'));
      await tester.pumpAndSettle();
      expect(fixture.posts, isEmpty);
      expect(fixture.vision['model'], 'before');
      expect(find.textContaining('changed elsewhere'), findsOneWidget);
      expect(find.text('Pending: p / after'), findsOneWidget);
      expect(find.byTooltip('Discard pending helper change'), findsOneWidget);
    },
  );

  testWidgets(
    'AdminDefaultsPage shows four labeled scope groups with live routing summaries',
    (tester) async {
      final fixture = ModelDefaultsFixture();
      final baseRespond = fixture.override!;
      fixture.override = (method, path, query, body) async {
        if (path == 'config') {
          return {
            'auxiliary': {
              for (final row in fixture.helpers) row['task'] as String: {},
            },
            'fallback_providers': [
              {'provider': 'openrouter', 'model': 'claude-sonnet'},
            ],
            'delegation': {'provider': 'anthropic', 'model': 'claude-haiku'},
            'agent': {'reasoning_effort': 'high', 'service_tier': 'fast'},
          };
        }
        return baseRespond(method, path, query, body);
      };

      await tester.pumpWidget(
        MaterialApp(
          home: AdminDefaultsPage(profile: fixture.server.profile('personal')),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Profile default'), findsOneWidget);
      expect(find.text('Default model'), findsOneWidget);
      expect(find.text('Reasoning and speed'), findsOneWidget);
      expect(find.text('Reasoning: high · Speed: fast'), findsOneWidget);
      expect(find.text('Account access'), findsOneWidget);

      expect(find.text('Fallback chain'), findsOneWidget);
      expect(find.text('Fallback models'), findsOneWidget);
      expect(find.text('1 fallback · openrouter / claude-sonnet'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Subagent model'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Delegation'), findsOneWidget);
      expect(find.text('Subagent model'), findsOneWidget);
      expect(find.text('anthropic / claude-haiku'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Helper models'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Helper models'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

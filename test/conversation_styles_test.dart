import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/conversation_styles.dart';
import 'package:wing/core/screens/administration/admin_personalities_page.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_personalities_session.dart';

import 'support/administration_fixture.dart';

void main() {
  group('ConversationStyles models', () {
    test('exposes exact 14 stock built-in personalities', () {
      expect(builtinPersonalities, hasLength(14));
      expect(
        builtinPersonalities.keys,
        containsAll([
          'helpful',
          'concise',
          'technical',
          'creative',
          'teacher',
          'kawaii',
          'catgirl',
          'pirate',
          'shakespeare',
          'surfer',
          'noir',
          'uwu',
          'philosopher',
          'hype',
        ]),
      );
    });

    test('folds neutral names and validates custom style names', () {
      for (final neutral in ['', '  ', 'none', 'DEFAULT', 'Neutral']) {
        expect(foldPersonalityName(neutral), '');
      }
      expect(foldPersonalityName(' Concise '), 'concise');

      expect(validateCustomStyleName('').isValid, isFalse);
      expect(validateCustomStyleName('none').isValid, isFalse);
      expect(validateCustomStyleName('default').isValid, isFalse);
      expect(validateCustomStyleName('neutral').isValid, isFalse);
      expect(validateCustomStyleName('bad.name').isValid, isFalse);
      expect(validateCustomStyleName('bad name').isValid, isFalse);

      final custom = validateCustomStyleName('Code_Reviewer-1');
      expect(custom.isValid, isTrue);
      expect(custom.folded, 'code_reviewer-1');
      expect(custom.overridesBuiltin, isFalse);

      final override = validateCustomStyleName('Concise');
      expect(override.isValid, isTrue);
      expect(override.folded, 'concise');
      expect(override.overridesBuiltin, isTrue);
    });

    test('decodes agent.personalities over legacy root personalities and preserves structured maps', () {
      final snapshot = ConversationStylesSnapshot.fromConfig({
        'display': {'personality': 'formal'},
        'personalities': {
          'legacy_only': 'Legacy prompt line',
          'formal': 'Old root formal',
        },
        'agent': {
          'personalities': {
            'formal': {
              'system_prompt': 'Use formal business prose.',
              'description': 'Formal advisor',
              'tone': 'measured',
              'style': 'structured',
            },
            'concise': 'Ultra short answers only.',
          },
        },
      });

      expect(snapshot.activeName, 'formal');
      expect(snapshot.customStyles.map((s) => s.name), [
        'concise',
        'formal',
        'legacy_only',
      ]);
      // 14 built-ins minus 1 overridden ('concise') = 13 built-ins remaining.
      expect(snapshot.builtinStyles, hasLength(13));
      expect(snapshot.styleNamed('concise')?.overridesBuiltin, isTrue);
      expect(snapshot.styleNamed('legacy_only')?.isLegacyRoot, isTrue);

      final formal = snapshot.styleNamed('formal')!;
      expect(formal.isStructured, isTrue);
      expect(formal.preview, 'Formal advisor');
      expect(formal.systemPrompt, 'Use formal business prose.');

      final updated = formal.buildUpdatedValue('Updated formal guidance.');
      expect(updated, {
        'system_prompt': 'Updated formal guidance.',
        'description': 'Formal advisor',
        'tone': 'measured',
        'style': 'structured',
      });
    });
  });

  group('ProfilePersonalitiesSession', () {
    test('applies styles, creates custom styles, and preserves structured map fields via PUT /api/config', () async {
      final f = AdministrationFixture();
      f.configs['personal'] = {
        'display': {'personality': ''},
        'agent': {
          'max_turns': 20,
          'personalities': <String, dynamic>{
            'formal': <String, dynamic>{
              'system_prompt': 'Be formal.',
              'tone': 'measured',
              'description': 'Formal tone',
            },
          },
        },
      };

      final session = ProfilePersonalitiesSession(f.server.profile('personal'));
      addTearDown(session.dispose);

      await session.refresh();
      expect(session.state.snapshot?.activeName, '');

      final applyOutcome = await session.applyStyle('technical');
      expect(applyOutcome, PersonalitySaveOutcome.confirmed);
      expect(session.state.snapshot?.activeName, 'technical');
      expect(f.configs['personal']!['display']['personality'], 'technical');
      // Never touches raw config endpoint.
      expect(f.requests.any((r) => r.$2 == 'config/raw'), isFalse);

      // Create new custom style without clobbering existing agent keys.
      final createOutcome = await session.saveCustomStyle(
        name: 'reviewer',
        prompt: 'Review diffs concisely.',
        applyImmediately: true,
      );
      expect(createOutcome, PersonalitySaveOutcome.confirmed);
      expect(session.state.snapshot?.activeName, 'reviewer');
      expect(f.configs['personal']!['agent']['max_turns'], 20);
      expect(
        f.configs['personal']!['agent']['personalities']['reviewer'],
        'Review diffs concisely.',
      );

      // Edit existing structured style: preserves tone & description!
      final editOutcome = await session.saveCustomStyle(
        name: 'formal',
        prompt: 'Be formal and precise.',
      );
      expect(editOutcome, PersonalitySaveOutcome.confirmed);
      expect(f.configs['personal']!['agent']['personalities']['formal'], {
        'system_prompt': 'Be formal and precise.',
        'tone': 'measured',
        'description': 'Formal tone',
      });
    });

    test('detects preflight conflict and surfaces managed-key refusal', () async {
      final f = AdministrationFixture();
      f.configs['personal'] = {
        'display': {'personality': ''},
        'agent': {'personalities': <String, dynamic>{}},
      };

      final session = ProfilePersonalitiesSession(f.server.profile('personal'));
      addTearDown(session.dispose);
      await session.refresh();

      // Simulate concurrent server change to display.personality.
      f.configs['personal']!['display']['personality'] = 'pirate';
      final conflict = await session.applyStyle('concise');
      expect(conflict, PersonalitySaveOutcome.conflict);
      expect(session.state.snapshot?.activeName, 'pirate');
      expect(session.state.actionError, contains('changed elsewhere'));

      // Simulate managed-key HTTP 403 refusal on PUT /api/config.
      f.override = (method, path, query, body) async {
        if (method == 'PUT' && path == 'config') {
          throw const DashboardHttpException(
            403,
            'config',
            responseDetail: 'Key display.personality is managed by policy.',
          );
        }
        return f.send('GET', path, query, body);
      };
      // Use direct fixture delegation without recursion:
      f.override = (method, path, query, body) async {
        if (method == 'PUT' && path == 'config') {
          throw const DashboardHttpException(
            403,
            'config',
            responseDetail: 'Key display.personality is managed by policy.',
          );
        }
        if (path == 'profiles') {
          return {
            'profiles': [
              {'name': 'personal', 'is_default': false, 'display_name': 'personal'},
            ],
          };
        }
        return {
          'display': {'personality': 'pirate'},
          'agent': {'personalities': <String, dynamic>{}},
        };
      };

      final rejected = await session.applyStyle('concise');
      expect(rejected, PersonalitySaveOutcome.rejected);
      expect(
        session.state.actionError,
        'Key display.personality is managed by policy.',
      );
    });
  });

  group('AdminPersonalitiesPage widget', () {
    testWidgets('shows scope banner, 14 built-ins, applies style, creates and edits structured style', (tester) async {
      final f = AdministrationFixture();
      f.configs['personal'] = {
        'display': {'personality': ''},
        'agent': {
          'personalities': <String, dynamic>{
            'advisor': <String, dynamic>{
              'system_prompt': 'Give calm advice.',
              'description': 'Calm strategic advisor',
              'tone': 'steady',
            },
          },
        },
      };

      await tester.pumpWidget(
        MaterialApp(
          home: AdminPersonalitiesPage(profile: f.server.profile('personal')),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Saved for this profile. Takes effect on the next turn. Separate from Identity (SOUL.md) and model defaults.',
        ),
        findsOneWidget,
      );
      expect(find.text('None (default)'), findsOneWidget);
      expect(find.text('Custom styles'), findsOneWidget);
      expect(find.text('advisor'), findsOneWidget);
      expect(find.text('Calm strategic advisor'), findsOneWidget);
      expect(find.text('Built-in styles (14)'), findsOneWidget);

      // Apply built-in 'helpful'.
      await tester.scrollUntilVisible(find.text('helpful'), 120);
      await tester.tap(find.text('helpful'));
      await tester.pumpAndSettle();
      expect(f.configs['personal']!['display']['personality'], 'helpful');

      // Add a new custom style via icon-only '+' button.
      await tester.tap(find.byTooltip('Add conversation style'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('style-name-input')),
        'concise_ops',
      );
      await tester.enterText(
        find.byKey(const ValueKey('style-prompt-input')),
        'Answer with short operational steps.',
      );
      await tester.tap(find.byTooltip('Save style'));
      await tester.pumpAndSettle();

      expect(
        f.configs['personal']!['agent']['personalities']['concise_ops'],
        'Answer with short operational steps.',
      );
      expect(f.configs['personal']!['display']['personality'], 'concise_ops');

      // Scroll back to top and edit structured 'advisor' style.
      await tester.drag(find.byType(ListView), const Offset(0, 500));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit style').first);
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Other structured fields (such as tone, style, or description) will be preserved.',
        ),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('style-prompt-input')),
        'Give calm, direct advice.',
      );
      await tester.tap(find.byTooltip('Save changes'));
      await tester.pumpAndSettle();

      expect(f.configs['personal']!['agent']['personalities']['advisor'], {
        'system_prompt': 'Give calm, direct advice.',
        'description': 'Calm strategic advisor',
        'tone': 'steady',
      });
      expect(tester.takeException(), isNull);
    });
  });
}

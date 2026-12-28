import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/screens/administration/admin_delegation_model_page.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'support/administration_fixture.dart';
import 'support/upstream_capabilities_scenarios.dart';

void main() {
  registerUpstreamCapabilitiesScenarios();

  testWidgets(
    'control reveal observes a later keyboard resize before tapping',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  const SizedBox(height: 900),
                  TextButton(
                    onPressed: () => taps++,
                    child: const Text('Second'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final option = find.text('Second');
      tester.binding.addPostFrameCallback((_) {
        tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      });
      await revealUpstreamControl(tester, option);
      expect(taps, 0);
      await tester.tap(option.hitTestable());
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('control reveal rejects an unreachable target without tapping', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AbsorbPointer(
            child: TextButton(
              onPressed: () => taps++,
              child: const Text('Second'),
            ),
          ),
        ),
      ),
    );
    final started = tester.binding.clock.now();
    await expectLater(
      revealUpstreamControl(tester, find.text('Second')),
      throwsA(isA<TestFailure>()),
    );
    expect(
      tester.binding.clock.now().difference(started),
      const Duration(seconds: 5),
    );
    expect(taps, 0);
  });

  testWidgets(
    'subagent model search stays overflow-free and selectable with keyboard open at 2x text',
    (tester) async {
      tester.view.physicalSize = const Size(411.4, 891.4);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 480);
      addTearDown(tester.view.reset);

      final fixture = AdministrationFixture();
      fixture.configs['personal']!['delegation'] = <String, dynamic>{
        'model': 'old',
        'provider': 'custom',
        'base_url': 'https://example.invalid',
        'api_key': 'synthetic',
        'api_mode': 'chat_completions',
      };
      final profile = fixture.server.profile('personal');

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2.0)),
            child: child!,
          ),
          home: AdminDelegationModelPage(profile: profile),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('delegation-model-search')),
        'second',
      );
      await tester.pumpAndSettle();

      final option = find.descendant(
        of: find.byKey(const Key('delegation-model-example-second')),
        matching: find.text('Second'),
      );
      await revealUpstreamControl(tester, option);
      await tester.tap(option.hitTestable());
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Save subagent model'));
      await tester.pumpAndSettle();

      expect(find.text('example / second'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

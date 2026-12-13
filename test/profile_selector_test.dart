import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/profile_colors.dart';
import 'package:wing/core/services/profile_colors_session.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/theme/profile_colors.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/profile_selector.dart';

void main() {
  testWidgets('long press changes a profile color without selecting it', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final owner = AppPreferences(preferences);
    addTearDown(owner.dispose);
    final colors = ProfileColorsSession(
      preferences: owner,
      connectionIdentity: 'connection-a',
    )..updateProfiles(['work', 'default']);
    addTearDown(colors.dispose);
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.light),
        home: Scaffold(
          body: ProfileSelector(
            profiles: const [
              HermesProfile(name: 'default'),
              HermesProfile(name: 'work', displayName: 'Work'),
            ],
            selectedProfile: 'default',
            onSelected: (name) => selected = name,
            createColors: () => ProfileColorsSession(
              preferences: owner,
              connectionIdentity: 'connection-a',
            ),
          ),
        ),
      ),
    );
    await tester.longPress(find.byKey(const ValueKey('profile-work')));
    await tester.pumpAndSettle();
    expect(selected, isNull);
    expect(find.text('Color for Work'), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-color-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-color-11')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('profile-color-8')));
    await tester.pumpAndSettle();
    expect(
      colors.state.value.profiles['work']!.selected,
      ProfileColorChoice.blue,
    );
    expect(selected, isNull);
    expect(desktopProfileSwatches.length, 12);

    await tester.longPress(find.byKey(const ValueKey('profile-work')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('profile-color-automatic')));
    await tester.pumpAndSettle();
    expect(
      colors.state.value.profiles['work']!.selected,
      ProfileColorChoice.automatic,
    );
    await tester.tap(find.byKey(const ValueKey('profile-work')));
    expect(selected, 'work');
  });

  test(
    'profile colors survive reopening and stay with their connection',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final owner = AppPreferences(preferences);
      addTearDown(owner.dispose);
      ProfileColorsSession reopen(String identity) {
        final session = ProfileColorsSession(
          preferences: owner,
          connectionIdentity: identity,
        )..updateProfiles(['work', 'default']);
        addTearDown(session.dispose);
        return session;
      }

      final first = reopen('connection-a');
      final choice = first.beginChoice('work')!;
      expect(await choice.choose(ProfileColorChoice.lime), isNull);
      choice.dispose();
      expect(
        reopen('connection-a').state.value.profiles['work']!.selected,
        ProfileColorChoice.lime,
      );
      expect(
        reopen('connection-b').state.value.profiles['work']!.selected,
        ProfileColorChoice.automatic,
      );
      expect(
        first.state.value.profiles['default']!.selected,
        ProfileColorChoice.automatic,
      );
      final automatic = first.beginChoice('work')!;
      expect(await automatic.choose(ProfileColorChoice.automatic), isNull);
      automatic.dispose();
      expect(
        reopen('connection-a').state.value.profiles['work']!.selected,
        ProfileColorChoice.automatic,
      );
    },
  );

  testWidgets('selected profile is visible without moving the enclosing page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final owner = AppPreferences(await SharedPreferences.getInstance());
    addTearDown(owner.dispose);
    ProfileColorsSession createColors() => ProfileColorsSession(
      preferences: owner,
      connectionIdentity: 'connection-a',
    );
    final page = ScrollController(initialScrollOffset: 100);
    addTearDown(page.dispose);
    final profiles = List.generate(
      12,
      (i) => HermesProfile(name: 'profile-$i'),
    );
    var selected = 'profile-11';
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.dark),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return SingleChildScrollView(
                controller: page,
                child: Column(
                  children: [
                    const SizedBox(height: 200),
                    ProfileSelector(
                      profiles: profiles,
                      createColors: createColors,
                      selectedProfile: selected,
                      onSelected: (_) {},
                    ),
                    const SizedBox(height: 800),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final name in ['profile-11', 'profile-0']) {
      update(() => selected = name);
      await tester.pumpAndSettle();
      final chip = find.byKey(ValueKey('profile-$name'));
      expect(chip.hitTestable(), findsOneWidget);
      final rect = tester.getRect(chip);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(320));
      expect(page.offset, 100);
    }
    expect(tester.takeException(), isNull);
  });

  const capture = bool.fromEnvironment('CAPTURE_PROFILE_SELECTOR');
  setUpAll(() async {
    if (!capture) return;
    final roboto = File('build/studio-roboto.ttf');
    if (roboto.existsSync()) {
      await (FontLoader('Roboto')
            ..addFont(roboto.readAsBytes().then(ByteData.sublistView)))
          .load();
    }
  });

  for (final brightness in Brightness.values) {
    test(
      'ProfilePillStyle gives selected pills a 2 dp border and dims unselected in ${brightness.name}',
      () {
        final tokens = WingTokens.forBrightness(brightness);
        final selectedDefault = ProfilePillStyle.resolve(
          tokens: tokens,
          profileName: 'default',
          selected: true,
        );
        final unselectedDefault = ProfilePillStyle.resolve(
          tokens: tokens,
          profileName: 'default',
          selected: false,
        );
        final selectedAll = ProfilePillStyle.resolve(
          tokens: tokens,
          profileName: null,
          selected: true,
        );
        final selectedColored = ProfilePillStyle.resolve(
          tokens: tokens,
          profileName: 'butler',
          selected: true,
        );
        final unselectedColored = ProfilePillStyle.resolve(
          tokens: tokens,
          profileName: 'butler',
          selected: false,
        );
        final customSelected = ProfilePillStyle.resolve(
          tokens: tokens,
          profileName: 'default',
          choice: ProfileColorChoice.blue,
          selected: true,
        );

        expect(selectedDefault.borderWidth, 2);
        expect(selectedDefault.foreground, tokens.onSurface);
        expect(unselectedDefault.borderWidth, 1);
        expect(unselectedDefault.foreground.a, lessThan(1));
        expect(selectedAll.foreground, selectedDefault.foreground);
        expect(selectedAll.borderColor, selectedDefault.borderColor);

        expect(selectedColored.borderWidth, 2);
        expect(unselectedColored.borderWidth, 1);
        expect(selectedColored.foreground.a, 1);
        expect(unselectedColored.foreground.a, lessThan(1));
        expect(selectedColored.background.a, greaterThan(unselectedColored.background.a));
        expect(customSelected.foreground, isNot(tokens.onSurface));
        expect(customSelected.borderWidth, 2);
      },
    );

    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'selected profile stands out with bold border and quiet siblings (${brightness.name}, scale $scale)',
        (tester) async {
          tester.view.physicalSize = Size(scale == 1.0 ? 390 : 320, 400);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          SharedPreferences.setMockInitialValues({});
          final owner = AppPreferences(await SharedPreferences.getInstance());
          addTearDown(owner.dispose);
          final focusNode = FocusNode();
          addTearDown(focusNode.dispose);
          final frame = GlobalKey();
          var selected = 'default';
          late StateSetter update;

          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: RepaintBoundary(key: frame, child: child!),
              ),
              home: StatefulBuilder(
                builder: (context, setState) {
                  update = setState;
                  return Scaffold(
                    body: SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ProfileSelector(
                              profiles: const [
                                HermesProfile(name: 'default', isDefault: true),
                                HermesProfile(name: 'butler'),
                                HermesProfile(name: 'client-work'),
                                HermesProfile(name: 'memory-eval'),
                              ],
                              selectedProfile: selected,
                              onSelected: (name) =>
                                  setState(() => selected = name),
                              createColors: () => ProfileColorsSession(
                                preferences: owner,
                                connectionIdentity: 'fixture',
                              ),
                            ),
                            const SizedBox(height: 12),
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 16),
                              child: TextField(
                                decoration: InputDecoration(
                                  hintText: 'Search settings',
                                  prefixIcon: Icon(Icons.search),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          );
          await tester.pumpAndSettle();

          final tokens = WingTokens.forBrightness(brightness);
          for (final active in ['default', 'butler']) {
            update(() => selected = active);
            await tester.pumpAndSettle();

            final activeButton = tester.widget<TextButton>(
              find.byKey(ValueKey('profile-$active')),
            );
            final inactiveName = active == 'default' ? 'butler' : 'default';
            final inactiveButton = tester.widget<TextButton>(
              find.byKey(ValueKey('profile-$inactiveName')),
            );

            final expectedActive = ProfilePillStyle.resolve(
              tokens: tokens,
              profileName: active,
              selected: true,
            );
            final expectedInactive = ProfilePillStyle.resolve(
              tokens: tokens,
              profileName: inactiveName,
              selected: false,
            );

            expect(activeButton.style!.side!.resolve({}), expectedActive.side);
            expect(
              activeButton.style!.foregroundColor!.resolve({}),
              expectedActive.foreground,
            );
            expect(
              activeButton.style!.backgroundColor!.resolve({}),
              expectedActive.background,
            );
            expect(
              inactiveButton.style!.side!.resolve({}),
              expectedInactive.side,
            );
            expect(
              inactiveButton.style!.foregroundColor!.resolve({}),
              expectedInactive.foreground,
            );
            // Keyboard focus keeps the 3 dp primary focus outline.
            final focusedSide = inactiveButton.style!.side!.resolve({
              WidgetState.focused,
            });
            expect(focusedSide?.width, 3);
            expect(
              focusedSide?.color,
              wingTheme(brightness).colorScheme.primary,
            );

            expect(
              tester.getSize(find.byKey(const ValueKey('profile-selector'))).height,
              greaterThanOrEqualTo(48),
            );
            expect(tester.takeException(), isNull);

            if (capture) {
              await tester.runAsync(() async {
                final image =
                    await (frame.currentContext!.findRenderObject()!
                            as RenderRepaintBoundary)
                        .toImage();
                final bytes = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                final file = File(
                  'build/design-previews/profile-selector/native/selector-${brightness.name}-$scale-$active.png',
                );
                file.parent.createSync(recursive: true);
                await file.writeAsBytes(bytes!.buffer.asUint8List());
                image.dispose();
              });
            }
          }
        },
      );
    }
  }
}

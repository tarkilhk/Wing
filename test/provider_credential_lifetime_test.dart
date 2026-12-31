import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/screens/administration/admin_navigation.dart';
import 'package:wing/core/screens/administration/admin_provider_credentials.dart';
import 'package:wing/core/services/server_connection_status.dart';
import 'package:wing/core/services/administration_repository.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/server_connection_label.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/workspace_picker.dart';
import 'package:wing/core/widgets/workspace_profile_navigation.dart';
import 'support/administration_fixture.dart';

void main() {
  setUpAll(() async {
    if (!_captureEnabled) return;
    const path = String.fromEnvironment('CAPTURE_FONT_DIR');
    Future<void> loadFont(String family, List<String> candidates) async {
      final loader = FontLoader(family);
      var added = false;
      for (final rel in candidates) {
        final file = File('$path/$rel');
        if (file.existsSync()) {
          loader.addFont(
            Future.value(ByteData.sublistView(file.readAsBytesSync())),
          );
          added = true;
        }
      }
      if (added) {
        await loader.load();
      }
    }

    await loadFont('Roboto', [
      'Roboto-Regular.ttf',
      'Roboto/Roboto-Regular.ttf',
      'Roboto/Roboto-Medium.ttf',
      'Roboto/Roboto-Bold.ttf',
    ]);
    await loadFont('MaterialIcons', ['MaterialIcons-Regular.otf']);
    await loadFont('monospace', [
      'Roboto_Mono/RobotoMono-Regular.ttf',
      'Roboto_Mono/RobotoMono-Medium.ttf',
      'Roboto_Mono/RobotoMono-Bold.ttf',
    ]);
  });
  for (final initiallyStored in [false, true]) {
    testWidgets('picker reloads credential baseline from $initiallyStored', (
      tester,
    ) async {
      final fixture = _CredentialFixture(initiallyStored: initiallyStored);
      await _openCredential(tester, fixture);
      expect(
        find.text('Remove stored credential'),
        initiallyStored ? findsOneWidget : findsNothing,
      );
      await _chooseProfile(tester, 'work');
      expect(find.text('Server A / work'), findsOneWidget);
      expect(
        find.text('Remove stored credential'),
        initiallyStored ? findsNothing : findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), 'synthetic-new-key');
      await tester.pump();
      await tester.tap(find.byTooltip('Save credential'));
      await tester.pumpAndSettle();
      final writes = fixture.requests.where((r) => r.$1 == 'PUT');
      expect(writes, hasLength(1));
      expect(writes.single.$3['profile'], 'work');
      expect(find.textContaining('stored key state changed'), findsNothing);
      expect(find.text('Add service key'), findsOneWidget);
    });
  }

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets('credential preparation ${brightness.name} $scale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewInsets);
        final fixture = _CredentialFixture(
        keyName: 'OPENAI_API_KEY',
        providerLabel: 'OpenAI',
        description: 'OpenAI API key for GPT and speech models.',
        url: 'https://platform.openai.com/api-keys',
      );
        final initial = Completer<Map<String, dynamic>>();
        final retry = Completer<Map<String, dynamic>>();
        fixture.envRead = (profile, count) => count == 1
            ? Future.value(_metadata(false))
            : count == 2
            ? initial.future
            : retry.future;
        await _openCredential(
          tester,
          fixture,
          brightness: brightness,
          scale: scale,
          settle: false,
        );
        // The destination exists on its first frame, before metadata completes.
        expect(find.byType(AdminSecretPage), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AdminSecretPage),
            matching: find.byType(TextField),
          ),
          findsNothing,
        );
        await _frames(tester);
        _expectLoading();
        final prefix = '${brightness.name}-${scale.toInt()}';
        await _capture(tester, '$prefix-loading');
        initial.completeError(
          const AdministrationFailure('Cannot load credentials.'),
        );
        await tester.pumpAndSettle();
        expect(find.text('Cannot load credentials.'), findsOneWidget);
        expect(find.byType(StudioLoading), findsNothing);
        await _capture(tester, '$prefix-error');
        await tester.tap(find.byTooltip('Retry'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1250));
        await tester.pump();
        _expectLoading();
        retry.complete(_metadata(true));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Remove stored credential'),
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Remove stored credential'), findsOneWidget);
        expect(find.byType(StudioLoading), findsNothing);
        await _capture(tester, '$prefix-ready');
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        await tester.enterText(find.byType(TextField), 'synthetic-new-key');
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.byTooltip('Save credential')).bottom,
          lessThanOrEqualTo(844 - 260),
        );
        expect(
          tester.getSize(find.byTooltip('Save credential')).shortestSide,
          greaterThanOrEqualTo(48),
        );
        await _capture(tester, '$prefix-keyboard');
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('late metadata cannot republish after another picker selection', (
    tester,
  ) async {
    final fixture = _CredentialFixture();
    final old = Completer<Map<String, dynamic>>();
    await _openCredential(tester, fixture);
    fixture.envRead = (profile, _) =>
        profile == 'work' ? old.future : Future.value(_metadata(false));
    await _chooseProfile(tester, 'work', settle: false);
    await _frames(tester);
    _expectLoading();
    expect(find.byType(TextField), findsNothing);
    await _chooseProfile(tester, 'personal');
    expect(find.text('Server A / personal'), findsOneWidget);
    old.complete(_metadata(true));
    await tester.pumpAndSettle();
    expect(find.text('Remove stored credential'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaving held preparation retires its error and actions', (
    tester,
  ) async {
    final fixture = _CredentialFixture();
    final held = Completer<Map<String, dynamic>>();
    fixture.envRead = (_, count) =>
        count == 1 ? Future.value(_metadata(false)) : held.future;
    await _openCredential(tester, fixture, settle: false);
    await _frames(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    held.completeError(const AdministrationFailure('Retired metadata error'));
    await tester.pumpAndSettle();
    expect(find.text('Add service key'), findsOneWidget);
    expect(find.text('Retired metadata error'), findsNothing);
    expect(find.byType(AdminSecretPage), findsNothing);
    expect(fixture.requests.where((r) => r.$1 != 'GET'), isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final unavailable in ['missing', 'managed', 'custom']) {
    testWidgets('$unavailable credential never admits an editor', (
      tester,
    ) async {
      final fixture = _CredentialFixture(
        keyName: 'OPENAI_API_KEY',
        providerLabel: 'OpenAI',
        description: 'OpenAI API key for GPT and speech models.',
        url: 'https://platform.openai.com/api-keys',
      );
      fixture.envRead = (_, count) async => count == 1
          ? _metadata(false)
          : unavailable == 'missing'
          ? {}
          : {
              'EXAMPLE_API_KEY': {
                'is_set': true,
                'channel_managed': unavailable == 'managed',
                'category': unavailable == 'custom' ? 'custom' : 'api_keys',
                'provider_label': 'Example',
              },
            };
      await _openCredential(tester, fixture);
      expect(find.text('This credential is unavailable.'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.byTooltip('Save credential'), findsNothing);
      expect(find.text('Remove stored credential'), findsNothing);
      expect(fixture.requests.where((r) => r.$1 != 'GET'), isEmpty);
    });
  }

  testWidgets(
    'direct owner changes retire the draft but equivalent owners do not',
    (tester) async {
      final a = _CredentialFixture();
      final b = _CredentialFixture(initiallyStored: true);
      Future<void> show(
        AdministrationFixture fixture,
        String profile, {
        String name = 'EXAMPLE_API_KEY',
      }) async {
        await tester.pumpWidget(
          MaterialApp(
            home: AdminSecretPage(
              profile: fixture.server.profile(profile),
              name: name,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(a, 'personal');
      await tester.enterText(find.byType(TextField), 'synthetic-draft');
      await show(a, 'personal');
      expect(find.text('synthetic-draft'), findsOneWidget);
      await show(b, 'personal');
      expect(find.text('synthetic-draft'), findsNothing);
      expect(find.text('Remove stored credential'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'synthetic-other-draft');
      await show(b, 'work');
      expect(find.text('synthetic-other-draft'), findsNothing);
      expect(find.text('Remove stored credential'), findsNothing);
      await show(b, 'work', name: 'DIFFERENT_API_KEY');
      expect(find.byType(TextField), findsNothing);
      expect(find.text('This credential is unavailable.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('retired credential editor cannot write after held membership', (
    tester,
  ) async {
    final fixture = AdministrationFixture();
    final held = Completer<Map<String, dynamic>>();
    final entered = Completer<void>();
    fixture.override = (method, path, query, body) async {
      if (path == 'env') {
        return {
          'EXAMPLE_API_KEY': {
            'is_set': false,
            'channel_managed': false,
            'category': 'api_keys',
            'provider_label': 'Example',
          },
        };
      }
      if (path == 'profiles') {
        entered.complete();
        return held.future;
      }
      if (path == 'profiles/active') {
        return {'current': 'personal', 'active': 'personal'};
      }
      return {'ok': true, 'key': 'EXAMPLE_API_KEY'};
    };
    await tester.pumpWidget(
      MaterialApp(
        home: AdminSecretPage(
          profile: fixture.server.profile('personal'),
          name: 'EXAMPLE_API_KEY',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'synthetic-new-key');
    await tester.pump();
    await tester.tap(find.byTooltip('Save credential'));
    await tester.pump();
    expect(entered.isCompleted, true);
    await tester.pumpWidget(const SizedBox.shrink());
    held.complete({
      'profiles': [
        {'name': 'personal'},
      ],
    });
    await tester.pumpAndSettle();
    expect(fixture.requests.where((request) => request.$1 == 'PUT'), isEmpty);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'eye icon toggles visibility, card footer stays anchored, and live key testing works',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);

      final fixture = _CredentialFixture(
        keyName: 'OPENAI_API_KEY',
        providerLabel: 'OpenAI',
        description: 'OpenAI API key for GPT and speech models.',
        url: 'https://platform.openai.com/api-keys',
      );
      var validateCalls = 0;
      Completer<Map<String, dynamic>>? validateGate;
      Map<String, dynamic> validateResponse = {
        'ok': true,
        'reachable': true,
        'message': '',
      };
      fixture.validateRead = (body) {
        validateCalls++;
        if (validateGate case final gate?) {
          return gate.future;
        }
        return Future.value(validateResponse);
      };

      await _openCredential(
        tester,
        fixture,
        brightness: Brightness.dark,
        tapLabel: 'OpenAI',
      );

      // Provider label in AppBar, exact env var in mono inside card.
      expect(find.text('OpenAI'), findsOneWidget);
      expect(find.text('OPENAI_API_KEY'), findsOneWidget);

      // Card footer sits directly beneath the card, not detached at bottom edge.
      final cardRect = tester.getRect(
        find.byKey(const ValueKey('credential-editor-card')),
      );
      final saveRect = tester.getRect(find.byTooltip('Save credential'));
      expect(saveRect.bottom, lessThanOrEqualTo(cardRect.bottom));
      expect(cardRect.bottom, lessThan(600));

      // Obscured by default; eye icon toggles reveal and back with 48dp target.
      final eyeFinder = find.byKey(
        const ValueKey('credential-visibility-toggle'),
      );
      expect(tester.getSize(eyeFinder).shortestSide, greaterThanOrEqualTo(48));
      expect(
        tester.widget<TextField>(find.byType(TextField)).obscureText,
        isTrue,
      );
      expect(find.byTooltip('Show credential'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'sk-proj-demo-1234567890');
      await tester.pump();
      await tester.tap(eyeFinder);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).obscureText,
        isFalse,
      );
      expect(find.byTooltip('Hide credential'), findsOneWidget);

      // Held Test key shows immediate component spinner without header Wing
      // and blocks repeat taps until settled.
      final testButton = find.byKey(const ValueKey('credential-test-button'));
      final gate = Completer<Map<String, dynamic>>();
      validateGate = gate;
      await tester.tap(testButton);
      await tester.pump();
      expect(
        find.descendant(
          of: testButton,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(find.byType(StudioLoading), findsNothing);
      await tester.tap(testButton);
      await tester.pump();
      expect(validateCalls, 1);

      gate.complete(validateResponse);
      validateGate = null;
      await tester.pumpAndSettle();
      expect(find.text('Key verified'), findsOneWidget);

      // Editing the key clears the verified strip immediately.
      await tester.enterText(find.byType(TextField), 'sk-proj-edited-0000');
      await tester.pumpAndSettle();
      expect(find.text('Key verified'), findsNothing);

      // Rejected key displays the discreet error strip while keeping Save usable.
      validateResponse = {
        'ok': false,
        'reachable': true,
        'message': 'That API key was rejected. Double-check it and try again.',
      };
      await tester.tap(testButton);
      await tester.pumpAndSettle();
      expect(
        find.text('That API key was rejected. Double-check it and try again.'),
        findsOneWidget,
      );
      final saveButton = find.ancestor(
        of: find.byTooltip('Save credential'),
        matching: find.byType(IconButton),
      );
      expect(tester.widget<IconButton>(saveButton).onPressed, isNotNull);

      // Hide again via eye icon.
      await tester.tap(eyeFinder);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).obscureText,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'held removal confirmation stays mounted with progress and recovers on failure',
    (tester) async {
      final fixture = _CredentialFixture(initiallyStored: true);
      var deleteGate = Completer<Map<String, dynamic>>();
      var failDelete = true;
      fixture.deleteRead = (profile, body) => deleteGate.future;

      await _openCredential(tester, fixture, brightness: Brightness.dark);
      await tester.tap(find.text('Remove stored credential'));
      await tester.pumpAndSettle();
      expect(find.text('Remove saved key?'), findsOneWidget);

      await tester.tap(find.byTooltip('Remove'));
      await tester.pump();
      // Dialog stays mounted on frame 0 with busy progress in confirm button.
      expect(find.text('Remove saved key?'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byTooltip('Remove'),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );

      // Explicit rejection keeps dialog open with inline error for retry.
      deleteGate.complete({'ok': false, 'key': 'EXAMPLE_API_KEY'});
      await tester.pumpAndSettle();
      expect(find.text('Remove saved key?'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Credential change was not confirmed.'),
        ),
        findsOneWidget,
      );

      // Retry succeeds and pops both dialog and editor.
      failDelete = false;
      deleteGate = Completer<Map<String, dynamic>>();
      await tester.tap(find.byTooltip('Remove'));
      await tester.pump();
      if (!failDelete) {
        fixture.stored['personal'] = false;
        deleteGate.complete({'ok': true, 'key': 'EXAMPLE_API_KEY'});
      }
      await tester.pumpAndSettle();
      expect(find.text('Remove saved key?'), findsNothing);
      expect(find.byType(AdminSecretPage), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in const [Brightness.dark, Brightness.light]) {
    for (final scale in const [1.0, 2.0]) {
      testWidgets(
        'credential editor visual matrix ${brightness.name} $scale',
        (tester) async {
          tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetViewInsets);

          final fixture = _CredentialFixture(
            initiallyStored: false,
            keyName: 'OPENAI_API_KEY',
            providerLabel: 'OpenAI',
            description: 'OpenAI API key for GPT and speech models.',
            url: 'https://platform.openai.com/api-keys',
          );
          var validateResult = {
            'ok': true,
            'reachable': true,
            'message': '',
          };
          fixture.validateRead = (body) => Future.value(validateResult);

          await _openCredential(
            tester,
            fixture,
            brightness: brightness,
            scale: scale,
            tapLabel: 'OpenAI',
          );
          final tag = '${brightness.name}-${scale.toInt()}x';
          await _capture(tester, 'redesign-$tag-empty');

          // Enter key, reveal it, verify it.
          await tester.enterText(
            find.byType(TextField),
            'sk-proj-9kX2mN7pQ4rT8vW1yZ3aB5cD',
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('credential-visibility-toggle')),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('credential-test-button')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Key verified'), findsOneWidget);
          await _capture(tester, 'redesign-$tag-verified');

          // Open keyboard and assert footer remains above keyboard.
          tester.view.viewInsets = const FakeViewPadding(bottom: 260);
          await tester.pumpAndSettle();
          expect(
            tester.getRect(find.byTooltip('Save credential')).bottom,
            lessThanOrEqualTo(844 - 260),
          );
          expect(
            tester.getSize(find.byTooltip('Save credential')).shortestSide,
            greaterThanOrEqualTo(48),
          );
          await _capture(tester, 'redesign-$tag-keyboard');

          // Rejected state.
          tester.view.viewInsets = FakeViewPadding.zero;
          validateResult = {
            'ok': false,
            'reachable': true,
            'message':
                'That API key was rejected. Double-check it and try again.',
          };
          await tester.tap(
            find.byKey(const ValueKey('credential-test-button')),
          );
          await tester.pumpAndSettle();
          await _capture(tester, 'redesign-$tag-rejected');

          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}

class _CredentialFixture extends AdministrationFixture {
  _CredentialFixture({
    bool initiallyStored = false,
    this.keyName = 'EXAMPLE_API_KEY',
    this.providerLabel = 'Example',
    this.description,
    this.url,
  }) : stored = {'personal': initiallyStored, 'work': !initiallyStored};
  final Map<String, bool> stored;
  final String keyName;
  final String providerLabel;
  final String? description;
  final String? url;
  final _reads = <String, int>{};
  Future<Map<String, dynamic>> Function(String profile, int count)? envRead;
  Future<Map<String, dynamic>> Function(Map<String, dynamic>? body)?
  validateRead;
  Future<Map<String, dynamic>> Function(
    String profile,
    Map<String, dynamic>? body,
  )?
  deleteRead;

  @override
  Future<Map<String, dynamic>> send(
    String method,
    String path,
    Map<String, String> query,
    Map<String, dynamic>? body,
  ) async {
    if (path == 'providers/validate' && validateRead != null) {
      requests.add((method, path, {...query}, body));
      return validateRead!(body);
    }
    if (path != 'env') return super.send(method, path, query, body);
    requests.add((method, path, {...query}, body));
    final profile = query['profile']!;
    if (method == 'DELETE' && deleteRead != null) {
      return deleteRead!(profile, body);
    }
    if (method != 'GET') {
      stored[profile] = method == 'PUT';
      return {'ok': true, 'key': body?['key'] ?? keyName};
    }
    final count = _reads.update(
      profile,
      (value) => value + 1,
      ifAbsent: () => 1,
    );
    return envRead?.call(profile, count) ??
        _metadata(
          stored[profile]!,
          keyName: keyName,
          providerLabel: providerLabel,
          description: description,
          url: url,
        );
  }
}

Map<String, dynamic> _metadata(
  bool stored, {
  String keyName = 'EXAMPLE_API_KEY',
  String providerLabel = 'Example',
  String? description,
  String? url,
}) => {
  keyName: {
    'is_set': stored,
    'channel_managed': false,
    'category': 'api_keys',
    'provider_label': providerLabel,
    'description': ?description,
    'url': ?url,
  },
};

Future<void> _openCredential(
  WidgetTester tester,
  AdministrationFixture fixture, {
  Brightness brightness = Brightness.light,
  double scale = 1,
  bool settle = true,
  String tapLabel = 'Example',
}) async {
  final navigation = WorkspaceProfileNavigation();
  final status = ServerConnectionStatus('Fixture server');
  addTearDown(navigation.dispose);
  addTearDown(status.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: wingTheme(brightness),
      builder: (context, child) => RepaintBoundary(
        key: const ValueKey('credential-frame'),
        child: MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
      ),
      home: ServerConnectionScope(
        status: status,
        profileNavigation: navigation,
        onPickWorkspace: (anchor, {required mode}) async {
          final choice = await showWorkspacePicker(
            anchor,
            connections: [],
            connectionId: 'fixture',
            profiles: const [
              HermesProfile(name: 'personal'),
              HermesProfile(name: 'work'),
            ],
            profileName: navigation.profileName ?? 'personal',
            busy: false,
            mode: mode,
          );
          if (choice?.kind == WorkspaceChoiceKind.profile &&
              choice?.id != null) {
            await navigation.switchTo(choice!.id!, () async => true);
          }
        },
        child: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => adminPushProfile(
                context,
                fixture.server.profile('personal'),
                (_, profile) => AdminServiceKeyCatalog(profile: profile),
              ),
              child: const Text('Open catalog'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open catalog'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(tapLabel));
  // Navigator installs and lays out the route offstage before its first paint.
  await tester.pump();
  await tester.pump();
  if (settle) await tester.pumpAndSettle();
}

Future<void> _chooseProfile(
  WidgetTester tester,
  String name, {
  bool settle = true,
}) async {
  await tester.tap(find.byKey(const ValueKey('workspace-picker-target')));
  await _frames(tester);
  await tester.tap(find.byKey(ValueKey('workspace-profile-$name')));
  await tester.pump();
  if (settle) await tester.pumpAndSettle();
}

Future<void> _frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

void _expectLoading() {
  expect(
    find.byWidgetPredicate(
      (w) => w is StudioLoading && w.label == 'Loading credential',
    ),
    findsOneWidget,
  );
}

const _captureEnabled = bool.fromEnvironment('CAPTURE_CREDENTIALS');
Future<void> _capture(WidgetTester tester, String name) async {
  if (!_captureEnabled) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('credential-frame')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final target = File('build/design-previews/credential-profile/$name.png');
    target.parent.createSync(recursive: true);
    await target.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

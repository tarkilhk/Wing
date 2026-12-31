import 'package:wing/core/models/settings_edit.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/screens/administration/admin_speech_synthesis_page.dart';
import 'package:wing/core/screens/administration/admin_provider_credentials.dart';
import 'package:wing/core/services/voice_sample.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/studio_operation_banner.dart';
import 'package:wing/core/widgets/studio_select.dart';
import 'package:wing/core/screens/administration/admin_voice_routes.dart';
import 'package:wing/core/theme/profile_workspace_theme.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'support/profile_voice_fixture.dart';
import 'support/pull_refresh_helper.dart';
import 'support/voice_fixture.dart';

void main() {
  const frame = Key('profile-voice-frame');
  const capture = bool.fromEnvironment('VOICE_REVIEW');
  setUpAll(() async {
    if (!capture) return;
    const path = String.fromEnvironment('CAPTURE_FONT_DIR');
    for (final entry in {
      'Roboto': 'Roboto-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      await (FontLoader(entry.key)..addFont(
            Future.value(
              ByteData.sublistView(
                File('$path/${entry.value}').readAsBytesSync(),
              ),
            ),
          ))
          .load();
    }
  });
  Future<void> show(
    WidgetTester tester,
    ProfileVoiceFixture f,
    VoiceDeviceFixture device, {
    Brightness brightness = Brightness.light,
    WorkspaceAccent accent = WorkspaceAccent.teal,
    double scale = 1,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(
          brightness,
          accent: brightness == Brightness.dark ? accent.dark : accent.light,
        ),
        home: RepaintBoundary(
          key: frame,
          child: MediaQuery(
            data: MediaQueryData(
              size: tester.view.physicalSize / tester.view.devicePixelRatio,
              textScaler: TextScaler.linear(scale),
            ),
            child: profileSpeechSynthesisPage(
              f.server.profile('personal'),
              device: device,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> reveal(WidgetTester tester, Finder target) async {
    await tester.scrollUntilVisible(
      target,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
    await tester.pumpAndSettle();
  }

  Future<void> chooseVoice(WidgetTester tester, String name) async {
    final selector = find.byWidgetPredicate(
      (widget) =>
          widget is InputDecorator && widget.decoration.labelText == 'Voice',
    );
    await reveal(tester, selector);
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text(name).last,
      180,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(name).last);
  }

  Future<void> captureFrame(WidgetTester tester, String name) async {
    if (!capture) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(frame),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory('build/vanilla-voice-review').createSync(recursive: true);
      await File(
        'build/vanilla-voice-review/$name.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets(
    'selection autosaves before Play and Stop controls native playback',
    (tester) async {
      final f = ProfileVoiceFixture()..writeGate = Completer();
      final device = VoiceDeviceFixture()..playbackDelay = Completer();
      addTearDown(device.stream.close);
      await show(tester, f, device);
      expect(find.text('Save'), findsNothing);
      expect(find.text(voiceSampleText), findsNothing);
      expect(find.text('Saved'), findsNothing);
      await chooseVoice(tester, 'Jenny');
      await tester.pump();
      expect(find.text('Saving…'), findsOneWidget);
      expect(
        tester
            .widget<StudioSelect<String>>(find.byType(StudioSelect<String>))
            .onChanged,
        isNull,
      );
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Play'))
            .onPressed,
        isNull,
      );
      f.writeGate!.complete();
      await tester.pumpAndSettle();
      expect(
        setting(f.configs['personal']!, 'tts.edge.voice'),
        'en-US-JennyNeural',
      );
      await Scrollable.ensureVisible(
        tester.element(find.text('Play')),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Play'));
      await tester.pumpAndSettle();
      expect(device.calls, contains('play'));
      expect(device.calls, isNot(contains('speak')));
      expect(f.requests.singleWhere((r) => r.$2 == 'audio/speak').$4, {
        'text': voiceSampleText,
      });
      expect(find.text('Stop'), findsOneWidget);
      await tester.tap(find.text('Stop'));
      await tester.pumpAndSettle();
      expect(device.playing, isNull);
      device.playbackDelay!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Play'), findsOneWidget);
    },
  );

  for (final cancellation in ['stop', 'select', 'background', 'leave']) {
    testWidgets('$cancellation discards late synthesis', (tester) async {
      final f = ProfileVoiceFixture()..audioGate = Completer();
      final device = VoiceDeviceFixture();
      addTearDown(device.stream.close);
      await show(tester, f, device);
      await tester.tap(find.text('Play'));
      await tester.pumpAndSettle();
      expect(find.text('Preparing audio…'), findsOneWidget);
      switch (cancellation) {
        case 'stop':
          await tester.tap(find.text('Stop'));
        case 'select':
          await chooseVoice(tester, 'Jenny');
        case 'background':
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        case 'leave':
          await tester.pumpWidget(const SizedBox());
      }
      await tester.pumpAndSettle();
      f.audioGate!.complete(f.audio);
      await tester.pumpAndSettle();
      expect(device.calls, isNot(contains('play')));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
  }

  testWidgets('failed autosave requires refresh and retains confirmed voice', (
    tester,
  ) async {
    final f = ProfileVoiceFixture()..reject = true;
    final device = VoiceDeviceFixture();
    addTearDown(device.stream.close);
    await show(tester, f, device);
    await chooseVoice(tester, 'Jenny');
    await tester.pumpAndSettle();
    expect(
      find.text('Save not confirmed. Refresh before trying again.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Play'))
          .onPressed,
      isNull,
    );
    expect(
      setting(f.configs['personal']!, 'tts.edge.voice'),
      'en-US-AriaNeural',
    );
    f.reject = false;
    await pullToRefresh(tester, settle: true);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Play'))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('custom IDs autosave and ElevenLabs voices come from account', (
    tester,
  ) async {
    final f = ProfileVoiceFixture();
    setSetting(f.configs['personal']!, 'tts.provider', 'elevenlabs');
    final device = VoiceDeviceFixture();
    addTearDown(device.stream.close);
    await show(tester, f, device);
    expect(find.text('Narrator'), findsOneWidget);
    await reveal(tester, find.text('Advanced'));
    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    final field = find.widgetWithText(TextField, 'Voice ID');
    await reveal(tester, field);
    await tester.enterText(field, 'account-voice-123');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      setting(f.configs['personal']!, 'tts.elevenlabs.voice_id'),
      'account-voice-123',
    );
    await chooseVoice(tester, 'Storyteller');
    await tester.pumpAndSettle();
    expect(
      setting(f.configs['personal']!, 'tts.elevenlabs.voice_id'),
      'custom-b',
    );
  });

  testWidgets('administration opens the combined editor without a voice page', (
    tester,
  ) async {
    final f = ProfileVoiceFixture();
    final device = VoiceDeviceFixture();
    addTearDown(device.stream.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.light),
        home: profileVoicePage(f.server.profile('personal'), device: device),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Profile voice'), findsNothing);
    expect(find.text('Live voice (GPT-Live)'), findsOneWidget);
    expect(find.byIcon(Icons.call_outlined), findsOneWidget);
    expect(find.byIcon(Icons.graphic_eq), findsNothing);
    await tester.tap(find.text('Speech synthesis provider'));
    await tester.pumpAndSettle();
    expect(find.byType(AdminSpeechSynthesisPage), findsOneWidget);
    expect(find.text('Aria'), findsOneWidget);
    expect(find.text(voiceSampleText), findsNothing);
  });

  testWidgets(
    'administration GPT-Live settings use auth-aware dropdowns for voice and model',
    (tester) async {
      final f = ProfileVoiceFixture();
      setSetting(f.configs['personal']!, 'voice.gpt_live.auth', 'subscription');
      setSetting(f.configs['personal']!, 'voice.gpt_live.voice', 'cedar');
      setSetting(f.configs['personal']!, 'voice.gpt_live.model', 'gpt-live-1.1');
      setSetting(f.configs['personal']!, 'voice.gpt_live.instructions', '');
      setSetting(f.configs['personal']!, 'voice.greeting', true);
      final device = VoiceDeviceFixture();
      addTearDown(device.stream.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: profileVoicePage(f.server.profile('personal'), device: device),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Live voice (GPT-Live)'));
      await tester.pumpAndSettle();

      // Account, Voice, and Model are all StudioSelect dropdowns (no raw text input for voice/model).
      expect(find.byType(StudioSelect<String>), findsNWidgets(3));
      expect(find.text('ChatGPT subscription'), findsWidgets);
      expect(find.text('Cedar (not used by ChatGPT)'), findsWidgets);
      expect(find.text('gpt-live-1.1-codex (fixed)'), findsWidgets);

      // Switch to OpenAI API key -> Model unlocks and Voice shows API catalog.
      await tester.tap(find.text('ChatGPT subscription').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('OpenAI API key').last);
      await tester.pumpAndSettle();
      expect(find.text('gpt-live-1.1'), findsWidgets);

      // Pick Marin from the Voice dropdown and gpt-live-1.2 from Model.
      await tester.tap(find.text('Cedar').first);
      await tester.pumpAndSettle();
      expect(find.text('Aabha (Indian English)'), findsWidgets);
      await tester.tap(find.text('Marin').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('gpt-live-1.1').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('gpt-live-1.2').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Save changes'));
      await tester.pumpAndSettle();
      expect(setting(f.configs['personal']!, 'voice.gpt_live.auth'), 'api_key');
      expect(setting(f.configs['personal']!, 'voice.gpt_live.voice'), 'marin');
      expect(
        setting(f.configs['personal']!, 'voice.gpt_live.model'),
        'gpt-live-1.2',
      );
    },
  );

  testWidgets(
    'administration GPT-Live voice picker saves 1.2 regional API voices and keeps them out of ChatGPT catalog',
    (tester) async {
      final f = ProfileVoiceFixture();
      setSetting(f.configs['personal']!, 'voice.gpt_live.auth', 'api_key');
      setSetting(f.configs['personal']!, 'voice.gpt_live.voice', 'bailin');
      setSetting(f.configs['personal']!, 'voice.gpt_live.model', 'gpt-live-1.2');
      setSetting(f.configs['personal']!, 'voice.gpt_live.instructions', '');
      setSetting(f.configs['personal']!, 'voice.greeting', true);
      final device = VoiceDeviceFixture();
      addTearDown(device.stream.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: profileVoicePage(f.server.profile('personal'), device: device),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Live voice (GPT-Live)'));
      await tester.pumpAndSettle();

      // Regional 1.2 voice is recognized as a catalog voice (no custom input).
      expect(find.text('Bailin (Mandarin)'), findsWidgets);
      expect(
        find.byKey(const ValueKey('setting:voice.gpt_live.voice:custom')),
        findsNothing,
      );

      // Switching to auto annotates the regional voice with API / Nous.
      await tester.tap(find.text('OpenAI API key').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Auto').last);
      await tester.pumpAndSettle();
      expect(find.text('Bailin (Mandarin) · API / Nous'), findsWidgets);

      // Switching to subscription auto-resets the API-only voice to Default (Sol).
      await tester.tap(find.text('Auto').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('ChatGPT subscription').last);
      await tester.pumpAndSettle();
      expect(find.text('Default (Sol)'), findsWidgets);
      expect(find.text('Bailin (not used by ChatGPT)'), findsNothing);

      await tester.tap(find.byTooltip('Save changes'));
      await tester.pumpAndSettle();
      expect(
        setting(f.configs['personal']!, 'voice.gpt_live.auth'),
        'subscription',
      );
      expect(setting(f.configs['personal']!, 'voice.gpt_live.voice'), '');
    },
  );

  testWidgets(
    'switching GPT-Live auth from subscription to API key auto-resets ChatGPT-only voice',
    (tester) async {
      final f = ProfileVoiceFixture();
      setSetting(f.configs['personal']!, 'voice.gpt_live.auth', 'subscription');
      setSetting(f.configs['personal']!, 'voice.gpt_live.voice', 'sol');
      setSetting(f.configs['personal']!, 'voice.gpt_live.model', 'gpt-live-1.2');
      setSetting(f.configs['personal']!, 'voice.gpt_live.instructions', '');
      setSetting(f.configs['personal']!, 'voice.greeting', true);
      final device = VoiceDeviceFixture();
      addTearDown(device.stream.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: profileVoicePage(f.server.profile('personal'), device: device),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Live voice (GPT-Live)'));
      await tester.pumpAndSettle();
      expect(find.text('Sol'), findsWidgets);

      await tester.tap(find.text('ChatGPT subscription').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('OpenAI API key').last);
      await tester.pumpAndSettle();
      expect(find.text('Default (Cedar)'), findsWidgets);
      expect(find.text('Sol (ChatGPT only)'), findsNothing);

      await tester.tap(find.byTooltip('Save changes'));
      await tester.pumpAndSettle();
      expect(setting(f.configs['personal']!, 'voice.gpt_live.auth'), 'api_key');
      expect(setting(f.configs['personal']!, 'voice.gpt_live.voice'), '');
    },
  );

  testWidgets(
    'administration GPT-Live settings support custom voice ID and fit 320dp at 200 percent text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final f = ProfileVoiceFixture();
      setSetting(f.configs['personal']!, 'voice.gpt_live.auth', 'api_key');
      setSetting(f.configs['personal']!, 'voice.gpt_live.voice', '');
      setSetting(f.configs['personal']!, 'voice.gpt_live.model', '');
      setSetting(f.configs['personal']!, 'voice.gpt_live.instructions', '');
      setSetting(f.configs['personal']!, 'voice.greeting', true);
      final device = VoiceDeviceFixture();
      addTearDown(device.stream.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2.0)),
            child: child!,
          ),
          home: profileVoicePage(f.server.profile('personal'), device: device),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Live voice (GPT-Live)'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('setting:voice.gpt_live.voice:custom')), findsNothing);

      // Selecting Custom voice ID reveals the custom ID text field and saves it.
      await tester.ensureVisible(find.text('Default (Cedar)').first);
      await tester.tap(find.text('Default (Cedar)').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Custom voice ID…').last);
      await tester.tap(find.text('Custom voice ID…').last);
      await tester.pumpAndSettle();
      final customField = find.byKey(
        const ValueKey('setting:voice.gpt_live.voice:custom'),
      );
      expect(customField, findsOneWidget);
      await tester.enterText(customField, 'voice_custom_123');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Save changes'));
      await tester.pumpAndSettle();
      expect(
        setting(f.configs['personal']!, 'voice.gpt_live.voice'),
        'voice_custom_123',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('large account catalogue is searchable inside the picker', (
    tester,
  ) async {
    final f = ProfileVoiceFixture();
    setSetting(f.configs['personal']!, 'tts.provider', 'elevenlabs');
    f.catalogue = {
      'available': true,
      'voices': [
        for (var index = 0; index < 30; index++)
          {
            'voice_id': 'v$index',
            'name': 'Narrator $index',
            'label': 'Narrator $index',
          },
      ],
    };
    final device = VoiceDeviceFixture();
    addTearDown(device.stream.close);
    await show(tester, f, device);
    expect(find.text('Search voices'), findsNothing);
    await tester.tap(find.text('custom-a'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Search voices'),
      'Narrator 27',
    );
    await tester.pumpAndSettle();
    expect(find.text('Narrator 1'), findsNothing);
    await tester.tap(find.text('Narrator 27').last);
    await tester.pumpAndSettle();
    expect(setting(f.configs['personal']!, 'tts.elevenlabs.voice_id'), 'v27');
  });

  for (final brightness in const [Brightness.dark]) {
    testWidgets('normal phone layout $brightness', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final device = VoiceDeviceFixture();
      addTearDown(device.stream.close);
      await show(tester, ProfileVoiceFixture(), device, brightness: brightness);
      expect(tester.takeException(), isNull);
      await captureFrame(tester, '${brightness.name}-phone');
      await chooseVoice(tester, 'Jenny');
      await tester.pumpAndSettle();
      expect(find.text('Jenny'), findsOneWidget);
    });
  }

  testWidgets('provider changes reload voices and cancel pending speech', (
    tester,
  ) async {
    final f = ProfileVoiceFixture()..audioGate = Completer();
    final device = VoiceDeviceFixture();
    addTearDown(device.stream.close);
    await show(tester, f, device);
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edge'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ElevenLabs').last);
    await tester.pumpAndSettle();
    expect(find.text('Narrator'), findsOneWidget);
    expect(find.text('Aria'), findsNothing);
    expect(setting(f.configs['personal']!, 'tts.provider'), 'elevenlabs');
    f.audioGate!.complete(f.audio);
    await tester.pumpAndSettle();
    expect(device.calls, isNot(contains('play')));
    await chooseVoice(tester, 'Storyteller');
    await tester.pumpAndSettle();
    expect(
      setting(f.configs['personal']!, 'tts.elevenlabs.voice_id'),
      'custom-b',
    );
  });

  for (final name in ['Nous Subscription', 'OpenAI TTS']) {
    testWidgets('$name selection keeps its own provider identity', (
      tester,
    ) async {
      final f = ProfileVoiceFixture();
      final device = VoiceDeviceFixture();
      addTearDown(device.stream.close);
      await show(tester, f, device);
      await tester.tap(find.text('Edge'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Provider selection could not be confirmed'),
        findsNothing,
      );
      expect(
        tester
            .widget<StudioSelect<String>>(find.byType(StudioSelect<String>))
            .value,
        name,
      );
      if (name == 'Nous Subscription') {
        expect(
          find.text('Sign in to this provider on Hermes, then refresh.'),
          findsOneWidget,
        );
      } else {
        expect(find.text('alloy'), findsOneWidget);
      }
      await pullToRefresh(tester, settle: true);
      expect(
        tester
            .widget<StudioSelect<String>>(find.byType(StudioSelect<String>))
            .value,
        name,
      );
    });
  }

  testWidgets(
    'ready Nous keeps its identity and OpenAI voice after reopening',
    (tester) async {
      final f = ProfileVoiceFixture()..nousReady = true;
      setSetting(f.configs['personal']!, 'tts.provider', 'nous');
      final device = VoiceDeviceFixture();
      addTearDown(device.stream.close);
      await show(tester, f, device);
      expect(
        tester
            .widget<StudioSelect<String>>(find.byType(StudioSelect<String>))
            .value,
        'Nous Subscription',
      );
      expect(find.text('alloy'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Play'))
            .onPressed,
        isNotNull,
      );
      await tester.pumpWidget(const SizedBox());
      await show(tester, f, device);
      expect(
        tester
            .widget<StudioSelect<String>>(find.byType(StudioSelect<String>))
            .value,
        'Nous Subscription',
      );
      expect(find.text('alloy'), findsOneWidget);
    },
  );

  testWidgets('missing credentials show setup before voice controls', (
    tester,
  ) async {
    final f = ProfileVoiceFixture()..elevenLabsReady = false;
    setSetting(f.configs['personal']!, 'tts.provider', 'elevenlabs');
    final device = VoiceDeviceFixture();
    addTearDown(device.stream.close);
    await show(tester, f, device);
    expect(find.text('API key'), findsOneWidget);
    expect(find.text('Play'), findsNothing);
    f.elevenLabsReady = true;
    await pullToRefresh(tester, settle: true);
    expect(find.text('Play'), findsOneWidget);
  });

  testWidgets('speech credential entry prepares current profile metadata', (
    tester,
  ) async {
    final f = ProfileVoiceFixture()..elevenLabsReady = false;
    setSetting(f.configs['personal']!, 'tts.provider', 'elevenlabs');
    final device = VoiceDeviceFixture();
    addTearDown(device.stream.close);
    await show(tester, f, device);
    f.override = (method, path, query, body) async {
      expect((method, path), ('GET', 'env'));
      expect(query, {'profile': 'personal'});
      return {
        'ELEVENLABS_API_KEY': {
          'is_set': true,
          'channel_managed': false,
          'category': 'api_keys',
          'provider_label': 'ElevenLabs',
        },
      };
    };
    await tester.tap(find.text('API key'));
    await tester.pumpAndSettle();
    expect(find.byType(AdminSecretPage), findsOneWidget);
    expect(find.text('Remove stored credential'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).obscureText,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('unconfirmed provider save disables playback until refresh', (
    tester,
  ) async {
    final f = ProfileVoiceFixture()..ignoreSave = true;
    final device = VoiceDeviceFixture();
    addTearDown(device.stream.close);
    await show(tester, f, device);
    await tester.tap(find.text('Edge'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ElevenLabs').last);
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'Provider selection saved, but current settings differ',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Play'))
          .onPressed,
      isNull,
    );
    await pullToRefresh(tester, settle: true);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Play'))
          .onPressed,
      isNotNull,
    );
  });

  for (final brightness in const [Brightness.dark]) {
    for (final accent in WorkspaceAccent.values) {
      testWidgets('320dp 200% text $brightness $accent', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 800);
        addTearDown(tester.view.reset);
        final f = ProfileVoiceFixture();
        setSetting(
          f.configs['personal']!,
          'tts.edge.voice',
          'en-US-A-very-long-custom-voice-ID',
        );
        final device = VoiceDeviceFixture();
        addTearDown(device.stream.close);
        await show(
          tester,
          f,
          device,
          brightness: brightness,
          accent: accent,
          scale: 2,
        );
        expect(tester.takeException(), isNull);
        await captureFrame(tester, '${brightness.name}-${accent.name}-top');
        await tester.scrollUntilVisible(
          find.text('Advanced'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await Scrollable.ensureVisible(
          tester.element(find.text('Advanced')),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Advanced'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.widgetWithText(TextField, 'Voice ID'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
    'voice save, provider switch, and setup show header Wing and StudioOperationBanner and clear cleanly on failure',
    (tester) async {
      final f = _HeldSpeechFixture();
      final device = VoiceDeviceFixture();
      addTearDown(device.stream.close);
      await show(tester, f, device, brightness: Brightness.dark);

      // 1. Voice selection: header Wing + pulsating Updating voice… banner -> 5s green confirmation.
      f.writeGate = Completer<void>();
      await chooseVoice(tester, 'Jenny');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(StudioLoading),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('studio-operation-pulse-box')),
        findsOneWidget,
      );
      expect(find.text('Updating voice…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      f.writeGate!.complete();
      f.writeGate = null;
      await tester.pumpAndSettle();
      expect(find.byType(StudioLoading), findsNothing);
      expect(
        find.byKey(const ValueKey('studio-operation-success-icon')),
        findsOneWidget,
      );
      expect(find.text('Voice updated'), findsOneWidget);

      await tester.pump(studioOperationConfirmationDuration);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);

      // 2. Provider switch: header Wing + Switching speech provider… -> 5s green confirmation.
      f.providerGate = Completer<void>();
      await tester.tap(find.text('Edge'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ElevenLabs').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(StudioLoading),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('studio-operation-pulse-box')),
        findsOneWidget,
      );
      expect(find.text('Switching speech provider…'), findsOneWidget);

      f.providerGate!.complete();
      f.providerGate = null;
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('studio-operation-success-icon')),
        findsOneWidget,
      );
      expect(find.text('Speech provider updated'), findsOneWidget);

      await tester.pump(studioOperationConfirmationDuration);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);

      // 3. Failed provider switch: clears running banner without green confirmation.
      f.reject = true;
      f.providerGate = Completer<void>();
      await tester.tap(find.text('ElevenLabs'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edge').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Switching speech provider…'), findsOneWidget);

      f.providerGate!.complete();
      f.providerGate = null;
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);
      expect(
        find.byKey(const ValueKey('studio-operation-success-icon')),
        findsNothing,
      );

      // 4. Setup requirements: frame-0 Starting speech setup… banner + header Wing, clears on push.
      f.reject = false;
      await pullToRefresh(tester, settle: true);
      await reveal(tester, find.text('Advanced'));
      await tester.tap(find.text('Advanced'));
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Setup requirements'));
      f.setupGate = Completer<void>();
      await tester.tap(find.text('Setup requirements'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Run setup'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(StudioLoading),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('studio-operation-pulse-box')),
        findsOneWidget,
      );
      expect(find.text('Starting speech setup…'), findsOneWidget);

      f.setupGate!.complete();
      f.setupGate = null;
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('studio-operation-banner')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

class _HeldSpeechFixture extends ProfileVoiceFixture {
  Completer<void>? providerGate;
  Completer<void>? setupGate;

  @override
  Future<Map<String, dynamic>> send(
    String method,
    String path,
    Map<String, String> query,
    Map<String, dynamic>? body,
  ) async {
    if (method == 'PUT' && path == 'tools/toolsets/tts/provider') {
      if (providerGate case final gate?) await gate.future;
      return super.send(method, path, query, body);
    }
    if (method == 'POST' && path == 'tools/toolsets/tts/post-setup') {
      if (setupGate case final gate?) await gate.future;
      return {
        'ok': true,
        'key': 'tts-setup',
        'name': 'tools-post-setup',
        'pid': 7777,
      };
    }
    if (method == 'GET' && path == 'actions/tools-post-setup/status') {
      return {
        'name': 'tools-post-setup',
        'pid': 7777,
        'running': false,
        'exit_code': 0,
        'lines': ['Speech setup complete'],
      };
    }
    final result = await super.send(method, path, query, body);
    if (method == 'GET' && path == 'tools/toolsets/tts/config') {
      final providers = (result['providers'] as List)
          .cast<Map<String, dynamic>>()
          .map(
            (row) => row['name'] == 'ElevenLabs'
                ? {...row, 'post_setup': 'tts-setup'}
                : row,
          )
          .toList();
      return {...result, 'providers': providers};
    }
    return result;
  }
}

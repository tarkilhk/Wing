import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:wing/core/models/app_preferences.dart';
import 'package:wing/core/models/transcript_message.dart';
import 'package:wing/core/models/user_message_content.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/bot_mention_scope.dart';
import 'package:wing/core/widgets/profile_message.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/web_link_scope.dart';

class _HeldUrlLauncher extends UrlLauncherPlatform {
  bool supported = true;
  Completer<bool>? gate;
  bool nextResult = true;
  final calls = <(String, LaunchOptions)>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> supportsMode(PreferredLaunchMode mode) async => supported;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    calls.add((url, options));
    final pending = gate;
    if (pending != null) return pending.future;
    return nextResult;
  }
}

Future<void> _captureBoundary(
  WidgetTester tester,
  GlobalKey key,
  String path,
) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 2.0));
  final bytes = await tester.runAsync(
    () => image!.toByteData(format: ui.ImageByteFormat.png),
  );
  image?.dispose();
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes!.buffer.asUint8List());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('userMessageUrlDirectiveSpans & display labels', () {
    test('parses Desktop backtick-quoted callback URL and preserves port', () {
      const url =
          'http://127.0.0.1:46407/callback?code=WPuYQtZp9118JDxBfFCQNzqS10NU2gvfHcba3L3PvAE&state=GmcqZ0TT1plsSPJh5-ew05O4VSW43bBe-tG05P0FGbk';
      const text = 'done, it gave this back:\n@url:`$url`';

      final spans = userMessageUrlDirectiveSpans(text);
      expect(spans, hasLength(1));
      final span = spans.single;
      expect(span.rawToken, '@url:`$url`');
      expect(span.url, url);
      expect(
        span.displayLabel,
        '127.0.0.1:46407/callback?code=WPuYQtZp9118JDxBfFCQNzqS10NU2gvfHcba3L3PvAE&state=GmcqZ0TT1plsSPJh5-ew05O4VSW43bBe-tG05P0FGbk',
      );
      expect(text.substring(span.start, span.end), '@url:`$url`');
    });

    test('parses quoted and bare URLs with balanced parens and prose tails', () {
      const text =
          'Check @url:"https://www.example.com/docs/", '
          "@url:'https://example.org:443/', "
          '@url:https://en.wikipedia.org/wiki/Dart_(programming_language). '
          'And (@url:https://example.net/guide#top)!';

      final spans = userMessageUrlDirectiveSpans(text);
      expect(spans.map((s) => s.url).toList(), [
        'https://www.example.com/docs/',
        'https://example.org:443/',
        'https://en.wikipedia.org/wiki/Dart_(programming_language)',
        'https://example.net/guide#top',
      ]);
      expect(spans.map((s) => s.displayLabel).toList(), [
        'example.com/docs',
        'example.org',
        'en.wikipedia.org/wiki/Dart_(programming_language)',
        'example.net/guide#top',
      ]);
      expect(text.substring(spans[2].end, spans[2].end + 1), '.');
      expect(text.substring(spans[3].end, spans[3].end + 2), ')!');
    });

    test('preserves trailing punctuation inside quoted URLs', () {
      const text = 'See @url:`https://example.com/path.` done';
      final spans = userMessageUrlDirectiveSpans(text);
      expect(spans, hasLength(1));
      expect(spans.single.url, 'https://example.com/path.');
    });

    test('ignores @url: inside inline code, fenced code, emails, and URLs', () {
      const text = '''
Literal `@url:https://inline.example.com` and ``@url:`https://double.example.com` `` stay prose.
Email foo@url:https://email.example.com and https://host/@url:https://nested.example.com stay prose.
Empty @url: and @url:`` stay prose.
```
@url:`https://fenced.example.com`
```
~~~
@url:https://tilde.example.com
~~~
Real @url:`https://live-one.example.com` then `code` then @url:`https://live-two.example.com`!
''';

      final spans = userMessageUrlDirectiveSpans(text);
      expect(spans.map((s) => s.url).toList(), [
        'https://live-one.example.com',
        'https://live-two.example.com',
      ]);
    });
  });

  group('ProfileMessage @url: directive chips', () {
    late UrlLauncherPlatform originalLauncher;
    late _HeldUrlLauncher launcher;
    late AppPreferences preferences;
    String? clipboardText;

    setUp(() async {
      originalLauncher = UrlLauncherPlatform.instance;
      launcher = _HeldUrlLauncher();
      UrlLauncherPlatform.instance = launcher;
      clipboardText = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboardText = (call.arguments as Map)['text'] as String?;
              return null;
            }
            if (call.method == 'Clipboard.getData') {
              return <String, dynamic>{'text': clipboardText};
            }
            return null;
          });
      SharedPreferences.setMockInitialValues({});
      preferences = AppPreferences(await SharedPreferences.getInstance());
      await preferences.setWebLinkDestination(WebLinkDestination.wing);
    });

    tearDown(() {
      UrlLauncherPlatform.instance = originalLauncher;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
      preferences.dispose();
    });

    Widget buildHost(
      Widget child, {
      Brightness brightness = Brightness.dark,
      double textScale = 1.0,
      bool disableAnimations = false,
      bool includeWebLinkScope = true,
      GlobalKey? boundaryKey,
    }) {
      Widget body = Scaffold(
        appBar: AppBar(
          title: const Text('Chat'),
          actions: const [StudioLoadingSlot()],
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: boundaryKey == null
              ? child
              : RepaintBoundary(key: boundaryKey, child: child),
        ),
      );
      if (includeWebLinkScope) {
        body = WebLinkScope(preferences: preferences, child: body);
      }
      return MaterialApp(
        theme: wingTheme(brightness),
        builder: (context, inner) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: disableAnimations,
          ),
          child: inner!,
        ),
        home: body,
      );
    }

    testWidgets(
      'renders Desktop @url: directive as a clean link chip across themes and text scales without leaking raw syntax',
      (tester) async {
        const callbackUrl =
            'http://127.0.0.1:46407/callback?code=WPuYQtZp9118JDxBfFCQNzqS10NU2gvfHcba3L3PvAE&state=GmcqZ0TT1plsSPJh5-ew05O4VSW43bBe-tG05P0FGbk';
        const rawPrompt = 'done, it gave this back:\n@url:`$callbackUrl`';
        final message = TranscriptMessage.fromRow({
          'id': 91,
          'role': 'user',
          'content': rawPrompt,
          'timestamp': 1798786200,
        });

        for (final (name, brightness, width, scale) in const [
          ('dark-normal', Brightness.dark, 390.0, 1.0),
          ('light-normal', Brightness.light, 390.0, 1.0),
          ('dark-large', Brightness.dark, 320.0, 2.0),
          ('light-large', Brightness.light, 320.0, 2.0),
        ]) {
          tester.view.physicalSize = Size(width, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final boundaryKey = GlobalKey();
          await tester.pumpWidget(
            buildHost(
              ProfileMessage(message: message),
              brightness: brightness,
              textScale: scale,
              boundaryKey: boundaryKey,
            ),
          );
          await tester.pumpAndSettle();

          final chipFinder = find.byKey(
            const ValueKey('user-url-directive-91-0'),
          );
          expect(chipFinder, findsOneWidget);
          expect(find.byIcon(Icons.link), findsOneWidget);
          expect(find.textContaining('@url:'), findsNothing);
          expect(find.textContaining('`http://'), findsNothing);
          expect(
            find.text(
              '127.0.0.1:46407/callback?code=WPuYQtZp9118JDxBfFCQNzqS10NU2gvfHcba3L3PvAE&state=GmcqZ0TT1plsSPJh5-ew05O4VSW43bBe-tG05P0FGbk',
            ),
            findsOneWidget,
          );
          // Copy retains the authoritative authored text.
          expect(message.copyText, rawPrompt);
          expect(tester.takeException(), isNull);

          if (const bool.fromEnvironment('CAPTURE_URL_DIRECTIVES')) {
            await _captureBoundary(
              tester,
              boundaryKey,
              'build/design-previews/user-url-directive-$name.png',
            );
          }
        }
      },
    );

    testWidgets(
      'works alongside @agent mentions, quote blocks, and leaves code literals plain',
      (tester) async {
        const url = 'https://www.example.com/docs/guide/';
        final message = TranscriptMessage.fromRow({
          'id': 92,
          'role': 'user',
          'content':
              '> Quoted @url:`$url`\n\nHey @atlas check @url:`$url` and literal `@url:https://literal.example.com`',
        });

        await tester.pumpWidget(
          buildHost(
            BotMentionScope(
              names: const {'atlas': 'Atlas'},
              child: ProfileMessage(message: message),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.link), findsNWidgets(2));
        expect(find.text('example.com/docs/guide'), findsNWidgets(2));
        expect(find.textContaining('@Atlas'), findsOneWidget);
        expect(
          find.textContaining('`@url:https://literal.example.com`'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'tap opens preferred destination with immediate header loading feedback, blocks repeat taps, and surfaces failure',
      (tester) async {
        const url = 'https://example.com/report';
        final message = TranscriptMessage.fromRow({
          'id': 93,
          'role': 'user',
          'content': 'Read @url:`$url`',
        });

        await tester.pumpWidget(
          buildHost(ProfileMessage(message: message), disableAnimations: true),
        );
        await tester.pumpAndSettle();

        final chip = find.byKey(const ValueKey('user-url-directive-93-0'));
        expect(chip, findsOneWidget);

        // Hold the link launch and assert immediate feedback on frame 0.
        final gate = Completer<bool>();
        launcher.gate = gate;

        await tester.tap(chip);
        await tester.pump();
        await tester.pump();

        expect(launcher.calls, hasLength(1));
        expect(launcher.calls.single.$1, url);
        expect(
          launcher.calls.single.$2.mode,
          PreferredLaunchMode.inAppBrowserView,
        );
        expect(
          find.descendant(
            of: find.byType(StudioLoadingSlot),
            matching: find.byType(StudioLoading),
          ),
          findsOneWidget,
        );

        // Repeat tap while held is ignored.
        await tester.tap(chip);
        await tester.pump();
        expect(launcher.calls, hasLength(1));

        // Failure settles the indicator and shows recovery copy.
        gate.complete(false);
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(StudioLoadingSlot),
            matching: find.byType(StudioLoading),
          ),
          findsNothing,
        );
        expect(
          find.text(
            'Could not open here. Try opening the link in an external browser.',
          ),
          findsOneWidget,
        );

        // Retrying and succeeding clears the indicator cleanly.
        final retryGate = Completer<bool>();
        launcher.gate = retryGate;
        await tester.tap(chip);
        await tester.pump();
        await tester.pump();
        expect(launcher.calls, hasLength(2));
        expect(
          find.descendant(
            of: find.byType(StudioLoadingSlot),
            matching: find.byType(StudioLoading),
          ),
          findsOneWidget,
        );
        retryGate.complete(true);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(StudioLoadingSlot),
            matching: find.byType(StudioLoading),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'long-press menu copies the clean unwrapped URL and supports explicit external launch',
      (tester) async {
        const url =
            'http://127.0.0.1:46407/callback?code=abc&state=xyz';
        final message = TranscriptMessage.fromRow({
          'id': 94,
          'role': 'user',
          'content': '@url:`$url`',
        });

        await tester.pumpWidget(buildHost(ProfileMessage(message: message)));
        await tester.pumpAndSettle();

        final chip = find.byKey(const ValueKey('user-url-directive-94-0'));
        await tester.longPress(chip);
        await tester.pumpAndSettle();

        expect(find.text('Copy URL'), findsOneWidget);
        expect(find.text('Open in external browser'), findsOneWidget);
        expect(find.text('Open here'), findsOneWidget);

        await tester.tap(find.text('Copy URL'));
        await tester.pumpAndSettle();
        expect(clipboardText, url);

        // Open in external browser via long-press menu.
        await tester.longPress(chip);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open in external browser'));
        await tester.pumpAndSettle();

        expect(launcher.calls, hasLength(1));
        expect(launcher.calls.single.$1, url);
        expect(
          launcher.calls.single.$2.mode,
          PreferredLaunchMode.externalApplication,
        );
      },
    );

    testWidgets(
      'non-web @url: directives stay inert on tap and only offer Copy URL',
      (tester) async {
        const url = 'ftp://files.example.com/archive.tar.gz';
        final message = TranscriptMessage.fromRow({
          'id': 95,
          'role': 'user',
          'content': 'Check @url:`$url`',
        });

        await tester.pumpWidget(buildHost(ProfileMessage(message: message)));
        await tester.pumpAndSettle();

        final chip = find.byKey(const ValueKey('user-url-directive-95-0'));
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(launcher.calls, isEmpty);

        await tester.longPress(chip);
        await tester.pumpAndSettle();
        expect(find.text('Copy URL'), findsOneWidget);
        expect(find.text('Open in external browser'), findsNothing);
        expect(find.text('Open here'), findsNothing);

        await tester.tap(find.text('Copy URL'));
        await tester.pumpAndSettle();
        expect(clipboardText, url);
      },
    );
  });
}

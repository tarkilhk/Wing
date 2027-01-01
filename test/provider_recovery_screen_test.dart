import 'package:wing/core/services/oauth_loopback.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/models/provider_access.dart';
import 'package:wing/core/models/provider_recovery.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_quota_session.dart';
import 'package:wing/core/services/provider_recovery.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:wing/core/widgets/studio_error.dart';
import 'package:wing/core/screens/administration/admin_provider_detail.dart';
import 'package:wing/core/screens/administration/provider_recovery_routes.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'support/administration_fixture.dart';
import 'support/pull_refresh_helper.dart';
import 'provider_recovery_test.dart' show claude, pool;

class _ProviderBrowser extends UrlLauncherPlatform {
  final opened = <String>[];
  final modes = <PreferredLaunchMode>[];
  @override
  LinkDelegate? get linkDelegate => null;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add(url);
    modes.add(options.mode);
    return true;
  }
}

void main() {
  const capture = bool.fromEnvironment('CAPTURE_PROVIDER_RECOVERY');
  setUpAll(() async {
    if (!capture) return;
    const root = String.fromEnvironment('CAPTURE_FONT_DIR');
    for (final font in {
      'Roboto': 'roboto-regular.ttf',
      'MaterialIcons': 'materialicons-regular.otf',
      'monospace': 'mono.ttf',
    }.entries) {
      await (FontLoader(font.key)..addFont(
            File(
              '$root/${font.value}',
            ).readAsBytes().then((bytes) => bytes.buffer.asByteData()),
          ))
          .load();
    }
  });
  late AdministrationFixture fixture;
  late Map<String, dynamic> observation;
  bool offline = false;
  setUp(() {
    fixture = AdministrationFixture('Claw');
    addTearDown(fixture.server.close);
    observation = claude();
    offline = false;
    fixture.override = (method, path, query, body) async {
      if (path == 'profiles') {
        return {
          'profiles': [
            {'name': 'personal'},
          ],
        };
      }
      if (path == 'profiles/active') return {'current': 'personal'};
      if (path == 'providers/oauth') {
        if (offline) throw StateError('Offline');
        return {
          'providers': [observation],
        };
      }
      if (path == 'providers/oauth/openai-codex' && method == 'DELETE') {
        observation = {
          'id': 'openai-codex',
          'flow': 'device_code',
          'status': {'logged_in': false},
        };
        return {'ok': true};
      }
      if (path == 'files' && method == 'GET') {
        return {
          'entries': [
            {
              'name': '.credentials.json',
              'path': '/home/hermes/.claude/.credentials.json',
              'size': 420,
              'mtime': 1,
              'is_directory': false,
            },
          ],
        };
      }
      if (path == 'files' && method == 'DELETE') {
        observation = {
          'id': 'claude-code',
          'flow': 'external',
          'status': {'logged_in': false},
        };
        return {'ok': true};
      }
      throw StateError('Unexpected $method $path');
    };
    fixture.consoleOverride = (_, command, {confirm = false}) async {
      if (command == 'auth list anthropic') return pool;
      observation = claude(expired: false);
      return 'Refreshed';
    };
  });
  Future<void> show(
    WidgetTester tester,
    Widget page, {
    Brightness brightness = Brightness.dark,
    double scale = 1,
  }) async {
    tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: wingTheme(brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: RepaintBoundary(key: const ValueKey('capture'), child: child!),
        ),
        home: page,
      ),
    );
    await tester.pumpAndSettle();
  }

  Widget detail() => providerRecoveryPage(
    profile: fixture.server.profile('personal'),
    providerId: observation['id'] as String,
  );
  Future<void> shot(WidgetTester tester, String name) async {
    if (!capture) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('capture')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('build/provider-recovery-review/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  final scroll = find.byType(Scrollable).first;
  Future<void> reveal(WidgetTester tester, String text) async {
    await tester.scrollUntilVisible(find.text(text), 200, scrollable: scroll);
    await tester.ensureVisible(find.text(text));
    await tester.pumpAndSettle();
  }

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'recovery and deletion stay reachable ${brightness.name} $scale',
        (tester) async {
          await show(tester, detail(), brightness: brightness, scale: scale);
          expect(find.text('Access token expired'), findsOneWidget);
          await shot(tester, '${brightness.name}-${scale.toInt()}-detail');
          await reveal(tester, 'Renew access');
          await tester.tap(find.text('Renew access'));
          await tester.pumpAndSettle();
          expect(find.text('Renew shared sign-in?'), findsOneWidget);
          expect(fixture.consoleRequests.where((r) => r.$3), isEmpty);
          await shot(tester, '${brightness.name}-${scale.toInt()}-confirm');
          await tester.tap(find.byTooltip('Cancel'));
          await tester.pumpAndSettle();
          await reveal(tester, 'Delete saved credentials');
          await tester.tap(find.text('Delete saved credentials'));
          await tester.pumpAndSettle();
          await shot(tester, '${brightness.name}-${scale.toInt()}-file');
          await reveal(tester, 'Check file');
          expect(
            tester
                .widget<OutlinedButton>(
                  find.widgetWithText(OutlinedButton, 'Check file'),
                )
                .onPressed,
            isNull,
          );
          await tester.scrollUntilVisible(
            find.byType(Switch),
            -180,
            scrollable: scroll,
          );
          await tester.ensureVisible(find.byType(Switch));
          await tester.pumpAndSettle();
          await tester.tap(find.byType(Switch));
          await reveal(tester, 'Check file');
          await tester.pumpAndSettle();
          await tester.tap(find.text('Check file'));
          await tester.pumpAndSettle();
          await reveal(tester, 'Delete credentials');
          await shot(tester, '${brightness.name}-${scale.toInt()}-review');
          expect(fixture.requests.every((r) => r.$1 == 'GET'), isTrue);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
  testWidgets('renewal asks for shared consent and reports checked status', (
    tester,
  ) async {
    await show(tester, detail());
    await tester.tap(find.text('Renew access'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byTooltip('Renew access'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Renewal completed.'), findsOneWidget);
    expect(fixture.consoleRequests.where((r) => r.$3).single, (
      'personal',
      'auth refresh anthropic 333ccc',
      true,
    ));
  });
  testWidgets('renewal failure retains observation and sign-in action', (
    tester,
  ) async {
    fixture.consoleOverride = (_, _, {confirm = false}) async =>
        throw const ProviderRecoveryFailure(
          'Renewal was not confirmed. Check status.',
        );
    await show(tester, detail());
    await tester.tap(find.text('Renew access'));
    await tester.pumpAndSettle();
    expect(
      find.text('Renewal was not confirmed. Check status.'),
      findsOneWidget,
    );
    expect(find.text('Access token expired'), findsOneWidget);
    expect(find.text('Sign-in options'), findsOneWidget);
    await shot(tester, 'renewal-failed');
  });
  testWidgets('failed check retains last observation and can retry', (
    tester,
  ) async {
    await show(tester, detail());
    expect(find.textContaining('Checked '), findsOneWidget);
    expect(find.text('Check status'), findsNothing);
    offline = true;
    await pullToRefresh(tester, settle: true);
    expect(
      find.textContaining('The last observation is shown.'),
      findsOneWidget,
    );
    expect(find.text('Access token expired'), findsOneWidget);
    await shot(tester, 'status-failed');
    offline = false;
    final checkGate = Completer<void>();
    final original = fixture.override!;
    var holding = true;
    fixture.override = (method, path, query, body) async {
      if (holding && path == 'providers/oauth') {
        holding = false;
        await checkGate.future;
      }
      return original(method, path, query, body);
    };
    await pullToRefresh(tester);
    expect(find.byType(StudioLoading), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    checkGate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(StudioLoading), findsNothing);
    expect(find.textContaining('The last observation is shown.'), findsNothing);
  });
  testWidgets(
    'renewal loading disables other actions without duplicate submission',
    (tester) async {
      final gate = Completer<String>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete('anthropic (0 credentials):\n');
      });
      fixture.consoleOverride = (_, _, {confirm = false}) => gate.future;
      await show(tester, detail());
      await tester.tap(find.text('Renew access'));
      await tester.pump();
      final progress = find.descendant(
        of: find.widgetWithText(FilledButton, 'Renew access'),
        matching: find.byType(CircularProgressIndicator),
      );
      expect(progress, findsOneWidget);
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Sign-in options'),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('Renew access'));
      await tester.tap(find.text('Sign-in options'));
      await tester.pump(const Duration(seconds: 2));
      expect(progress, findsOneWidget);
      expect(fixture.consoleRequests, hasLength(1));
      await shot(tester, 'renewal-loading');
      gate.complete('anthropic (0 credentials):\n');
      await tester.pumpAndSettle();
      expect(progress, findsNothing);
      expect(fixture.consoleRequests.length, 1);
    },
  );
  testWidgets(
    'file deletion requires final shared confirmation and removes actual file',
    (tester) async {
      await show(
        tester,
        AdminProviderFileRemoval(
          createSession: () => ProviderRecovery.forFileReview(
            fixture.server.profile('personal'),
            ProviderAccess(observation),
          ),
        ),
      );
      await tester.tap(
        find.text('This is the file used by this Claude Code sign-in'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check file'));
      await tester.pumpAndSettle();
      await reveal(tester, 'Delete credentials');
      await tester.tap(find.text('Delete credentials'));
      await tester.pumpAndSettle();
      expect(fixture.requests.where((r) => r.$1 == 'DELETE'), isEmpty);
      await shot(tester, 'delete-confirm');
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byTooltip('Delete credentials'),
        ),
      );
      await tester.pumpAndSettle();
      expect(fixture.requests.where((r) => r.$1 == 'DELETE').single.$4, {
        'path': '/home/hermes/.claude/.credentials.json',
        'recursive': false,
      });
      expect(
        find.textContaining('No Claude Code credentials are detected.'),
        findsOneWidget,
      );
    },
  );
  testWidgets('native provider removal targets captured profile', (
    tester,
  ) async {
    observation = {
      'id': 'openai-codex',
      'flow': 'device_code',
      'disconnectable': true,
      'status': {
        'logged_in': true,
        'source': 'hermes-auth-store',
        'has_refresh_token': true,
      },
    };
    await show(tester, detail());
    expect(find.text('Renew access'), findsOneWidget);
    expect(find.text('Sign in again'), findsOneWidget);
    await tester.tap(find.text('Remove saved sign-in'));
    await tester.pumpAndSettle();
    expect(find.textContaining('personal on Claw'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove sign-in'));
    await tester.pumpAndSettle();
    expect(fixture.requests.where((r) => r.$1 == 'DELETE').single.$3, {
      'profile': 'personal',
    });
    expect(find.text('Saved sign-in removed.'), findsOneWidget);
  });
  testWidgets('multiple matching entries require an explicit choice', (
    tester,
  ) async {
    fixture.consoleOverride = (_, _, {confirm = false}) async =>
        pool.replaceFirst('hermes_pkce', 'claude_code');
    await show(tester, detail());
    await tester.tap(find.text('Renew access'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a saved sign-in'), findsOneWidget);
    expect(fixture.consoleRequests.where((r) => r.$3), isEmpty);
    await shot(tester, 'credential-choice');
    Navigator.of(tester.element(find.text('Choose a saved sign-in'))).pop();
    await tester.pumpAndSettle();
  });
  testWidgets('unknown credentials never offer renewal or direct deletion', (
    tester,
  ) async {
    observation['status'] = {
      'error': 'unavailable',
      'source': 'claude_code_cli',
      'has_refresh_token': true,
    };
    await show(tester, detail());
    expect(find.text('Renew access'), findsNothing);
    expect(find.text('Delete saved credentials'), findsNothing);
    expect(find.text('Sign-in options'), findsOneWidget);
  });
  testWidgets('expired device sign-in can start again', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    fixture.override = (method, path, query, body) async {
      if (path == 'profiles') {
        return {
          'profiles': [
            {'name': 'personal'},
          ],
        };
      }
      if (path == 'profiles/active') return {'current': 'personal'};
      if (path == 'providers/oauth') {
        return {
          'providers': [
            {
              'id': 'nous',
              'name': 'Nous',
              'flow': 'device_code',
              'status': {'logged_in': false},
            },
          ],
        };
      }
      if (path.endsWith('/start')) {
        return {
          'session_id': 'test-session',
          'flow': 'device_code',
          'expires_in': 900,
          'user_code': 'ABCD-EFGH',
          'poll_interval': 5,
          'verification_url': 'https://example.com/sign-in',
        };
      }
      if (path.contains('/poll/')) {
        return {'session_id': 'test-session', 'status': 'expired'};
      }
      throw StateError('Unexpected $path');
    };
    await show(
      tester,
      AdminProviderDetail(
        createSession: () => ProviderRecovery(
          fixture.server.profile('personal'),
          providerId: 'nous',
        ),
        onKeys: (_) async {},
      ),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Start sign-in'), findsNothing);
    expect(find.text('Sign in to Nous'), findsNothing);
    expect(fixture.requests.where((r) => r.$1 == 'POST'), hasLength(1));
    expect(find.text('Copy code'), findsNothing);
    await tester.tap(find.byTooltip('Copy code'));
    await tester.pump();
    expect(copied, 'ABCD-EFGH');
    expect(find.byType(SnackBar), findsNothing);
    await shot(tester, 'device-code-copy');
    await tester.tap(find.byTooltip('Check status'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start again'));
    await tester.pumpAndSettle();
    expect(fixture.requests.where((r) => r.$1 == 'POST').length, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'one Sign in tap starts PKCE and opens the browser exactly once',
    (tester) async {
      observation = {
        'id': 'google-ai-ultra',
        'name': 'Google AI Ultra plan',
        'flow': 'pkce',
        'cli_command': 'hermes auth add google-ai-ultra',
        'disconnectable': true,
        'status': {'logged_in': false},
      };
      final browser = _ProviderBrowser();
      final originalBrowser = UrlLauncherPlatform.instance;
      UrlLauncherPlatform.instance = browser;
      addTearDown(() => UrlLauncherPlatform.instance = originalBrowser);
      final read = fixture.override!;
      fixture.override = (method, path, query, body) async {
        if (path == 'providers/oauth/google-ai-ultra/start') {
          return {
            'session_id': 'google-attempt',
            'flow': 'pkce',
            'auth_url': 'https://accounts.google.com/o/oauth2/v2/auth',
            'expires_in': 600,
            'poll_interval': 60,
          };
        }
        if (path == 'providers/oauth/sessions/google-attempt') {
          return {'ok': true, 'session_id': 'google-attempt'};
        }
        return read(method, path, query, body);
      };
      await show(tester, detail());
      expect(find.text('Google AI Ultra plan'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
      expect(find.text('Sign-in options'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('Sign in to Google AI Ultra plan'), findsNothing);
      expect(find.text('Google AI Ultra plan'), findsOneWidget);
      expect(find.text('Waiting for sign-in'), findsOneWidget);
      expect(find.text('Start sign-in'), findsNothing);
      expect(browser.opened, ['https://accounts.google.com/o/oauth2/v2/auth']);
      expect(browser.modes, [PreferredLaunchMode.inAppBrowserView]);
      expect(
        find.textContaining('find it in the Google sign-in tab'),
        findsOneWidget,
      );
      final starts = fixture.requests.where((r) => r.$1 == 'POST');
      expect(starts, hasLength(1));
      expect(starts.single.$2, 'providers/oauth/google-ai-ultra/start');
      expect(starts.single.$3['profile'], 'personal');
      await tester.pump();
      expect(browser.opened, hasLength(1));
      await tester.tap(find.byTooltip('Cancel sign-in'));
      await tester.pumpAndSettle();
      expect(find.text('Waiting for sign-in'), findsNothing);
      expect(find.text('Google AI Ultra plan'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
    },
  );

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'PKCE sign-in renders cleanly with held actions and keyboard ${brightness.name} $scale',
        (tester) async {
          const redirectUri = 'http://127.0.0.1:43210/oauth2callback';
          const stateToken = 'ui-state-1';
          final authUrl =
              'https://accounts.google.com/o/oauth2/v2/auth?redirect_uri=${Uri.encodeQueryComponent(redirectUri)}&state=$stateToken';
          final startGate = Completer<void>();
          final submitGate = Completer<void>();
          final openedUrls = <Uri>[];
          final browserGate = Completer<bool>();
          var holdBrowser = false;
          var loopbackClosed = false;
          fixture.override = (method, path, query, body) async {
            if (path == 'profiles') {
              return {
                'profiles': [
                  {'name': 'personal'},
                ],
              };
            }
            if (path == 'profiles/active') return {'current': 'personal'};
            if (path == 'providers/oauth') {
              return {
                'providers': [
                  {
                    'id': 'google-ai-ultra',
                    'name': 'Google AI Ultra plan',
                    'flow': 'pkce',
                    'status': {'logged_in': false},
                  },
                ],
              };
            }
            if (path == 'providers/oauth/google-ai-ultra/start' &&
                method == 'POST') {
              await startGate.future;
              return {
                'session_id': 'pkce-ui-1',
                'flow': 'pkce',
                'auth_url': authUrl,
                'expires_in': 600,
                'poll_interval': 60,
              };
            }
            if (path == 'providers/oauth/google-ai-ultra/submit' &&
                method == 'POST') {
              await submitGate.future;
              return {
                'ok': true,
                'status': 'approved',
                'account_email': 'owner@example.com',
              };
            }
            if (path.startsWith('providers/oauth/sessions/') &&
                method == 'DELETE') {
              return {'ok': true, 'session_id': 'pkce-ui-1'};
            }
            throw StateError('Unexpected $method $path');
          };

          tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  viewInsets: const EdgeInsets.only(bottom: 260),
                ),
                child: RepaintBoundary(
                  key: const ValueKey('capture'),
                  child: child!,
                ),
              ),
              home: AdminProviderDetail(
                createSession: () => ProviderRecovery(
                  fixture.server.profile('personal'),
                  providerId: 'google-ai-ultra',
                ),
                onKeys: (_) async {},
                bindLoopback: (_, _) async =>
                    OAuthLoopback(close: () async => loopbackClosed = true),
                openBrowser: (uri) async {
                  openedUrls.add(uri);
                  if (holdBrowser) return browserGate.future;
                  return true;
                },
              ),
            ),
          );
          await tester.pumpAndSettle();
          final signInButton = find.widgetWithText(FilledButton, 'Sign in');
          await tester.tap(signInButton);
          await tester.pump();
          expect(find.text('Start sign-in'), findsNothing);
          expect(
            find.descendant(
              of: signInButton,
              matching: find.byType(CircularProgressIndicator),
            ),
            findsOneWidget,
          );
          await shot(tester, 'pkce-starting-${brightness.name}-$scale');
          startGate.complete();
          await tester.pumpAndSettle();

          expect(openedUrls, [Uri.parse(authUrl)]);
          await tester.scrollUntilVisible(
            find.textContaining('If Google asks you to match a number'),
            160,
            scrollable: scroll,
          );
          await tester.pumpAndSettle();
          await shot(tester, 'google-verification-${brightness.name}-$scale');
          await reveal(tester, 'Open sign-in page');
          expect(find.text('Open sign-in page'), findsOneWidget);
          holdBrowser = true;
          await tester.tap(find.text('Open sign-in page'));
          await tester.pump();
          final openButton = find.widgetWithText(
            FilledButton,
            'Open sign-in page',
          );
          expect(tester.widget<FilledButton>(openButton).onPressed, isNull);
          expect(
            find.descendant(
              of: openButton,
              matching: find.byType(CircularProgressIndicator),
            ),
            findsOneWidget,
          );
          expect(openedUrls, hasLength(2));
          browserGate.complete(false);
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(
            find.text('Could not open the sign-in page. Try again.'),
            -160,
            scrollable: scroll,
          );
          await tester.pumpAndSettle();
          expect(
            find.text('Could not open the sign-in page. Try again.'),
            findsOneWidget,
          );
          holdBrowser = false;
          await reveal(tester, 'Open sign-in page');
          await tester.tap(find.text('Open sign-in page'));
          await tester.pumpAndSettle();
          expect(openedUrls, hasLength(3));
          expect(
            fixture.requests.where((r) => r.$2.endsWith('/start')),
            hasLength(1),
          );
          await reveal(tester, 'Callback URL');
          expect(find.text('Callback URL'), findsOneWidget);

          final field = tester.widget<TextField>(find.byType(TextField));
          expect(field.obscureText, true);

          await tester.enterText(
            find.byType(TextField),
            '$redirectUri?code=ui-code&state=$stateToken',
          );
          await reveal(tester, 'Complete sign-in');
          await tester.tap(find.text('Complete sign-in'));
          await tester.pump();
          expect(
            find.descendant(
              of: find.widgetWithText(OutlinedButton, 'Complete sign-in'),
              matching: find.byType(CircularProgressIndicator),
            ),
            findsOneWidget,
          );
          submitGate.complete();
          await tester.pumpAndSettle();

          expect(loopbackClosed, true);
          expect(
            find.text('Sign-in saved for owner@example.com.'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'connected provider with quota uses compact Studio framing ${brightness.name} $scale',
        (tester) async {
          observation = {
            'id': 'openai-codex',
            'name': 'ChatGPT / Codex',
            'flow': 'device_code',
            'disconnectable': true,
            'status': {
              'logged_in': true,
              'source': 'hermes-auth-store',
              'source_label': 'Hermes auth store',
              'has_refresh_token': true,
            },
          };
          final now = DateTime.now().toUtc();
          final page = AdminProviderDetail(
            createSession: () => ProviderRecovery(
              fixture.server.profile('personal'),
              providerId: 'openai-codex',
            ),
            onKeys: (_) async {},
            createQuotaSession: () => ProfileQuotaSession(
              profiles: const ['personal'],
              clock: () => now,
              readModelOptions: (_, {required refresh}) async => {
                'providers': [
                  {
                    'slug': 'openai-codex',
                    'name': 'ChatGPT or Codex Subscription',
                    'usage': {
                      'windows': [
                        {
                          'label': 'Weekly',
                          'used_percent': 82,
                          'resets_at': now
                              .add(const Duration(days: 4, hours: 12))
                              .toIso8601String(),
                          'scope': 'account',
                        },
                      ],
                    },
                  },
                ],
              },
            ),
          );
          await show(tester, page, brightness: brightness, scale: scale);
          expect(find.text('Credentials detected'), findsOneWidget);
          expect(
            find.text('Credentials detected by the server.'),
            findsNothing,
          );
          if (scale == 1.0) {
            final cardRect = tester.getRect(
              find.byKey(const ValueKey('provider-detail-status-card')),
            );
            final renewRect = tester.getRect(
              find.widgetWithText(FilledButton, 'Renew access'),
            );
            expect(
              renewRect.width,
              lessThan(cardRect.width - 32),
              reason:
                  'Primary action stays compact instead of stretching full width',
            );
            expect(find.text('Check status'), findsNothing);
          }
          await shot(tester, 'codex-quota-${brightness.name}-${scale.toInt()}');
          await reveal(tester, 'ChatGPT or Codex Subscription');
          expect(find.text('ChatGPT or Codex Subscription'), findsOneWidget);
          await reveal(tester, 'Credential details');
          expect(find.text('Credential details'), findsOneWidget);
          await tester.tap(find.text('Credential details'));
          await tester.pumpAndSettle();
          expect(find.text('Source'), findsOneWidget);
          expect(find.text('Hermes auth store'), findsWidgets);
          await shot(
            tester,
            'codex-quota-expanded-${brightness.name}-${scale.toInt()}',
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'live stale OAuth recovery banner offers icon-only refresh with immediate feedback and clears on healthy',
    (tester) async {
      observation = {
        'id': 'openai-codex',
        'name': 'ChatGPT / Codex',
        'flow': 'device_code',
        'disconnectable': true,
        'status': {
          'logged_in': true,
          'source': 'hermes-auth-store',
          'has_refresh_token': true,
          'expires_at': '2020-01-01T00:00:00Z',
        },
      };
      final refreshGate = Completer<Map<String, dynamic>>();
      var refreshCalls = 0;
      final staleHealth = ProviderAuthHealth(
        provider: 'openai-codex',
        providerLabel: 'ChatGPT / Codex',
        status: ProviderAuthHealthStatus.stale,
        cliCommand: 'hermes auth add openai-codex',
        checkedAt: DateTime.utc(2026, 12, 24, 2, 0),
        reason: 'api_rejected_401',
        detail: 'Session token needs refresh.',
        profile: 'personal',
      );
      await show(
        tester,
        providerRecoveryPage(
          profile: fixture.server.profile('personal'),
          providerId: 'openai-codex',
          liveAuthHealth: staleHealth,
          onRefreshAuth: (provider, {profile}) {
            refreshCalls++;
            expect(provider, 'openai-codex');
            expect(profile, 'personal');
            return refreshGate.future;
          },
        ),
      );

      final banner = find.byKey(
        const ValueKey('provider-auth-recovery-banner-openai-codex'),
      );
      final refreshBtn = find.byKey(
        const ValueKey('provider-auth-refresh-openai-codex'),
      );
      final signInBtn = find.byKey(
        const ValueKey('provider-auth-signin-openai-codex'),
      );
      expect(banner, findsOneWidget);
      expect(refreshBtn, findsOneWidget);
      expect(signInBtn, findsOneWidget);
      // Icon-only actions: no visible label text inside the banner buttons.
      expect(
        find.descendant(of: banner, matching: find.text('Refresh')),
        findsNothing,
      );
      expect(
        find.descendant(of: banner, matching: find.text('Sign in')),
        findsNothing,
      );

      await tester.tap(refreshBtn);
      await tester.pump();
      // Immediate component progress cue, single cue (no header StudioLoading),
      // and repeat taps / Sign in are locked while pending.
      expect(
        find.descendant(
          of: refreshBtn,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(find.byType(StudioLoading), findsNothing);
      expect(tester.widget<IconButton>(refreshBtn).onPressed, isNull);
      expect(tester.widget<IconButton>(signInBtn).onPressed, isNull);
      await tester.tap(refreshBtn);
      await tester.pump();
      expect(refreshCalls, 1);

      refreshGate.complete({
        'health': {
          'provider': 'openai-codex',
          'provider_label': 'ChatGPT / Codex',
          'status': 'healthy',
          'cli_command': 'hermes auth add openai-codex',
          'checked_at': 1766534500.0,
          'profile': 'personal',
        },
      });
      await tester.pumpAndSettle();
      expect(banner, findsNothing);
    },
  );

  testWidgets(
    'live OAuth refresh staying stale or unsupported retains Sign in and surfaces detail',
    (tester) async {
      var signInTaps = 0;
      var mode = 'stale';
      final stale = ProviderAuthHealth(
        provider: 'anthropic',
        providerLabel: 'Claude',
        status: ProviderAuthHealthStatus.stale,
        cliCommand: 'claude /login',
        checkedAt: DateTime.utc(2026, 12, 24, 2, 0),
        detail: 'Token expired.',
        profile: 'personal',
      );
      final store = ProviderAuthHealthStore(
        refreshRpc: (provider, {profile}) async {
          if (mode == 'unsupported') {
            throw JsonRpcError(
              'provider.auth.refresh',
              'Unknown method',
              code: -32601,
              reason: 'method_not_found',
            );
          }
          return {
            'health': {
              'provider': provider,
              'provider_label': 'Claude',
              'status': 'stale',
              'cli_command': 'claude /login',
              'checked_at': 1766534500.0,
              'detail': 'Refresh token rejected by provider.',
              'profile': 'personal',
            },
          };
        },
      );
      addTearDown(store.dispose);

      await show(
        tester,
        Scaffold(
          body: ProviderAuthRecoveryBanner(
            health: stale,
            onRefreshAuth: () =>
                store.refreshProviderAuth('anthropic', profile: 'personal'),
            onSignIn: () async => signInTaps++,
          ),
        ),
      );

      final refreshBtn = find.byKey(
        const ValueKey('provider-auth-refresh-anthropic'),
      );
      final signInBtn = find.byKey(
        const ValueKey('provider-auth-signin-anthropic'),
      );
      await tester.tap(refreshBtn);
      await tester.pumpAndSettle();
      expect(
        find.text('Refresh token rejected by provider.'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.check), findsNothing);
      expect(tester.widget<IconButton>(signInBtn).onPressed, isNotNull);

      mode = 'unsupported';
      await tester.tap(refreshBtn);
      await tester.pumpAndSettle();
      expect(refreshBtn, findsNothing);
      expect(signInBtn, findsOneWidget);
      await tester.tap(signInBtn);
      await tester.pumpAndSettle();
      expect(signInTaps, 1);
    },
  );

  for (final brightness in const [Brightness.dark]) {
    for (final scale in const [1.0]) {
      testWidgets(
        'ProviderAuthRecoveryBanner stays readable with reduced motion ${brightness.name} $scale',
        (tester) async {
          final gate = Completer<ProviderAuthRefreshOutcome>();
          addTearDown(() {
            if (!gate.isCompleted) {
              gate.complete(
                const ProviderAuthRefreshOutcome(
                  status: ProviderAuthRefreshOutcomeStatus.stale,
                ),
              );
            }
          });
          tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(16),
                  child: ProviderAuthRecoveryBanner(
                    health: ProviderAuthHealth(
                      provider: 'nous',
                      providerLabel: 'Nous Portal',
                      status: ProviderAuthHealthStatus.stale,
                      cliCommand: 'hermes auth add nous',
                      checkedAt: DateTime.utc(2026, 12, 24, 2, 0),
                      detail: 'OAuth login expired on this profile.',
                      profile: 'personal',
                    ),
                    onRefreshAuth: () => gate.future,
                    onSignIn: () async {},
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final refreshBtn = find.byKey(
            const ValueKey('provider-auth-refresh-nous'),
          );
          await tester.tap(refreshBtn);
          await tester.pump();
          final ring = tester.widget<CircularProgressIndicator>(
            find.descendant(
              of: refreshBtn,
              matching: find.byType(CircularProgressIndicator),
            ),
          );
          expect(ring.value, 0.75);
          expect(tester.takeException(), isNull);
          gate.complete(
            const ProviderAuthRefreshOutcome(
              status: ProviderAuthRefreshOutcomeStatus.stale,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'CLI login provider sign-in from recovery renders without userCode and completes via poll and code submit',
    (tester) async {
      observation = {
        'id': 'claude-code',
        'name': 'Claude Code',
        'flow': 'external',
        'cli_login': {'accounts': true},
        'disconnectable': true,
        'status': {'logged_in': false},
      };
      final browser = _ProviderBrowser();
      final originalBrowser = UrlLauncherPlatform.instance;
      UrlLauncherPlatform.instance = browser;
      addTearDown(() => UrlLauncherPlatform.instance = originalBrowser);

      var submitted = false;
      Map<String, dynamic>? submitBody;
      final read = fixture.override!;
      fixture.override = (method, path, query, body) async {
        if (path == 'providers/oauth/claude-code/start' && method == 'POST') {
          return {
            'session_id': 'cli-rec-1',
            'flow': 'cli_login',
            'account': 'primary',
            'expires_in': 900,
            'poll_interval': 60,
          };
        }
        if (path == 'providers/oauth/claude-code/poll/cli-rec-1' &&
            method == 'GET') {
          if (submitted) {
            return {
              'session_id': 'cli-rec-1',
              'status': 'approved',
              'account': 'primary',
              'account_email': 'dev@example.com',
            };
          }
          return {
            'session_id': 'cli-rec-1',
            'status': 'pending',
            'account': 'primary',
            'auth_url': 'https://claude.ai/oauth/authorize?code=1',
            'cli_message': 'Paste code from browser',
          };
        }
        if (path == 'providers/oauth/claude-code/submit' && method == 'POST') {
          submitted = true;
          submitBody = body;
          return {'ok': true, 'status': 'pending'};
        }
        if (path == 'providers/oauth/sessions/cli-rec-1' &&
            method == 'DELETE') {
          return {'ok': true, 'session_id': 'cli-rec-1'};
        }
        return read(method, path, query, body);
      };

      await show(tester, detail());
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Sign in to Claude Code'), findsNothing);
      expect(find.text('Claude Code'), findsOneWidget);
      expect(find.text('Waiting for sign-in'), findsOneWidget);
      expect(
        find.text('Waiting for sign-in link from the provider CLI…'),
        findsOneWidget,
      );
      expect(find.text('Open sign-in page'), findsNothing);
      expect(browser.opened, isEmpty);

      await tester.tap(find.byTooltip('Check status'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(browser.opened, ['https://claude.ai/oauth/authorize?code=1']);
      expect(find.text('Paste code from browser'), findsOneWidget);
      expect(find.text('Open sign-in page'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'cli-code-42');
      await reveal(tester, 'Complete sign-in');
      await tester.tap(find.text('Complete sign-in'));
      await tester.pumpAndSettle();
      expect(submitBody, {'session_id': 'cli-rec-1', 'code': 'cli-code-42'});

      await tester.scrollUntilVisible(
        find.byTooltip('Check status'),
        -200,
        scrollable: scroll,
      );
      await tester.ensureVisible(find.byTooltip('Check status'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Check status'));
      await tester.pumpAndSettle();
      expect(
        find.text('Sign-in saved for dev@example.com.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'external provider sign-in and removal instructions expand inline on one screen',
    (tester) async {
      observation = {
        'id': 'external-tool',
        'name': 'External Tool',
        'flow': 'external',
        'cli_command': 'external-tool login',
        'disconnect_command': 'external-tool logout',
        'disconnect_hint': 'Restart gateway after logout.',
        'disconnectable': false,
        'status': {'logged_in': true, 'source': 'external_cli'},
      };
      await show(tester, detail());
      expect(find.text('External Tool'), findsOneWidget);
      expect(find.text('Server sign-in'), findsNothing);
      await tester.tap(find.text('Sign-in options'));
      await tester.pumpAndSettle();
      expect(find.text('Server sign-in'), findsOneWidget);
      expect(find.text('external-tool login'), findsOneWidget);
      expect(find.text('Return to check status'), findsNothing);

      await reveal(tester, 'Removal options');
      await tester.tap(find.text('Removal options'));
      await tester.pumpAndSettle();
      expect(find.text('external-tool logout'), findsOneWidget);
      expect(find.text('Restart gateway after logout.'), findsOneWidget);
    },
  );

  testWidgets(
    'shared renewal holds confirmation dialog open, blocks dismissal, handles reduced motion and retries pre-dispatch failure',
    (tester) async {
      var failObserveOnce = false;
      var holdRefresh = false;
      Completer<String>? refreshGate;
      final baseOverride = fixture.override!;
      fixture.override = (method, path, query, body) async {
        if (failObserveOnce && method == 'GET' && path == 'providers/oauth') {
          failObserveOnce = false;
          throw StateError('Offline');
        }
        return baseOverride(method, path, query, body);
      };
      fixture.consoleOverride = (_, command, {confirm = false}) async {
        if (command == 'auth list anthropic') return pool;
        if (holdRefresh) {
          refreshGate = Completer<String>();
          await refreshGate!.future;
        }
        observation = claude(expired: false);
        return 'Refreshed';
      };

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: wingTheme(Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: detail(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Renew access'));
      await tester.pumpAndSettle();
      expect(find.text('Renew shared sign-in?'), findsOneWidget);

      // 1. Pre-dispatch transient failure keeps dialog open with inline error.
      failObserveOnce = true;
      final confirmButton = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byTooltip('Renew access'),
      );
      await tester.tap(confirmButton);
      await tester.pumpAndSettle();
      expect(find.text('Renew shared sign-in?'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(StudioError),
        ),
        findsOneWidget,
      );
      expect(fixture.consoleRequests.where((r) => r.$3), isEmpty);

      // 2. Retry while held: dialog stays open with static reduced-motion
      // progress, no competing spinner on page, and blocks Cancel/Back/barrier/repeat taps.
      holdRefresh = true;
      await tester.tap(confirmButton);
      await tester.pump();
      await tester.pump();
      expect(find.text('Renew shared sign-in?'), findsOneWidget);
      expect(find.bySemanticsLabel('Renewing access'), findsOneWidget);
      final spinner = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator),
      );
      expect(spinner.value, 0.75);
      final cancelButton = tester.widget<IconButton>(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithIcon(IconButton, Icons.close),
        ),
      );
      expect(cancelButton.onPressed, isNull);
      await tester.tapAt(const Offset(4, 4));
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.tap(confirmButton, warnIfMissed: false);
      await tester.pump();
      expect(find.text('Renew shared sign-in?'), findsOneWidget);
      expect(fixture.consoleRequests.where((r) => r.$3), hasLength(1));

      refreshGate!.complete('Refreshed');
      await tester.pumpAndSettle();
      expect(find.text('Renew shared sign-in?'), findsNothing);
      expect(find.textContaining('Renewal completed.'), findsOneWidget);
    },
  );

  testWidgets(
    'provider sign-in removal holds confirmation dialog open, retries rejection, and settles cleanly',
    (tester) async {
      observation = {
        'id': 'openai-codex',
        'flow': 'device_code',
        'disconnectable': true,
        'status': {
          'logged_in': true,
          'source': 'hermes-auth-store',
          'has_refresh_token': true,
        },
      };
      var rejectOnce = true;
      Completer<void>? deleteGate;
      var deletes = 0;
      final baseOverride = fixture.override!;
      fixture.override = (method, path, query, body) async {
        if (path == 'providers/oauth/openai-codex' && method == 'DELETE') {
          deletes++;
          if (rejectOnce) {
            rejectOnce = false;
            throw DashboardHttpException(409, path);
          }
          deleteGate = Completer<void>();
          await deleteGate!.future;
        }
        return baseOverride(method, path, query, body);
      };

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: wingTheme(Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: detail(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Remove saved sign-in'));
      await tester.pumpAndSettle();
      expect(find.text('Remove saved sign-in?'), findsOneWidget);

      final confirmButton = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byTooltip('Remove sign-in'),
      );
      await tester.tap(confirmButton);
      await tester.pumpAndSettle();
      expect(find.text('Remove saved sign-in?'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(StudioError),
        ),
        findsOneWidget,
      );
      expect(deletes, 1);

      await tester.tap(confirmButton);
      await tester.pump();
      await tester.pump();
      expect(find.text('Remove saved sign-in?'), findsOneWidget);
      expect(find.bySemanticsLabel('Removing sign-in'), findsOneWidget);
      expect(
        tester
            .widget<CircularProgressIndicator>(
              find.byType(CircularProgressIndicator),
            )
            .value,
        0.75,
      );
      await tester.tapAt(const Offset(4, 4));
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.tap(confirmButton, warnIfMissed: false);
      await tester.pump();
      expect(find.text('Remove saved sign-in?'), findsOneWidget);
      expect(deletes, 2);

      deleteGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Remove saved sign-in?'), findsNothing);
      expect(find.text('Saved sign-in removed.'), findsOneWidget);
    },
  );

  testWidgets(
    'credential file deletion holds confirmation dialog open, retries client rejection, and closes on 403 refusal',
    (tester) async {
      var mode = 'conflict';
      Completer<void>? deleteGate;
      var deletes = 0;
      final baseOverride = fixture.override!;
      fixture.override = (method, path, query, body) async {
        if (path == 'files' && method == 'DELETE') {
          deletes++;
          if (mode == 'conflict') {
            mode = 'hold';
            throw DashboardHttpException(409, path);
          }
          if (mode == 'hold') {
            deleteGate = Completer<void>();
            await deleteGate!.future;
          }
          if (mode == 'forbidden') {
            throw DashboardHttpException(403, path);
          }
        }
        return baseOverride(method, path, query, body);
      };

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: wingTheme(Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: AdminProviderFileRemoval(
            key: const ValueKey('forbidden-review'),
            createSession: () => ProviderRecovery.forFileReview(
              fixture.server.profile('personal'),
              ProviderAccess(observation),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.text('This is the file used by this Claude Code sign-in'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check file'));
      await tester.pumpAndSettle();
      await reveal(tester, 'Delete credentials');
      await tester.tap(find.text('Delete credentials'));
      await tester.pumpAndSettle();
      expect(
        find.text('Delete saved Claude Code credentials?'),
        findsOneWidget,
      );

      final confirmButton = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byTooltip('Delete credentials'),
      );
      await tester.tap(confirmButton);
      await tester.pumpAndSettle();
      expect(
        find.text('Delete saved Claude Code credentials?'),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(StudioError),
        ),
        findsOneWidget,
      );
      expect(deletes, 1);

      await tester.tap(confirmButton);
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Delete saved Claude Code credentials?'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Deleting credentials'), findsOneWidget);
      expect(
        tester
            .widget<CircularProgressIndicator>(
              find.byType(CircularProgressIndicator),
            )
            .value,
        0.75,
      );
      await tester.tapAt(const Offset(4, 4));
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.tap(confirmButton, warnIfMissed: false);
      await tester.pump();
      expect(deletes, 2);

      deleteGate!.complete();
      await tester.pumpAndSettle();
      expect(
        find.text('Delete saved Claude Code credentials?'),
        findsNothing,
      );
      expect(
        find.textContaining('No Claude Code credentials are detected.'),
        findsOneWidget,
      );

      // Non-retryable 403 refusal closes dialog into page notice and invalidates
      // the reviewed file so the user cannot blindly retry.
      observation = claude();
      mode = 'forbidden';
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('forbidden-app'),
          debugShowCheckedModeBanner: false,
          theme: wingTheme(Brightness.dark),
          home: AdminProviderFileRemoval(
            key: const ValueKey('forbidden-review'),
            createSession: () => ProviderRecovery.forFileReview(
              fixture.server.profile('personal'),
              ProviderAccess(observation),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.text('This is the file used by this Claude Code sign-in'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check file'));
      await tester.pumpAndSettle();
      await reveal(tester, 'Delete credentials');
      await tester.tap(find.text('Delete credentials'));
      await tester.pumpAndSettle();
      await tester.tap(confirmButton);
      await tester.pumpAndSettle();
      expect(
        find.text('Delete saved Claude Code credentials?'),
        findsNothing,
      );
      expect(
        find.textContaining('Hermes does not allow deletion at this location.'),
        findsOneWidget,
      );
      expect(find.text('File found'), findsNothing);
    },
  );

  testWidgets(
    'provider retry honors outstanding cleanup DELETE and preserves unknownStart across failed pull-to-refresh',
    (tester) async {
      // 1. Hold cleanup DELETE after expiry: Start again must stay disabled.
      final cleanupGate = Completer<void>();
      var starts = 0;
      var failStartTimeout = false;
      var failRead = false;
      fixture.override = (method, path, query, body) async {
        if (path == 'profiles') {
          return {
            'profiles': [
              {'name': 'personal'},
            ],
          };
        }
        if (path == 'profiles/active') return {'current': 'personal'};
        if (path == 'providers/oauth') {
          if (failRead) throw TimeoutException('offline');
          return {
            'providers': [
              {
                'id': 'nous',
                'name': 'Nous',
                'flow': 'device_code',
                'status': {'logged_in': false},
              },
            ],
          };
        }
        if (path.endsWith('/start')) {
          starts++;
          if (failStartTimeout) {
            throw TimeoutException('response lost');
          }
          return {
            'session_id': 'exp-session-$starts',
            'flow': 'device_code',
            'expires_in': 1,
            'user_code': 'WAIT-1234',
            'poll_interval': 60,
            'verification_url': 'https://example.com/sign-in',
          };
        }
        if (method == 'DELETE' && path.contains('/sessions/')) {
          await cleanupGate.future;
          return {'ok': true, 'session_id': 'exp-session-1'};
        }
        throw StateError('Unexpected $method $path');
      };

      await show(
        tester,
        AdminProviderDetail(
          createSession: () => ProviderRecovery(
            fixture.server.profile('personal'),
            providerId: 'nous',
          ),
          onKeys: (_) async {},
        ),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(starts, 1);

      // Let the 1s client deadline expire so _releaseKnown holds DELETE.
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      final retryButton = find.widgetWithText(FilledButton, 'Start again');
      expect(retryButton, findsOneWidget);
      expect(tester.widget<FilledButton>(retryButton).onPressed, isNull);
      await tester.tap(retryButton, warnIfMissed: false);
      await tester.pump();
      expect(starts, 1);

      // Release cleanup -> retry becomes admitted and reuses the session.
      cleanupGate.complete();
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(retryButton).onPressed, isNotNull);

      // 2. Dispatched start times out -> unknownStart locks admission even
      // across a failed pull-to-refresh.
      failStartTimeout = true;
      await tester.tap(retryButton);
      await tester.pumpAndSettle();
      expect(starts, 2);
      expect(
        find.textContaining('Sign-in start could not be confirmed.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Sign in'))
            .onPressed,
        isNull,
      );

      failRead = true;
      await pullToRefresh(tester, settle: true);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Sign in'))
            .onPressed,
        isNull,
      );
      await tester.tap(
        find.widgetWithText(FilledButton, 'Sign in'),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(starts, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'live stale-to-healthy health transitions preserve active inline PKCE sign-in and banner locks while signing in',
    (tester) async {
      observation = {
        'id': 'google-ai-ultra',
        'name': 'Google AI Ultra plan',
        'flow': 'pkce',
        'disconnectable': true,
        'status': {'logged_in': false},
      };
      final browser = _ProviderBrowser();
      final originalBrowser = UrlLauncherPlatform.instance;
      UrlLauncherPlatform.instance = browser;
      addTearDown(() => UrlLauncherPlatform.instance = originalBrowser);

      final startGate = Completer<void>();
      var starts = 0;
      var cancels = 0;
      final read = fixture.override!;
      fixture.override = (method, path, query, body) async {
        if (path == 'providers/oauth/google-ai-ultra/start' &&
            method == 'POST') {
          starts++;
          await startGate.future;
          return {
            'session_id': 'live-pkce-1',
            'flow': 'pkce',
            'auth_url': 'https://accounts.google.com/o/oauth2/v2/auth',
            'expires_in': 600,
            'poll_interval': 60,
          };
        }
        if (path == 'providers/oauth/sessions/live-pkce-1' &&
            method == 'DELETE') {
          cancels++;
          return {'ok': true, 'session_id': 'live-pkce-1'};
        }
        return read(method, path, query, body);
      };

      final store = ProviderAuthHealthStore();
      addTearDown(store.dispose);
      store.recordChanged(
        ProviderAuthHealth(
          provider: 'google-ai-ultra',
          providerLabel: 'Google AI Ultra plan',
          status: ProviderAuthHealthStatus.stale,
          cliCommand: 'hermes auth add google-ai-ultra',
          checkedAt: DateTime.utc(2027, 1, 1),
          detail: 'Token stale.',
          profile: 'personal',
        ),
        profile: 'personal',
      );

      await show(
        tester,
        providerRecoveryPage(
          profile: fixture.server.profile('personal'),
          providerId: 'google-ai-ultra',
          authHealthStore: store,
        ),
      );
      final bannerSignIn = find.byKey(
        const ValueKey('provider-auth-signin-google-ai-ultra'),
      );
      expect(bannerSignIn, findsOneWidget);

      // Start via docked banner: banner disables while inline start is held.
      await tester.tap(bannerSignIn);
      await tester.pump();
      expect(starts, 1);
      expect(tester.widget<IconButton>(bannerSignIn).onPressed, isNull);

      startGate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Waiting for sign-in'), findsOneWidget);
      expect(tester.widget<IconButton>(bannerSignIn).onPressed, isNull);

      // Flip live health stale -> healthy -> stale while PKCE is pending.
      store.recordChanged(
        ProviderAuthHealth(
          provider: 'google-ai-ultra',
          providerLabel: 'Google AI Ultra plan',
          status: ProviderAuthHealthStatus.healthy,
          cliCommand: 'hermes auth add google-ai-ultra',
          checkedAt: DateTime.utc(2027, 1, 1, 0, 1),
          profile: 'personal',
        ),
        profile: 'personal',
      );
      await tester.pumpAndSettle();
      expect(find.text('Waiting for sign-in'), findsOneWidget);
      expect(cancels, 0);

      store.recordChanged(
        ProviderAuthHealth(
          provider: 'google-ai-ultra',
          providerLabel: 'Google AI Ultra plan',
          status: ProviderAuthHealthStatus.stale,
          cliCommand: 'hermes auth add google-ai-ultra',
          checkedAt: DateTime.utc(2027, 1, 1, 0, 2),
          detail: 'Stale again.',
          profile: 'personal',
        ),
        profile: 'personal',
      );
      await tester.pumpAndSettle();
      expect(find.text('Waiting for sign-in'), findsOneWidget);
      expect(cancels, 0);

      // Cleanly cancel the preserved attempt.
      await tester.tap(find.byTooltip('Cancel sign-in'));
      await tester.pumpAndSettle();
      expect(cancels, 1);
      expect(find.text('Waiting for sign-in'), findsNothing);
    },
  );
}

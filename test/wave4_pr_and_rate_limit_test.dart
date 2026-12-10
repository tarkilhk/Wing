import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/app_connections.dart';
import 'package:wing/core/models/git_review.dart';
import 'package:wing/core/models/turn_failure.dart';
import 'package:wing/core/screens/administration/admin_app_connections_page.dart';
import 'package:wing/core/screens/git_review_screen.dart';
import 'package:wing/core/services/app_connections_session.dart';
import 'package:wing/core/services/git_review_session.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/turn_failure_view.dart';

import 'support/administration_fixture.dart';
import 'support/git_review_fixture.dart';

class _QuotaConnectionsFixture {
  final http = AdministrationFixture();
  bool failModelOptions = false;
  String? codexResetAtIso;
  double codexUsedPercent = 82.0;

  _QuotaConnectionsFixture() {
    http.override = (method, path, query, body) async {
      if (path == 'profiles') {
        return {
          'profiles': [
            {'name': 'work', 'is_default': true, 'display_name': 'Work'},
          ],
        };
      }
      if (path == 'env') return {};
      if (path == 'providers/oauth') {
        return {
          'providers': [
            {
              'id': 'openai-codex',
              'name': 'ChatGPT / Codex',
              'flow': 'device_code',
              'status': {
                'logged_in': true,
                'source_label': 'OAuth',
                'expires_at': DateTime.utc(2027, 1, 1).toIso8601String(),
              },
            },
            {
              'id': 'claude-code',
              'name': 'Claude Code',
              'flow': 'device_code',
              'status': {
                'logged_in': true,
                'source_label': 'OAuth',
                'expires_at': DateTime.utc(2027, 1, 1).toIso8601String(),
              },
            },
          ],
        };
      }
      if (path == 'mcp/servers') return {'servers': []};
      if (path == 'model/options') {
        if (failModelOptions) throw StateError('Model options unavailable');
        if (codexResetAtIso == null) {
          return {'providers': []};
        }
        return {
          'providers': [
            {
              'slug': 'openai-codex',
              'name': 'ChatGPT or Codex Subscription',
              'models': ['gpt-5.4'],
              'usage': {
                'windows': [
                  {
                    'label': '5h',
                    'used_percent': codexUsedPercent,
                    'resets_at': codexResetAtIso,
                  },
                ],
              },
            },
          ],
        };
      }
      throw StateError('Unexpected HTTP $method $path');
    };
    http.rpcOverride = (method, params) async {
      if (method == 'connectors.catalog') return {'connectors': []};
      if (method == 'connectors.accounts') return {'accounts': []};
      if (method == 'mcp.servers.status') {
        return {
          'checked_at': DateTime.utc(2026, 12, 10, 12).millisecondsSinceEpoch,
          'servers': [],
        };
      }
      throw StateError('Unexpected RPC $method $params');
    };
  }
}

void main() {
  const rootWorktree = GitReviewWorktree(
    path: '/work/wing',
    branch: 'feat/pr-pill',
    repo: '/work/wing',
    subagentId: null,
    goal: null,
  );
  const childWorktree = GitReviewWorktree(
    path: '/work/child',
    branch: 'feat/merged-branch',
    repo: '/work/wing',
    subagentId: 'child-1',
    goal: null,
  );

  group('#19 Git Review PR Status Pill', () {
    test('decodes stock ship-info and pr-list schemas cleanly', () {
      final openPr = GitPullRequestInfo.decodeShipInfo({
        'ghReady': true,
        'pr': {
          'url': 'https://github.com/org/repo/pull/412',
          'state': 'OPEN',
          'number': 412,
        },
      }, fallbackBranch: 'feat/pr-pill');
      expect(openPr, isNotNull);
      expect(openPr!.number, 412);
      expect(openPr.state, 'OPEN');
      expect(openPr.draft, isFalse);
      expect(openPr.branch, 'feat/pr-pill');
      expect(openPr.pillLabel, 'PR #412 · Open');
      expect(openPr.uri, Uri.parse('https://github.com/org/repo/pull/412'));

      expect(
        GitPullRequestInfo.decodeShipInfo({
          'ghReady': false,
          'pr': {
            'url': 'https://github.com/org/repo/pull/412',
            'state': 'OPEN',
            'number': 412,
          },
        }),
        isNull,
      );

      final byBranch = GitPullRequestInfo.decodePrList({
        'ghReady': true,
        'prs': [
          {
            'branch': 'feat/draft',
            'draft': true,
            'number': 413,
            'state': 'open',
            'title': 'WIP draft',
            'url': 'https://github.com/org/repo/pull/413',
          },
          {
            'branch': 'feat/merged',
            'draft': false,
            'number': 414,
            'state': 'merged',
            'title': 'Shipped',
            'url': 'https://github.com/org/repo/pull/414',
          },
          {
            'branch': 'feat/closed',
            'draft': false,
            'number': 415,
            'state': 'closed',
            'title': 'Closed',
            'url': 'javascript:alert(1)',
          },
        ],
      });
      expect(byBranch['feat/draft']?.pillLabel, 'PR #413 · Draft');
      expect(byBranch['feat/merged']?.pillLabel, 'PR #414 · Merged');
      expect(byBranch['feat/closed']?.pillLabel, 'PR #415 · Closed');
      expect(byBranch['feat/closed']?.uri, isNull);
    });

    test(
      'GitReviewSession reads ship-info best-effort without failing when gh is unavailable',
      () async {
        final fixture = GitReviewFixture();
        Map<String, dynamic>? shipInfoResponse = {
          'ghReady': true,
          'pr': {
            'url': 'https://github.com/org/repo/pull/412',
            'state': 'OPEN',
            'number': 412,
          },
        };
        var failShipInfo = false;
        fixture.override = (method, path, query, body) async {
          if (path == 'git/review/ship-info') {
            if (failShipInfo) throw StateError('404 Not Found');
            return shipInfoResponse ?? const {'ghReady': false, 'pr': null};
          }
          return fixture.readGit(method, path, query, body);
        };

        final session = GitReviewSession(
          server: fixture.server,
          requireCurrent: () {},
          readWorktrees: () async => const [rootWorktree, childWorktree],
          includePullRequest: true,
        );
        addTearDown(session.dispose);

        await session.refresh();
        expect(session.error, isNull);
        expect(session.files, hasLength(2));
        expect(session.snapshot.pullRequest?.pillLabel, 'PR #412 · Open');
        expect(
          session.snapshot.branchPullRequests['feat/pr-pill']?.number,
          412,
        );

        // Switching to a branch where ship-info fails still loads files with zero error banners.
        failShipInfo = true;
        await session.selectWorktree(childWorktree);
        expect(session.error, isNull);
        expect(session.files, hasLength(2));
        expect(session.snapshot.pullRequest, isNull);

        // ghReady: false leaves pullRequest null cleanly.
        failShipInfo = false;
        shipInfoResponse = {'ghReady': false, 'pr': null};
        await session.refresh();
        expect(session.error, isNull);
        expect(session.snapshot.pullRequest, isNull);
      },
    );

    testWidgets(
      'GitReviewScreen renders PR pill beside branch header and launches PR URL via icon-only button',
      (tester) async {
        tester.view.physicalSize = const Size(320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final fixture = GitReviewFixture();
        Map<String, dynamic> shipInfo = {
          'ghReady': true,
          'pr': {
            'url': 'https://github.com/org/repo/pull/412',
            'state': 'OPEN',
            'number': 412,
          },
        };
        fixture.override = (method, path, query, body) async {
          if (path == 'git/review/ship-info') return shipInfo;
          return fixture.readGit(method, path, query, body);
        };

        final openedUris = <Uri>[];
        final session = GitReviewSession(
          server: fixture.server,
          requireCurrent: () {},
          readWorktrees: () async => const [rootWorktree],
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: GitReviewScreen(
              session: session,
              scope: 'Phone review',
              onOpenPullRequest: (uri) async {
                openedUris.add(uri);
                return true;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('git-review-pr-pill')), findsOneWidget);
        expect(find.text('PR #412 · Open'), findsOneWidget);

        final openButton = find.byTooltip('Open pull request');
        expect(openButton, findsOneWidget);
        // Verify icon-only button has >= 48dp touch target and no adjacent text label.
        final openSize = tester.getSize(openButton);
        expect(openSize.width, greaterThanOrEqualTo(48));
        expect(openSize.height, greaterThanOrEqualTo(48));
        expect(
          find.descendant(of: openButton, matching: find.byType(Text)),
          findsNothing,
        );

        await tester.tap(openButton);
        await tester.pumpAndSettle();
        expect(openedUris, [Uri.parse('https://github.com/org/repo/pull/412')]);

        // Refresh into Draft PR state and verify label update.
        shipInfo = {
          'ghReady': true,
          'pr': {
            'url': 'https://github.com/org/repo/pull/413',
            'state': 'OPEN',
            'draft': true,
            'number': 413,
          },
        };
        await tester.tap(find.byTooltip('Refresh changed files'));
        await tester.pumpAndSettle();
        expect(find.text('PR #413 · Draft'), findsOneWidget);

        // Refresh into Merged PR state.
        shipInfo = {
          'ghReady': true,
          'pr': {
            'url': 'https://github.com/org/repo/pull/414',
            'state': 'MERGED',
            'number': 414,
          },
        };
        await tester.tap(find.byTooltip('Refresh changed files'));
        await tester.pumpAndSettle();
        expect(find.text('PR #414 · Merged'), findsOneWidget);

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });

  group('#20 Connections Rate-Limit / Plan Reset Countdown', () {
    test('decodes stock model/options quota windows and matches provider aliases', () {
      final now = DateTime.utc(2026, 12, 10, 12, 0, 0);
      final windows = AppConnectionQuotaWindow.decodeModelOptions({
        'providers': [
          {
            'slug': 'openai-codex',
            'usage': {
              'windows': [
                {
                  'label': '5h',
                  'used_percent': 82.0,
                  'resets_at': now.add(const Duration(minutes: 14)).toIso8601String(),
                  'scope': 'account',
                },
                {
                  'label': '7d',
                  'used_percent': 34.0,
                  'resets_at': now.add(const Duration(days: 3)).toIso8601String(),
                  'scope': 'account',
                },
              ],
            },
          },
          {
            'slug': 'anthropic',
            'usage': {
              'windows': [
                {
                  'label': '5h',
                  'used_percent': 100.0,
                  'resets_at': now.add(const Duration(seconds: 45)).toIso8601String(),
                  'scope': 'account',
                },
              ],
            },
          },
          {
            'slug': 'nous',
            'plan_usage': {
              'gauges': [
                {
                  'label': 'daily',
                  'title': 'Today',
                  'used_fraction': 0.9,
                  'resets_at_ms': now
                      .add(const Duration(hours: 2, minutes: 15))
                      .millisecondsSinceEpoch,
                },
              ],
            },
          },
        ],
      });

      final codex = AppConnectionQuotaWindow.lookupForProvider(
        windows,
        'openai-codex',
      );
      expect(codex, isNotNull);
      expect(codex!.remainingLabel(now), 'Resets in 14m');
      expect(codex.summaryLabel(now), '5h · 82% · Resets in 14m');
      expect(
        codex.remainingLabel(now.add(const Duration(minutes: 15))),
        'Ready',
      );

      // Claude Code OAuth id matches stock 'anthropic' slug in model/options.
      final claude = AppConnectionQuotaWindow.lookupForProvider(
        windows,
        'claude-code',
      );
      expect(claude, isNotNull);
      expect(claude!.isExhausted, isTrue);
      expect(claude.remainingLabel(now), 'Resets in 45s');
      expect(
        claude.summaryLabel(now.add(const Duration(seconds: 50))),
        '5h · Ready',
      );

      final nous = AppConnectionQuotaWindow.lookupForProvider(windows, 'nous');
      expect(nous?.summaryLabel(now), 'Today · 90% · Resets in 2h 15m');
    });

    test(
      'AppConnectionsSession attaches quota windows best-effort without breaking on failure',
      () async {
        final fixture = _QuotaConnectionsFixture()..failModelOptions = true;
        final session = AppConnectionsSession(
          fixture.http.server.profile('work'),
        );
        addTearDown(session.dispose);

        await session.refresh();
        expect(session.state.sourceErrors, isEmpty);
        expect(
          session.state.items.where((i) => i.kind == AppConnectionKind.provider),
          hasLength(2),
        );
        expect(
          session.state.items.every((i) => i.quotaWindow == null),
          isTrue,
        );

        final resetAt = DateTime.utc(2026, 12, 10, 12, 14, 0);
        fixture
          ..failModelOptions = false
          ..codexUsedPercent = 82.0
          ..codexResetAtIso = resetAt.toIso8601String();
        await session.refresh();
        final codex = session.state.items.firstWhere(
          (i) => i.id == 'provider:openai-codex',
        );
        expect(codex.quotaWindow?.usedPercent, 82.0);
        expect(codex.quotaWindow?.resetsAt, resetAt);
      },
    );

    testWidgets(
      'AdminAppConnectionsPage displays live countdown, transitions to Ready, and leaks zero timers',
      (tester) async {
        tester.view.physicalSize = const Size(320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        var currentTime = DateTime.utc(2026, 12, 10, 12, 0, 0);
        final resetAt = currentTime.add(const Duration(seconds: 3));
        final fixture = _QuotaConnectionsFixture()
          ..codexUsedPercent = 100.0
          ..codexResetAtIso = resetAt.toIso8601String();

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: AdminAppConnectionsPage(
              now: () => currentTime,
              createSession: () =>
                  AppConnectionsSession(fixture.http.server.profile('work')),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(
          find.byKey(const ValueKey('connection-quota-provider:openai-codex')),
          findsOneWidget,
        );
        expect(find.text('5h · 100% · Resets in 3s'), findsOneWidget);

        // Advance clock by 2 seconds -> live timer ticks down to 1s.
        currentTime = currentTime.add(const Duration(seconds: 2));
        await tester.pump(const Duration(seconds: 2));
        expect(find.text('5h · 100% · Resets in 1s'), findsOneWidget);

        // Advance past resetAt -> transitions to Ready and stops scheduling timers.
        currentTime = currentTime.add(const Duration(seconds: 2));
        await tester.pump(const Duration(seconds: 2));
        expect(find.text('5h · Ready'), findsOneWidget);

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.http.server.close();
      },
    );
  });

  group('#20 TurnFailureView Live Countdown & 1-Tap Retry', () {
    testWidgets(
      'displays live countdown, unlocks 1-tap Retry turn when reset elapses, and cancels timer on dispose',
      (tester) async {
        tester.view.physicalSize = const Size(320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        var currentTime = DateTime.utc(2026, 12, 10, 12, 0, 0);
        final resetAt = currentTime.add(const Duration(minutes: 2));
        var retries = 0;

        final failure = TurnFailure.fromCompletion({
          'status': 'error',
          'error': 'Rate limit exceeded',
          'error_surface': {
            'layer': 'billing',
            'code': 'rate_limited',
            'retryable': false,
            'resets_at': resetAt.millisecondsSinceEpoch ~/ 1000,
          },
        })!;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: TurnFailureView(
                  failure: failure,
                  now: () => currentTime,
                  onRetry: () => retries++,
                ),
              ),
            ),
          ),
        );

        expect(find.text('Resets in 2m'), findsOneWidget);
        // Not retryable yet while countdown is active.
        expect(find.byTooltip('Retry turn'), findsNothing);

        // Advance 1 minute -> Resets in 1m.
        currentTime = currentTime.add(const Duration(minutes: 1));
        await tester.pump(const Duration(minutes: 1));
        expect(find.text('Resets in 1m'), findsOneWidget);
        expect(find.byTooltip('Retry turn'), findsNothing);

        // Advance past resetAt -> Ready to retry + 48dp icon-only Retry turn button appears!
        currentTime = currentTime.add(const Duration(minutes: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Ready to retry'), findsOneWidget);

        final retryButton = find.byTooltip('Retry turn');
        expect(retryButton, findsOneWidget);
        final size = tester.getSize(retryButton);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
        expect(
          find.descendant(of: retryButton, matching: find.byType(Text)),
          findsNothing,
        );

        await tester.ensureVisible(retryButton);
        await tester.tap(retryButton);
        await tester.pump();
        expect(retries, 1);

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'shows 1-tap Retry turn immediately for retryable failures and hides when onRetry is null',
      (tester) async {
        var retries = 0;
        final retryableFailure = TurnFailure.fromCompletion({
          'status': 'error',
          'error': 'Temporary streaming interruption',
          'error_surface': {
            'layer': 'streaming',
            'code': 'stream_interrupted',
            'retryable': true,
          },
        })!;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Scaffold(
              body: TurnFailureView(
                failure: retryableFailure,
                onRetry: () => retries++,
              ),
            ),
          ),
        );

        final retryButton = find.byTooltip('Retry turn');
        expect(retryButton, findsOneWidget);
        await tester.tap(retryButton);
        await tester.pump();
        expect(retries, 1);

        // Without onRetry callback, Retry turn button is omitted (100% backwards-compatible).
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Scaffold(body: TurnFailureView(failure: retryableFailure)),
          ),
        );
        expect(find.byTooltip('Retry turn'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

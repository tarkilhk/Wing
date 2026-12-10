import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/screens/git_review_screen.dart';
import 'package:wing/core/models/git_review.dart';
import 'package:wing/core/services/git_review_session.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'support/git_review_fixture.dart';
import 'support/form_family_capture.dart';

void main() {
  const root = GitReviewWorktree(
    path: '/work/wing',
    branch: 'main',
    repo: '/work/wing',
    subagentId: null,
    goal: null,
  );
  setUpAll(() async {
    await loadFormFamilyFonts();
    if (const bool.fromEnvironment('CAPTURE_FORM_FAMILY')) {
      const directory = String.fromEnvironment('CAPTURE_FONT_DIR');
      await (FontLoader('monospace')..addFont(
            File(
              '$directory/RobotoMono-Regular.ttf',
            ).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    }
  });
  testWidgets('leaving a diff retires held clipboard failure', (tester) async {
    final fixture = GitReviewFixture();
    final session = GitReviewSession(
      server: fixture.server,
      readWorktrees: () async => const [root],
      requireCurrent: () {},
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.dark),
        home: GitReviewScreen(session: session, scope: 'Phone review'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('lib/phone.dart'));
    await tester.pumpAndSettle();
    final held = Completer<void>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') await held.future;
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.tap(find.byTooltip('Copy hunk reference'));
    await tester.pump();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('notes/phone-review.txt'));
    await tester.pumpAndSettle();
    held.completeError(StateError('Clipboard unavailable'));
    await tester.pumpAndSettle();
    expect(
      find.text('The reference could not be copied. Try again.'),
      findsNothing,
    );
    expect(find.text('Reference copied'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('removed branch can choose the single surviving checkout', (
    tester,
  ) async {
    final fixture = GitReviewFixture();
    const child = GitReviewWorktree(
      path: '/work/child',
      branch: 'agent/mobile-layout',
      repo: '/work/wing',
      subagentId: 'child-17',
      goal: null,
    );
    var reported = [root, child];
    final session = GitReviewSession(
      server: fixture.server,
      requireCurrent: () {},
      readWorktrees: () async => reported,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(Brightness.dark),
        home: GitReviewScreen(session: session, scope: 'Phone review'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Choose branch'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('agent/mobile-layout'));
    await tester.pumpAndSettle();
    expect(session.workspace, child.path);
    reported = [root];
    final before = fixture.requests.length;
    await tester.tap(find.byTooltip('Refresh changed files'));
    await tester.pumpAndSettle();
    expect(fixture.requests.length, before);
    expect(session.files, isEmpty);
    expect(find.textContaining('no longer reported'), findsOneWidget);
    await tester.tap(find.byTooltip('Choose branch'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('main'));
    await tester.pumpAndSettle();
    expect(session.workspace, root.path);
    expect(fixture.requests.last.$3['path'], root.path);
    expect(find.text('lib/phone.dart'), findsOneWidget);
    expect(find.byTooltip('Choose branch'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('nullable Git branch labels ${brightness.name} $scale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final fixture = GitReviewFixture();
        final session = GitReviewSession(
          server: fixture.server,
          requireCurrent: () {},
          readWorktrees: () async => const [
            GitReviewWorktree(
              path: '/work/wing',
              branch: null,
              repo: null,
              subagentId: null,
              goal: null,
            ),
            GitReviewWorktree(
              path: '/work/child',
              branch: null,
              repo: null,
              subagentId: 'child-17',
              goal: null,
            ),
            GitReviewWorktree(
              path: '/work/layout',
              branch: 'agent/mobile-layout',
              repo: '/work/wing',
              subagentId: 'child-18',
              goal: null,
            ),
          ],
        );
        await tester.pumpWidget(
          RepaintBoundary(
            key: formFamilyCapture,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: GitReviewScreen(session: session, scope: 'Phone review'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Choose branch'));
        await tester.pumpAndSettle();
        final choices = find.byType(CheckedPopupMenuItem<GitReviewWorktree>);
        for (final path in ['/work/wing', '/work/child']) {
          expect(
            find.descendant(of: choices, matching: find.text(path)),
            findsOneWidget,
          );
        }
        expect(
          find.descendant(
            of: choices,
            matching: find.text('agent/mobile-layout'),
          ),
          findsOneWidget,
        );
        expect(find.text('Detached checkout'), findsNothing);
        await captureFormFamily(
          tester,
          'git-unknown-branches-${brightness.name}-$scale',
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
      testWidgets('empty Git checkout ${brightness.name} $scale', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final fixture = GitReviewFixture();
        final session = GitReviewSession(
          server: fixture.server,
          requireCurrent: () {},
          readWorktrees: () async => const [],
        );
        await tester.pumpWidget(
          RepaintBoundary(
            key: formFamilyCapture,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: GitReviewScreen(session: session, scope: 'Phone review'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('No local Git checkout reported'),
          findsOneWidget,
        );
        expect(find.text('lib/phone.dart'), findsNothing);
        expect(fixture.requests, isEmpty);
        await captureFormFamily(
          tester,
          'git-no-checkout-${brightness.name}-$scale',
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
      testWidgets('Git branch selection ${brightness.name} $scale', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final fixture = GitReviewFixture();
        final session = GitReviewSession(
          server: fixture.server,
          requireCurrent: () {},
          readWorktrees: () async => const [
            GitReviewWorktree(
              path: '/work/wing',
              branch: 'main',
              repo: '/work/wing',
              subagentId: null,
              goal: null,
            ),
            GitReviewWorktree(
              path: '/work/child',
              branch: 'agent/mobile-layout',
              repo: '/work/wing',
              subagentId: 'child-17',
              goal: 'Improve phone layout',
            ),
          ],
        );
        await tester.pumpWidget(
          RepaintBoundary(
            key: formFamilyCapture,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: GitReviewScreen(
                session: session,
                scope: 'Phone improvements',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Choose branch'));
        await tester.pumpAndSettle();
        await captureFormFamily(
          tester,
          'git-branches-${brightness.name}-$scale',
        );
        fixture.listGate = Completer<void>();
        await tester.tap(
          find.ancestor(
            of: find.text('agent/mobile-layout'),
            matching: find.byType(CheckedPopupMenuItem<GitReviewWorktree>),
          ),
        );
        await tester.pump();
        for (
          var frame = 0;
          frame < 12 &&
              find
                  .byType(CheckedPopupMenuItem<GitReviewWorktree>)
                  .evaluate()
                  .isNotEmpty;
          frame++
        ) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(
          find.byType(CheckedPopupMenuItem<GitReviewWorktree>),
          findsNothing,
        );
        expect(find.byType(StudioLoading), findsOneWidget);
        expect(session.files, isEmpty);
        expect(find.text('Agent child-17'), findsOneWidget);
        await captureFormFamily(
          tester,
          'git-branch-pending-${brightness.name}-$scale',
        );
        fixture.fail = true;
        fixture.listGate!.complete();
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Changed files could not load for this branch'),
          findsOneWidget,
        );
        await captureFormFamily(
          tester,
          'git-branch-failure-${brightness.name}-$scale',
        );
        fixture.fail = false;
        await tester.tap(find.byTooltip('Refresh changed files'));
        await tester.pumpAndSettle();
        expect(find.text('lib/phone.dart'), findsOneWidget);
        expect(fixture.requests.last.$3['path'], '/work/child');
        await captureFormFamily(
          tester,
          'git-branch-ready-${brightness.name}-$scale',
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
      testWidgets('Git review controls ${brightness.name} $scale', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final fixture = GitReviewFixture()..listGate = Completer<void>();
        final session = GitReviewSession(
          server: fixture.server,
          readWorktrees: () async => const [root],
          requireCurrent: () {},
        );
        await tester.pumpWidget(
          RepaintBoundary(
            key: formFamilyCapture,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: GitReviewScreen(
                session: session,
                scope: 'Personal · Phone improvements',
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(find.byType(StudioLoading), findsOneWidget);
        await captureFormFamily(
          tester,
          'git-loading-${brightness.name}-$scale',
        );
        fixture.listGate!.complete();
        await tester.pumpAndSettle();
        expect(find.text('lib/phone.dart'), findsOneWidget);
        await captureFormFamily(tester, 'git-files-${brightness.name}-$scale');
        fixture.diffGate = Completer<void>();
        await tester.ensureVisible(find.text('lib/phone.dart'));
        await tester.tap(find.text('lib/phone.dart'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(find.byType(StudioLoading), findsOneWidget);
        fixture.fail = true;
        fixture.diffGate!.complete();
        await tester.pumpAndSettle();
        expect(find.textContaining('This diff could not load'), findsOneWidget);
        fixture.fail = false;
        await tester.tap(find.byTooltip('Reload diff'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Staged'));
        await tester.tap(find.text('Staged'));
        await tester.pumpAndSettle();
        expect(fixture.requests.last.$3['staged'], 'true');
        await captureFormFamily(tester, 'git-diff-${brightness.name}-$scale');
        String? copied;
        final held = Completer<void>();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String;
              await held.future;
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
        final copy = find.byTooltip('Copy hunk reference');
        await tester.scrollUntilVisible(
          copy,
          160,
          scrollable: find
              .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.tap(copy);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(find.byType(StudioLoading), findsOneWidget);
        held.complete();
        await tester.pumpAndSettle();
        expect(copied, contains('lib/phone.dart (staged)'));
        expect(find.text('Reference copied'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}

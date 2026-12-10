import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/git_review.dart';
import 'package:wing/core/services/git_review_session.dart';
import 'support/git_review_fixture.dart';

void main() {
  const root = GitReviewWorktree(
    path: '/work/wing',
    branch: 'main',
    repo: '/work/wing',
    subagentId: null,
    goal: null,
  );
  const child = GitReviewWorktree(
    path: '/work/child',
    branch: 'agent/mobile-layout',
    repo: '/work/wing',
    subagentId: 'child-17',
    goal: 'Improve phone layout',
  );

  test('stock worktree metadata retains owner and nullable branch facts', () {
    final rows = GitReviewWorktree.decode({
      'worktrees': [
        {
          'path': child.path,
          'branch': child.branch,
          'repo': child.repo,
          'subagent_id': child.subagentId,
          'goal': child.goal,
        },
        {'path': '/work/detached', 'branch': null, 'repo': null},
      ],
    });
    expect(rows.first.subagentId, 'child-17');
    expect(rows.first.goal, 'Improve phone layout');
    expect(rows.last.branch, isNull);
    expect(
      () => GitReviewWorktree.decode({
        'worktrees': [
          {'path': 'relative'},
        ],
      }),
      throwsFormatException,
    );
  });

  test(
    'branch selection clears old diff and uses only reported checkout paths',
    () async {
      final fixture = GitReviewFixture();
      var reported = [
        root,
        child,
        const GitReviewWorktree(
          path: '/work/child',
          branch: 'agent/mobile-layout',
          repo: '/work/wing',
          subagentId: 'child-18',
          goal: 'Review phone layout',
        ),
      ];
      final session = GitReviewSession(
        server: fixture.server,
        requireCurrent: () {},
        readWorktrees: () async => reported,
      );
      addTearDown(session.dispose);
      await session.refresh();
      expect(session.worktrees, hasLength(2));
      await session.open(session.files.first);
      expect(session.diff, isNotNull);
      fixture.listGate = Completer<void>();
      final selection = session.selectWorktree(child);
      expect(session.loading, isTrue);
      expect(session.selected, isNull);
      expect(session.diff, isNull);
      expect(session.files, isEmpty);
      await Future<void>.delayed(Duration.zero);
      fixture.listGate!.complete();
      await selection;
      expect(fixture.requests.last.$3['path'], child.path);
      await session.open(session.files.first);
      expect(fixture.requests.last.$3['path'], child.path);
      expect(session.selectedWorktree?.subagentId, 'child-17');
      expect(session.workspaceContributors, hasLength(2));
      reported = [root];
      final before = fixture.requests.length;
      await session.refresh();
      expect(fixture.requests.length, before);
      expect(session.files, isEmpty);
      expect(session.error, contains('no longer reported'));
      await session.selectWorktree(session.worktrees.single);
      expect(session.workspace, '/work/wing');
      expect(session.files, isNotEmpty);
    },
  );

  test('retired branch selection cannot publish its held result', () async {
    final fixture = GitReviewFixture();
    final session = GitReviewSession(
      server: fixture.server,
      requireCurrent: () {},
      readWorktrees: () async => [root, child],
    );
    await session.refresh();
    fixture.listGate = Completer<void>();
    final pending = session.selectWorktree(child);
    await Future<void>.delayed(Duration.zero);
    session.dispose();
    fixture.listGate!.complete();
    await pending;
    expect(session.files, isEmpty);
  });

  test(
    'owner changes during a held branch read retire its same-path result',
    () async {
      final fixture = GitReviewFixture();
      var current = true;
      final session = GitReviewSession(
        server: fixture.server,
        requireCurrent: () {
          if (!current) throw StateError('Conversation owner changed.');
        },
        readWorktrees: () async => [root, child],
      );
      addTearDown(session.dispose);
      await session.refresh();
      fixture.listGate = Completer<void>();
      final pending = session.selectWorktree(child);
      await Future<void>.delayed(Duration.zero);
      current = false;
      fixture.listGate!.complete();
      await pending;
      expect(session.files, isEmpty);
      expect(session.observed, isFalse);
      expect(session.error, isNotNull);
    },
  );

  test('all and staged comparisons use exact stock read-only routes', () async {
    final fixture = GitReviewFixture();
    final session = GitReviewSession(
      server: fixture.server,
      requireCurrent: () {},
      readWorktrees: () async => const [
        GitReviewWorktree(
          path: '/work/phone app',
          branch: 'main',
          repo: '/work/phone app',
          subagentId: null,
          goal: null,
        ),
      ],
    );
    addTearDown(session.dispose);
    await session.refresh();
    expect(session.files, hasLength(2));
    await session.open(session.files.first);
    expect(fixture.requests.last.$2, 'git/file-diff');
    expect(fixture.requests.last.$3, {
      'path': '/work/phone app',
      'file': 'lib/phone.dart',
    });
    await session.open(
      session.files.first,
      comparison: GitReviewComparison.staged,
    );
    expect(fixture.requests.last.$2, 'git/review/diff');
    expect(fixture.requests.last.$3['staged'], 'true');
    final before = fixture.requests.length;
    await session.open(
      session.files.last,
      comparison: GitReviewComparison.staged,
    );
    expect(fixture.requests.length, before);
    expect(
      fixture.requests.every((read) => read.$1 == 'GET' && read.$4 == null),
      true,
    );
  });

  test(
    'repeated pending selection coalesces while another comparison supersedes it',
    () async {
      final fixture = GitReviewFixture();
      final session = GitReviewSession(
        server: fixture.server,
        readWorktrees: () async => const [root],
        requireCurrent: () {},
      );
      addTearDown(session.dispose);
      await session.refresh();
      fixture.diffGate = Completer<void>();
      final first = session.open(session.files.first);
      await Future<void>.delayed(Duration.zero);
      await session.open(session.files.first);
      expect(
        fixture.requests.where((call) => call.$2 == 'git/file-diff'),
        hasLength(1),
      );
      final staged = session.open(
        session.files.first,
        comparison: GitReviewComparison.staged,
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        fixture.requests.where((call) => call.$2 == 'git/review/diff'),
        hasLength(1),
      );
      fixture.diffGate!.complete();
      await Future.wait([first, staged]);
      expect(session.comparison, GitReviewComparison.staged);
      expect(session.diff, isNotNull);
      expect(session.loading, false);
    },
  );

  test('changed line references distinguish old and new line numbers', () {
    final diff = GitReviewDiff(GitReviewFixture.sourceDiff);
    final removed = diff.lines.singleWhere((line) => line.removed);
    final added = diff.lines.where((line) => line.added).toList();
    expect(removed.oldLine, 8);
    expect(
      removed.reference('lib/phone.dart', GitReviewComparison.staged),
      contains('old version; staged'),
    );
    expect(added.map((line) => line.newLine), [8, 9]);
    expect(
      diff.lines
          .singleWhere((line) => line.hunk)
          .reference('lib/phone.dart', GitReviewComparison.all),
      contains('@@ -8,2 +8,3 @@'),
    );
    expect(
      diff.lines
          .where((line) => line.text.startsWith('+++'))
          .single
          .canReference,
      false,
    );
  });

  test(
    'leaving a held diff retires publication and owner changes prevent reads',
    () async {
      final fixture = GitReviewFixture();
      var current = true;
      final session = GitReviewSession(
        server: fixture.server,
        readWorktrees: () async => const [root],
        requireCurrent: () {
          if (!current) throw StateError('Conversation owner changed.');
        },
      );
      addTearDown(session.dispose);
      await session.refresh();
      fixture.diffGate = Completer<void>();
      final opening = session.open(session.files.first);
      await Future<void>.delayed(Duration.zero);
      expect(session.loading, true);
      session.showFiles();
      fixture.diffGate!.complete();
      await opening;
      expect(session.selected, null);
      expect(session.diff, null);
      current = false;
      final count = fixture.requests.length;
      await session.open(session.files.first);
      expect(fixture.requests.length, count);
      expect(session.error, isNotNull);
    },
  );

  test(
    'reported parent lane is selected before an earlier child lane',
    () async {
      final fixture = GitReviewFixture();
      final session = GitReviewSession(
        server: fixture.server,
        requireCurrent: () {},
        readWorktrees: () async => [child, root],
      );
      addTearDown(session.dispose);
      await session.refresh();
      expect(session.workspace, root.path);
      expect(fixture.requests.single.$3['path'], root.path);
    },
  );

  test('a child-only report selects its first actual checkout', () async {
    final fixture = GitReviewFixture();
    final session = GitReviewSession(
      server: fixture.server,
      requireCurrent: () {},
      readWorktrees: () async => [child],
    );
    addTearDown(session.dispose);
    await session.refresh();
    expect(session.worktrees, [child]);
    expect(session.workspace, child.path);
    expect(fixture.requests.single.$3['path'], child.path);
  });

  test(
    'an empty report is observed without dispatching host Git reads',
    () async {
      final fixture = GitReviewFixture();
      final session = GitReviewSession(
        server: fixture.server,
        requireCurrent: () {},
        readWorktrees: () async => const [],
      );
      addTearDown(session.dispose);
      await session.refresh();
      expect(session.observed, isTrue);
      expect(session.workspace, isNull);
      expect(session.worktrees, isEmpty);
      expect(session.files, isEmpty);
      expect(session.error, isNull);
      expect(fixture.requests, isEmpty);
    },
  );

  test('a failed report is not observed as an empty checkout list', () async {
    final fixture = GitReviewFixture();
    final session = GitReviewSession(
      server: fixture.server,
      requireCurrent: () {},
      readWorktrees: () async =>
          throw StateError('Worktree report unavailable.'),
    );
    addTearDown(session.dispose);
    await session.refresh();
    expect(session.observed, isFalse);
    expect(session.workspace, isNull);
    expect(session.error, isNotNull);
    expect(fixture.requests, isEmpty);
  });

  test('replaced owner retires a held same-path worktree report', () async {
    final fixture = GitReviewFixture();
    var current = true;
    final report = Completer<List<GitReviewWorktree>>();
    final session = GitReviewSession(
      server: fixture.server,
      requireCurrent: () {
        if (!current) throw StateError('Conversation owner changed.');
      },
      readWorktrees: () => report.future,
    );
    addTearDown(session.dispose);
    final refreshing = session.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(session.loading, isTrue);
    current = false;
    report.complete([root]);
    await refreshing;
    expect(session.observed, isFalse);
    expect(session.worktrees, isEmpty);
    expect(session.files, isEmpty);
    expect(session.error, isNotNull);
    expect(fixture.requests, isEmpty);
  });

  test(
    'replaced owner retires a held diff from the same reported path',
    () async {
      final fixture = GitReviewFixture();
      var current = true;
      final session = GitReviewSession(
        server: fixture.server,
        requireCurrent: () {
          if (!current) throw StateError('Conversation owner changed.');
        },
        readWorktrees: () async => [root],
      );
      addTearDown(session.dispose);
      await session.refresh();
      fixture.diffGate = Completer<void>();
      final opening = session.open(session.files.first);
      await Future<void>.delayed(Duration.zero);
      current = false;
      fixture.diffGate!.complete();
      await opening;
      expect(session.diff, isNull);
      expect(session.error, isNotNull);
      expect(session.loading, isFalse);
    },
  );
}

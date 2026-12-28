import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wing/core/models/backend_update.dart';
import 'package:wing/core/services/backend_update_channels.dart';

void main() {
  test('only a valid finished receipt establishes a terminal outcome', () {
    for (final outcome in [
      'running',
      'success',
      'partial',
      'failed',
      'refused',
      'unknown',
    ]) {
      for (final finished in [null, '2026-11-13T05:00:00Z']) {
        final receipt = BackendUpdateReceipt.fromJson({
          'action_id': 'accepted-action',
          'outcome': outcome,
          'finished_at': finished,
        });
        expect(receipt, isNotNull);
        expect(receipt!.actionId, 'accepted-action');
        expect(receipt.pid, isNull);
        expect(
          receipt.terminal,
          finished != null &&
              ['success', 'partial', 'failed', 'refused'].contains(outcome),
        );
      }
    }
    for (final finished in ['', 'invalid', 42]) {
      expect(
        BackendUpdateReceipt.fromJson({
          'action_id': 'accepted-action',
          'outcome': 'success',
          'finished_at': finished,
        }),
        isNull,
      );
    }
  });

  test('invalid counts cannot grant update eligibility', () {
    for (final count in [null, -2, '2', 2.5, double.nan, true]) {
      final check = BackendUpdateCheck.fromJson({
        'behind': count,
        'can_apply': true,
        'update_available': true,
      });
      expect(check.failed, isTrue);
      expect(check.canStart, isFalse);
      expect(check.behind, isNull);
    }
  });
  test('unknown release count and failed check are distinct stock results', () {
    final release = BackendUpdateCheck.fromJson({
      'behind': -1,
      'can_apply': true,
      'update_available': true,
      'rollback_to': ' 0.21.6 ',
      'message': ' This moves back to stable. ',
    });
    expect(release.behind, isNull);
    expect(release.failed, isFalse);
    expect(release.canStart, isTrue);
    expect(release.rollbackTo, '0.21.6');
    expect(release.message, 'This moves back to stable.');
    expect(
      BackendUpdateCheck.fromJson({'can_apply': true, 'behind': null}).failed,
      isTrue,
    );
    expect(
      BackendUpdateCheck.fromJson({'can_apply': false, 'behind': null}).failed,
      isFalse,
    );
  });
  test('parses stock commit summaries and epoch seconds in server order', () {
    final check = BackendUpdateCheck.fromJson({
      'commits': [
        {
          'summary': ' Latest change ',
          'sha': 'abc1234',
          'author': 'Ada',
          'at': 1789646400,
        },
        {'summary': 'Earlier change', 'at': 1789560000},
      ],
    });
    expect(check.commits.map((c) => c.summary), [
      'Latest change',
      'Earlier change',
    ]);
    expect(check.commits.first.sha, 'abc1234');
    expect(check.commits.first.author, 'Ada');
    expect(check.commits.first.date?.millisecondsSinceEpoch, 1789646400000);
    expect(() => check.commits.clear(), throwsUnsupportedError);
  });

  test(
    'unusable changelog rows cannot break independent update eligibility',
    () {
      for (final rows in [
        null,
        'not a list',
        [
          null,
          42,
          {'summary': ''},
          {'summary': true},
        ],
      ]) {
        final check = BackendUpdateCheck.fromJson({
          'current_version': '1.2.3',
          'update_available': true,
          'can_apply': true,
          'behind': -1,
          'commits': rows,
        });
        expect(check.canStart, isTrue);
        expect(check.currentVersion, '1.2.3');
        expect(check.commits, isEmpty);
      }
    },
  );

  test(
    'unknown timestamps and metadata remain absent without losing summaries',
    () {
      for (final at in [
        null,
        0,
        -1,
        'yesterday',
        double.infinity,
        999999999999999999,
      ]) {
        final commit = BackendUpdateCommit.fromJson({
          'summary': 'A change',
          'at': at,
          'sha': [],
          'author': false,
        });
        expect(commit?.summary, 'A change');
        expect(commit?.date, isNull);
        expect(commit?.sha, isNull);
        expect(commit?.author, isNull);
      }
    },
  );

  test('BackendUpdateStatus.latestLine returns the freshest single-line log entry', () {
    final empty = BackendUpdateStatus.fromJson({
      'running': true,
      'action_id': 'action-1',
      'lines': ['   ', '\n\t'],
    });
    expect(empty?.latestLine, isNull);

    final populated = BackendUpdateStatus.fromJson({
      'running': true,
      'action_id': 'action-1',
      'lines': [
        'Fetching origin',
        '  Installing\thermes-agent\r\nfrom wheel  ',
      ],
    });
    expect(populated?.latestLine, 'Installing hermes-agent from wheel');
  });

  test(
    'BackendUpdateCheck.fromJson parses stock channel metadata and derives channel selection',
    () {
      final check = BackendUpdateCheck.fromJson({
        'current_version': '1.1.0',
        'install_method': 'git',
        'behind': 3,
        'update_available': true,
        'can_apply': true,
        'channel': ' canary ',
        'branch': ' main ',
        'source_version': ' 1.2.0-canary.1 ',
        'ahead_of_release': true,
        'channel_selectable': true,
      });
      expect(check.channel, 'canary');
      expect(check.branch, 'main');
      expect(check.sourceVersion, '1.2.0-canary.1');
      expect(check.aheadOfRelease, isTrue);
      expect(check.channelSelectable, isTrue);

      final derived = BackendUpdateChannel.fromCheck(check);
      expect(derived, isNotNull);
      expect(derived!.name, 'canary');
      expect(derived.branch, 'main');
      expect(derived.targetVersion, '1.2.0-canary.1');
      expect(derived.aheadOfRelease, isTrue);
      expect(derived.canSelect, isTrue);

      final locked = BackendUpdateCheck.fromJson({
        'current_version': '1.1.0',
        'install_method': 'git',
        'behind': 0,
        'update_available': false,
        'can_apply': true,
        'channel': 'stable',
        'channel_selectable': false,
      });
      expect(locked.channelSelectable, isFalse);
      expect(BackendUpdateChannel.fromCheck(locked)!.canSelect, isFalse);
    },
  );

  test(
    'BackendUpdateCheck.withComparison preserves stock channel metadata',
    () {
      final original = BackendUpdateCheck.fromJson({
        'current_version': '1.1.1+840.gc625f0c',
        'install_method': 'git',
        'behind': -1,
        'update_available': true,
        'can_apply': true,
        'channel': 'main',
        'branch': 'main',
        'source_version': null,
        'ahead_of_release': false,
        'channel_selectable': true,
        'commits': <Map<String, dynamic>>[],
      });
      final enriched = original.withComparison(
        behind: 1914,
        commits: [
          BackendUpdateCommit(
            summary: 'Newest upstream fix',
            sha: 'd9f99b0',
            author: 'Ada',
            date: DateTime.utc(2026, 12, 28, 15, 28),
          ),
        ],
        comparisonSource: BackendUpdateComparisonSource.github,
      );
      expect(enriched.behind, 1914);
      expect(enriched.commits.single.summary, 'Newest upstream fix');
      expect(enriched.comparisonSource, BackendUpdateComparisonSource.github);
      expect(enriched.channel, 'main');
      expect(enriched.branch, 'main');
      expect(enriched.channelSelectable, isTrue);
      expect(enriched.canStart, isTrue);
    },
  );

  test(
    'officialHermesRepository matches only stock NousResearch/hermes-agent',
    () {
      for (final origin in [
        'https://github.com/NousResearch/hermes-agent.git',
        'https://github.com/nousresearch/hermes-agent/',
        'git@github.com:NousResearch/hermes-agent.git',
        'ssh://git@github.com/NousResearch/hermes-agent',
      ]) {
        expect(officialHermesRepository(origin), 'NousResearch/hermes-agent');
      }
      for (final other in [
        null,
        '',
        'https://github.com/someone/hermes-agent.git',
        'git@github.com:NousResearch/other-repo.git',
        'https://gitea.example.com/NousResearch/hermes-agent.git',
        'http://github.com/NousResearch/hermes-agent.git',
      ]) {
        expect(officialHermesRepository(other), isNull);
      }
    },
  );

  test(
    'selectGitHubComparePage avoids page 1 diffs for ranges of 40+ commits',
    () {
      for (var n = 40; n <= 10000; n++) {
        final (perPage, page) = selectGitHubComparePage(n);
        final remainder = n % perPage;
        final onLast = remainder == 0 ? perPage : remainder;
        expect(page, greaterThanOrEqualTo(2), reason: 'n=$n');
        expect(onLast, greaterThanOrEqualTo(20), reason: 'n=$n');
        expect(perPage, inInclusiveRange(20, 100), reason: 'n=$n');
      }
      expect(selectGitHubComparePage(1), (40, 1));
      expect(selectGitHubComparePage(39), (40, 1));
      expect(selectGitHubComparePage(423), (25, 17));
      expect(selectGitHubComparePage(1914), (22, 87));
      expect(selectGitHubComparePage(10000), (20, 500));
    },
  );

  test(
    'readOfficialGitHubComparison paginates large ranges newest-first without credentials',
    () async {
      const base = 'c625f0c1db684a89b6ef81fb411c4da608c90fa3';
      const target = 'd9f99b0875aa27a4e6ca120a87840432f18ec2c9';
      final requested = <Uri>[];
      final client = MockClient((request) async {
        requested.add(request.url);
        expect(request.headers.containsKey('authorization'), isFalse);
        expect(request.headers['Accept'], 'application/vnd.github+json');
        if (request.url.queryParameters['per_page'] == '1' &&
            request.url.queryParameters['page'] == '2') {
          return http.Response(
            jsonEncode({'ahead_by': 1914, 'total_commits': 1914, 'commits': []}),
            200,
          );
        }
        expect(request.url.queryParameters, {'per_page': '22', 'page': '87'});
        final rows = [
          for (var i = 1; i <= 22; i++)
            {
              'sha': '${i.toRadixString(16).padLeft(7, '0')}${'a' * 33}',
              'commit': {
                'message': 'Commit #$i\n\nBody line',
                'author': {'name': 'Author $i'},
                'committer': {
                  'date':
                      '2026-12-28T01:${(i % 60).toString().padLeft(2, '0')}:00Z',
                },
              },
            },
        ];
        return http.Response(
          jsonEncode({'ahead_by': 1914, 'commits': rows}),
          200,
        );
      });

      final comparison = await readOfficialGitHubComparison(
        'NousResearch/hermes-agent',
        base,
        target,
        client: client,
      );
      expect(requested, hasLength(2));
      expect(comparison, isNotNull);
      expect(comparison!.behind, 1914);
      expect(comparison.commits, hasLength(20));
      expect(comparison.commits.first.summary, 'Commit #22');
      expect(comparison.commits.first.sha, '0000016');
      expect(comparison.commits.first.author, 'Author 22');
      expect(comparison.commits.last.summary, 'Commit #3');
    },
  );

  test(
    'readOfficialGitHubComparison paginates on total_commits cap while preserving ahead_by',
    () async {
      const base = 'e5eb6b36fe78eb012cefd1f5f436cd458411b8b3';
      const target = '750c82d8c6ea29fe0d431cd71d4baef86692eb64';
      final requested = <Map<String, String>>[];
      final client = MockClient((request) async {
        requested.add(request.url.queryParameters);
        if (request.url.queryParameters['per_page'] == '1') {
          return http.Response(
            jsonEncode({
              'ahead_by': 31598,
              'total_commits': 10000,
              'commits': [],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'ahead_by': 31598,
            'commits': [
              {
                'sha': '750c82d8c6ea29fe0d431cd71d4baef86692eb64',
                'commit': {
                  'message': 'Newest commit',
                  'author': {'name': 'Ada'},
                  'committer': {'date': '2026-12-11T01:25:59Z'},
                },
              },
            ],
          }),
          200,
        );
      });

      final comparison = await readOfficialGitHubComparison(
        'NousResearch/hermes-agent',
        base,
        target,
        client: client,
      );
      expect(requested, [
        {'per_page': '1', 'page': '2'},
        {'per_page': '20', 'page': '500'},
      ]);
      expect(comparison?.behind, 31598);
      expect(comparison?.commits.single.summary, 'Newest commit');
      expect(comparison?.commits.single.sha, '750c82d');
    },
  );

  test(
    'readOfficialGitHubComparison handles small ranges, partial failures, 404s and non-official repos',
    () async {
      const base = '1111111111111111111111111111111111111111';
      const target = '2222222222222222222222222222222222222222';

      var calls = 0;
      final nonOfficialClient = MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      });
      expect(
        await readOfficialGitHubComparison(
          'private/hermes-agent',
          base,
          target,
          client: nonOfficialClient,
        ),
        isNull,
      );
      expect(
        await readOfficialGitHubComparison(
          'NousResearch/hermes-agent',
          base,
          base,
          client: nonOfficialClient,
        ),
        isNull,
      );
      expect(calls, 0);

      // 404 for local-only commit returns null.
      expect(
        await readOfficialGitHubComparison(
          'NousResearch/hermes-agent',
          base,
          target,
          client: MockClient(
            (_) async => http.Response('{"message":"Not Found"}', 404),
          ),
        ),
        isNull,
      );

      // Step 2 failure retains verified count from Step 1.
      final partial = await readOfficialGitHubComparison(
        'NousResearch/hermes-agent',
        base,
        target,
        client: MockClient((request) async {
          if (request.url.queryParameters['per_page'] == '1') {
            return http.Response(
              jsonEncode({'ahead_by': 5, 'total_commits': 5, 'commits': []}),
              200,
            );
          }
          return http.Response('rate limited', 403);
        }),
      );
      expect(partial?.behind, 5);
      expect(partial?.commits, isEmpty);
    },
  );
}

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../models/backend_update.dart';
import 'profile_gateway.dart';

const backendUpdateSelectableChannels = {'stable', 'canary', 'main'};

typedef BackendUpdateComparisonReader =
    Future<BackendUpdateComparison?> Function(
      String repository,
      String baseSha,
      String targetSha,
    );

const _officialHermesRepository = 'NousResearch/hermes-agent';
final _githubOriginPattern = RegExp(
  r'^(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)'
  r'([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+?)(?:\.git)?/?$',
  caseSensitive: false,
);
final _fullShaPattern = RegExp(r'^[0-9a-f]{40}$', caseSensitive: false);
final _sourceCheckFilePattern = RegExp(r'^[0-9a-f]{16}\.json$');
final _channelNamePattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$');

/// Returns the canonical official repository when [origin] points at stock
/// `NousResearch/hermes-agent`, or `null` for forks, private/non-GitHub remotes
/// or missing metadata.
String? officialHermesRepository(Object? origin) {
  if (origin is! String) return null;
  final match = _githubOriginPattern.firstMatch(origin.trim());
  if (match == null) return null;
  return match.group(1)!.toLowerCase() ==
          _officialHermesRepository.toLowerCase()
      ? _officialHermesRepository
      : null;
}

/// Chooses one GitHub compare page covering the newest [count] commits.
/// For ranges of at least `2 * count` commits, always picks `page >= 2` so
/// GitHub omits the large `files` diff array from the response.
(int perPage, int page) selectGitHubComparePage(
  int totalCommits, {
  int count = 20,
}) {
  if (totalCommits <= 0) return (1, 1);
  if (totalCommits < count * 2) return (count * 2, 1);
  for (var perPage = count; perPage <= 100; perPage++) {
    final pages = (totalCommits + perPage - 1) ~/ perPage;
    final remainder = totalCommits % perPage;
    final onLastPage = remainder == 0 ? perPage : remainder;
    if (pages >= 2 && onLastPage >= count) return (perPage, pages);
  }
  return (100, (totalCommits + 99) ~/ 100);
}

/// Public paginated GitHub comparison used only when stock Hermes omits commit
/// counts or summaries for an official `NousResearch/hermes-agent` checkout.
/// Never receives backend credentials or session headers.
Future<BackendUpdateComparison?> readOfficialGitHubComparison(
  String repository,
  String baseSha,
  String targetSha, {
  http.Client? client,
}) async {
  if (repository != _officialHermesRepository ||
      !_fullShaPattern.hasMatch(baseSha) ||
      !_fullShaPattern.hasMatch(targetSha) ||
      baseSha.toLowerCase() == targetSha.toLowerCase()) {
    return null;
  }
  final ownsClient = client == null;
  final httpClient = client ?? http.Client();
  const headers = {
    'Accept': 'application/vnd.github+json',
    'User-Agent': 'wing-update-check',
  };
  final path = '/repos/$repository/compare/$baseSha...$targetSha';
  try {
    // Request page=2 so GitHub omits the files diff array (~10 KB total).
    final metaResponse = await httpClient
        .get(
          Uri.https('api.github.com', path, const {
            'per_page': '1',
            'page': '2',
          }),
          headers: headers,
        )
        .timeout(const Duration(seconds: 10));
    if (metaResponse.statusCode != 200) return null;
    final meta = jsonDecode(metaResponse.body);
    if (meta is! Map) return null;
    final aheadBy = meta['ahead_by'];
    if (aheadBy is! int || aheadBy <= 0) return null;
    final rawTotal = meta['total_commits'];
    final totalCommits = rawTotal is int && rawTotal > 0 ? rawTotal : aheadBy;

    var commits = const <BackendUpdateCommit>[];
    try {
      final (perPage, page) = selectGitHubComparePage(totalCommits);
      final tailResponse = await httpClient
          .get(
            Uri.https('api.github.com', path, {
              'per_page': '$perPage',
              'page': '$page',
            }),
            headers: headers,
          )
          .timeout(const Duration(seconds: 15));
      if (tailResponse.statusCode == 200) {
        final tail = jsonDecode(tailResponse.body);
        if (tail is Map && tail['commits'] is List) {
          commits = _parseGitHubCompareCommits(tail['commits'] as List);
        }
      }
    } catch (_) {
      // Keep the verified commit count even if the summary page fails.
    }
    return BackendUpdateComparison(behind: aheadBy, commits: commits);
  } catch (_) {
    return null;
  } finally {
    if (ownsClient) httpClient.close();
  }
}

List<BackendUpdateCommit> _parseGitHubCompareCommits(List<dynamic> rows) {
  final parsed = <BackendUpdateCommit>[];
  for (final entry in rows.reversed) {
    if (parsed.length >= 20) break;
    if (entry is! Map) continue;
    final rawSha = entry['sha'];
    final commit = entry['commit'];
    if (rawSha is! String || commit is! Map) continue;
    final trimmedSha = rawSha.trim();
    if (trimmedSha.isEmpty) continue;
    final message = commit['message'];
    if (message is! String) continue;
    final summary = message.split(RegExp(r'\r?\n')).first.trim();
    if (summary.isEmpty) continue;
    final authorMap = commit['author'];
    final rawAuthor = authorMap is Map ? authorMap['name'] : null;
    final author = rawAuthor is String && rawAuthor.trim().isNotEmpty
        ? rawAuthor.trim()
        : null;
    final committerMap = commit['committer'];
    final rawDate =
        (committerMap is Map ? committerMap['date'] : null) ??
        (authorMap is Map ? authorMap['date'] : null);
    final date = rawDate is String
        ? DateTime.tryParse(rawDate)?.toUtc()
        : null;
    parsed.add(
      BackendUpdateCommit(
        summary: summary,
        sha: trimmedSha.length > 7 ? trimmedSha.substring(0, 7) : trimmedSha,
        author: author,
        date: date,
      ),
    );
  }
  return List.unmodifiable(parsed);
}

typedef _ComparisonTarget = ({
  String repository,
  String currentSha,
  String targetSha,
  int fetchedAt,
});

/// Stock Hermes update check and channel-switch transport.
/// Reads `GET /api/hermes/update/check` and persists channel selection via
/// `POST /api/hermes/update/channel`, falling back to a public paginated GitHub
/// comparison only when Hermes omits the commit count for a verified official
/// `NousResearch/hermes-agent` checkout.
class BackendUpdateChannels {
  BackendUpdateChannels(
    this.gateway, {
    required this.readHealth,
    BackendUpdateComparisonReader? compareCommits,
  }) : _compareCommits = compareCommits ?? readOfficialGitHubComparison;

  final ProfileGateway gateway;
  final Future<Map<String, dynamic>> Function() readHealth;
  final BackendUpdateComparisonReader _compareCommits;

  Future<(BackendUpdateCheck, BackendUpdateChannel?)> check({
    bool enrichComparison = true,
  }) async {
    final result = BackendUpdateCheck.fromJson(
      await gateway.read('hermes/update/check', {'force': 'true'}),
    );
    final track = BackendUpdateChannel.fromCheck(result);
    final enriched = enrichComparison
        ? await _enrichComparison(result)
        : result;
    return (enriched, track);
  }

  Future<BackendUpdateCheck> selectChannel(
    String channel, {
    required bool Function() canDispatch,
    bool enrichComparison = true,
  }) async {
    final normalized = channel.trim().toLowerCase();
    if (!backendUpdateSelectableChannels.contains(normalized)) {
      throw ArgumentError.value(channel);
    }
    final response = await gateway.postOwned(
      'hermes/update/channel',
      {'channel': normalized},
      canDispatch: canDispatch,
      onDispatched: () {},
    );
    final result = BackendUpdateCheck.fromJson(response);
    return enrichComparison ? await _enrichComparison(result) : result;
  }

  Future<BackendUpdateCheck> _enrichComparison(
    BackendUpdateCheck result,
  ) async {
    if (result.failed ||
        result.canApply != true ||
        result.updateAvailable != true ||
        result.behind != null ||
        result.rollbackTo != null ||
        result.aheadOfRelease) {
      return result;
    }
    try {
      final target = await _readComparisonTarget(result);
      if (target == null) return result;
      final comparison = await _compareCommits(
        target.repository,
        target.currentSha,
        target.targetSha,
      );
      if (comparison == null || comparison.behind <= 0) return result;
      final useGitHubCommits =
          result.commits.isEmpty && comparison.commits.isNotEmpty;
      return result.withComparison(
        behind: comparison.behind,
        commits: useGitHubCommits ? comparison.commits : result.commits,
        comparisonSource: useGitHubCommits
            ? BackendUpdateComparisonSource.github
            : result.comparisonSource,
      );
    } catch (_) {
      return result;
    }
  }

  Future<_ComparisonTarget?> _readComparisonTarget(
    BackendUpdateCheck result,
  ) async {
    final observations = await Future.wait([
      readHealth(),
      gateway.read('profiles'),
    ]);
    final commit = observations[0]['commit'];
    if (commit is! String || !_fullShaPattern.hasMatch(commit)) return null;
    final profiles = observations[1]['profiles'];
    if (profiles is! List) return null;
    final homes = [
      for (final row in profiles)
        if (row is Map &&
            row['name'] == gateway.scope.profileName &&
            row['path'] is String &&
            (row['path'] as String).isNotEmpty)
          row['path'] as String,
    ];
    if (homes.length != 1) return null;
    final home = homes.single;
    final directory = '$home/source-checks';
    final listing = await gateway.read('fs/list', {'path': directory});
    final entries = listing['entries'];
    if (listing['error'] != null || entries is! List) return null;

    final expectedChannel =
        result.channel ?? (result.branch != null ? 'main' : null);
    final candidates = <_ComparisonTarget>[];
    for (final row in entries) {
      if (row is! Map || row['isDirectory'] != false) continue;
      final name = row['name'];
      if (name is! String || !_sourceCheckFilePattern.hasMatch(name)) continue;
      try {
        final response = await gateway.read('fs/read-text', {
          'path': '$directory/$name',
        });
        if (response['binary'] != false || response['truncated'] != false) {
          continue;
        }
        final raw = jsonDecode(response['text'] as String);
        if (raw is! Map) continue;
        final identity = raw['identity'];
        final status = raw['status'];
        if (identity is! Map ||
            status is! Map ||
            status['supported'] != true ||
            identity['home'] != home ||
            identity['head'] != commit ||
            status['currentSha'] != commit ||
            status['updateAvailable'] == false ||
            status['rollback'] == true ||
            status['aheadOfRelease'] == true) {
          continue;
        }
        final root = identity['root'];
        final recordChannel = identity['channel'];
        if (root is! String ||
            root.isEmpty ||
            recordChannel is! String ||
            !_channelNamePattern.hasMatch(recordChannel)) {
          continue;
        }
        final id = sha256
            .convert(utf8.encode(root))
            .toString()
            .substring(0, 16);
        if (name != '$id.json' ||
            (status['channel'] != null && status['channel'] != recordChannel)) {
          continue;
        }
        if (expectedChannel != null && recordChannel != expectedChannel) {
          continue;
        }
        String? text(String key) =>
            status[key] is String && (status[key] as String).trim().isNotEmpty
            ? (status[key] as String).trim()
            : null;
        if (result.branch != null && text('branch') != result.branch) {
          continue;
        }
        if (text('error') != null) continue;
        final repository = officialHermesRepository(identity['origin']);
        if (repository == null) continue;
        final targetSha = text('targetSha');
        final fetchedAt = status['fetchedAt'];
        if (targetSha == null ||
            !_fullShaPattern.hasMatch(targetSha) ||
            targetSha.toLowerCase() == commit.toLowerCase() ||
            fetchedAt is! int ||
            fetchedAt <= 0) {
          continue;
        }
        candidates.add((
          repository: repository,
          currentSha: commit,
          targetSha: targetSha,
          fetchedAt: fetchedAt,
        ));
      } catch (_) {
        // Malformed or retired records are ignored without failing the check.
      }
    }
    if (candidates.isEmpty) return null;
    final maxFetchedAt = candidates
        .map((c) => c.fetchedAt)
        .reduce((a, b) => a > b ? a : b);
    final freshest = candidates
        .where((c) => c.fetchedAt == maxFetchedAt)
        .toList();
    final chosen = freshest.first;
    final unanimous = freshest.every(
      (c) =>
          c.repository == chosen.repository &&
          c.currentSha.toLowerCase() == chosen.currentSha.toLowerCase() &&
          c.targetSha.toLowerCase() == chosen.targetSha.toLowerCase(),
    );
    return unanimous ? chosen : null;
  }
}

import 'dart:convert';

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

/// Stock Hermes update check and channel-switch transport.
/// Reads `GET /api/hermes/update/check` and persists channel selection via
/// `POST /api/hermes/update/channel`.
class BackendUpdateChannels {
  BackendUpdateChannels(this.gateway);
  final ProfileGateway gateway;

  Future<(BackendUpdateCheck, BackendUpdateChannel?)> check() async {
    final result = BackendUpdateCheck.fromJson(
      await gateway.read('hermes/update/check', {'force': 'true'}),
    );
    return (result, BackendUpdateChannel.fromCheck(result));
  }

  Future<BackendUpdateCheck> selectChannel(
    String channel, {
    required bool Function() canDispatch,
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
    return BackendUpdateCheck.fromJson(response);
  }
}

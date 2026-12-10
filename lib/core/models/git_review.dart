/// A surviving checkout reported by the captured conversation's stock reader.
class GitReviewWorktree {
  const GitReviewWorktree({
    required this.path,
    required this.branch,
    required this.repo,
    required this.subagentId,
    required this.goal,
  });

  final String path;
  final String? branch, repo, subagentId, goal;

  static List<GitReviewWorktree> decode(Map<String, dynamic> response) {
    final rows = response['worktrees'];
    if (rows is! List) throw const FormatException('Missing worktrees');
    return List.unmodifiable(
      rows.map((row) {
        if (row is! Map ||
            row['path'] is! String ||
            !const [
              'branch',
              'repo',
              'subagent_id',
              'goal',
            ].every((key) => row[key] == null || row[key] is String)) {
          throw const FormatException('Invalid worktree');
        }
        final path = row['path'] as String;
        if (!path.startsWith('/') || path.contains('\x00')) {
          throw const FormatException('Invalid worktree path');
        }
        return GitReviewWorktree(
          path: path,
          branch: row['branch'] as String?,
          repo: row['repo'] as String?,
          subagentId: row['subagent_id'] as String?,
          goal: row['goal'] as String?,
        );
      }),
    );
  }
}

/// A stock Git review row. Paths remain relative to the captured workspace.
class GitReviewFile {
  const GitReviewFile({
    required this.path,
    required this.added,
    required this.removed,
    required this.status,
    required this.staged,
  });
  final String path;
  final int added, removed;
  final String status;
  final bool staged;

  static List<GitReviewFile> decode(Map<String, dynamic> response) {
    final rows = response['files'];
    if (rows is! List) throw const FormatException('Missing changed files');
    return List.unmodifiable(
      rows.map((row) {
        if (row is! Map ||
            row['path'] is! String ||
            row['added'] is! int ||
            row['removed'] is! int ||
            row['status'] is! String ||
            row['staged'] is! bool) {
          throw const FormatException('Invalid changed file');
        }
        final path = row['path'] as String;
        if (path.isEmpty ||
            path.startsWith('/') ||
            path.split('/').contains('..') ||
            path.contains('\x00')) {
          throw const FormatException('Invalid changed file path');
        }
        return GitReviewFile(
          path: path,
          added: row['added'],
          removed: row['removed'],
          status: row['status'],
          staged: row['staged'],
        );
      }),
    );
  }
}

enum GitReviewComparison { all, staged }

/// Stock GitHub pull request metadata returned by `/api/git/review/ship-info`
/// or `/api/git/review/pr-list`.
final class GitPullRequestInfo {
  const GitPullRequestInfo({
    required this.number,
    required this.state,
    required this.url,
    this.title = '',
    this.draft = false,
    this.branch,
  });

  final int number;
  final String title;

  /// Normalized uppercase state (`OPEN`, `MERGED`, `CLOSED`, etc.).
  final String state;
  final bool draft;
  final String url;
  final String? branch;

  Uri? get uri {
    final parsed = Uri.tryParse(url.trim());
    if (parsed == null ||
        !const {'http', 'https'}.contains(parsed.scheme) ||
        parsed.host.isEmpty ||
        parsed.userInfo.isNotEmpty) {
      return null;
    }
    return parsed;
  }

  String get stateLabel {
    if (draft && state == 'OPEN') return 'Draft';
    return switch (state) {
      'OPEN' => 'Open',
      'MERGED' => 'Merged',
      'CLOSED' => 'Closed',
      _ => state.isEmpty ? 'Open' : state,
    };
  }

  String get pillLabel =>
      number > 0 ? 'PR #$number · $stateLabel' : 'PR · $stateLabel';

  static GitPullRequestInfo? fromJson(
    Object? raw, {
    String? fallbackBranch,
  }) {
    if (raw is! Map) return null;
    final rawUrl = raw['url'];
    if (rawUrl is! String || rawUrl.trim().isEmpty) return null;
    final rawNumber = raw['number'];
    final number = rawNumber is int
        ? rawNumber
        : rawNumber is num && rawNumber.isFinite
        ? rawNumber.toInt()
        : 0;
    final rawState = raw['state'];
    final normalizedState =
        rawState is String && rawState.trim().isNotEmpty
        ? rawState.trim().toUpperCase()
        : 'OPEN';
    final rawTitle = raw['title'];
    final title = rawTitle is String ? rawTitle.trim() : '';
    final draft = raw['draft'] == true || raw['isDraft'] == true;
    final rawBranch = raw['branch'] ?? raw['headRefName'];
    final branch = rawBranch is String && rawBranch.trim().isNotEmpty
        ? rawBranch.trim()
        : (fallbackBranch != null && fallbackBranch.trim().isNotEmpty
              ? fallbackBranch.trim()
              : null);
    return GitPullRequestInfo(
      number: number,
      title: title,
      state: normalizedState,
      draft: draft,
      url: rawUrl.trim(),
      branch: branch,
    );
  }

  static GitPullRequestInfo? decodeShipInfo(
    Map<String, dynamic> response, {
    String? fallbackBranch,
  }) {
    if (response['ghReady'] == false) return null;
    return fromJson(response['pr'], fallbackBranch: fallbackBranch);
  }

  static Map<String, GitPullRequestInfo> decodePrList(
    Map<String, dynamic> response,
  ) {
    if (response['ghReady'] == false) return const {};
    final rows = response['prs'];
    if (rows is! List) return const {};
    final result = <String, GitPullRequestInfo>{};
    for (final row in rows) {
      final pr = fromJson(row);
      final branch = pr?.branch;
      if (pr != null && branch != null && branch.isNotEmpty) {
        result[branch] = pr;
      }
    }
    return Map.unmodifiable(result);
  }
}

/// Immutable read-only snapshot of the active Git review session.
final class GitReviewSnapshot {
  GitReviewSnapshot({
    required this.workspace,
    required this.selectedWorktree,
    required Iterable<GitReviewWorktree> worktrees,
    required Iterable<GitReviewFile> files,
    required this.selected,
    required this.comparison,
    required this.diff,
    required this.loading,
    required this.observed,
    required this.error,
    this.pullRequest,
    Map<String, GitPullRequestInfo> branchPullRequests = const {},
  }) : worktrees = List.unmodifiable(worktrees),
       files = List.unmodifiable(files),
       branchPullRequests = Map.unmodifiable(branchPullRequests);

  final String? workspace;
  final GitReviewWorktree? selectedWorktree;
  final List<GitReviewWorktree> worktrees;
  final List<GitReviewFile> files;
  final GitReviewFile? selected;
  final GitReviewComparison comparison;
  final GitReviewDiff? diff;
  final bool loading;
  final bool observed;
  final String? error;
  final GitPullRequestInfo? pullRequest;
  final Map<String, GitPullRequestInfo> branchPullRequests;
}

class GitReviewLine {
  const GitReviewLine(
    this.text, {
    this.oldLine,
    this.newLine,
    this.hunk = false,
  });
  final String text;
  final int? oldLine, newLine;
  final bool hunk;
  bool get added => !hunk && oldLine == null && newLine != null;
  bool get removed => !hunk && newLine == null && oldLine != null;
  bool get canReference => hunk || added || removed;
  String reference(String path, GitReviewComparison comparison) {
    final scope = comparison == GitReviewComparison.staged
        ? 'staged'
        : 'working tree vs HEAD';
    if (hunk) return '$path ($scope)\n$text';
    if (removed) return '$path:$oldLine (removed, old version; $scope)\n$text';
    return '$path:$newLine ($scope)\n$text';
  }
}

class GitReviewDiff {
  GitReviewDiff(String text) : lines = _parse(text);
  final List<GitReviewLine> lines;
  static final _header = RegExp(r'^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@');
  static List<GitReviewLine> _parse(String text) {
    if (text.isEmpty) return const [];
    int? oldLine, newLine;
    final result = <GitReviewLine>[];
    final lines = text.split('\n');
    if (lines.last.isEmpty) lines.removeLast();
    for (final line in lines) {
      final header = _header.firstMatch(line);
      if (header != null) {
        oldLine = int.parse(header[1]!);
        newLine = int.parse(header[2]!);
        result.add(GitReviewLine(line, hunk: true));
      } else if (oldLine != null && newLine != null && line.startsWith('+')) {
        result.add(GitReviewLine(line, newLine: newLine++));
      } else if (oldLine != null && newLine != null && line.startsWith('-')) {
        result.add(GitReviewLine(line, oldLine: oldLine++));
      } else if (oldLine != null && newLine != null && line.startsWith(' ')) {
        result.add(GitReviewLine(line, oldLine: oldLine++, newLine: newLine++));
      } else {
        if (line.startsWith('diff --git ')) oldLine = newLine = null;
        result.add(GitReviewLine(line));
      }
    }
    return List.unmodifiable(result);
  }
}

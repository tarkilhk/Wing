import 'package:flutter/foundation.dart';
import '../models/git_review.dart';
import 'administration_repository.dart';

/// One conversation's read-only host Git review. It never mutates the repository.
class GitReviewSession extends ChangeNotifier {
  GitReviewSession({
    required this.server,
    required this.requireCurrent,
    required this.readWorktrees,
    this.includePullRequest = false,
  }) {
    server.retain();
  }
  final AdministrationRepository server;
  final VoidCallback requireCurrent;
  final Future<List<GitReviewWorktree>> Function() readWorktrees;
  final bool includePullRequest;
  List<GitReviewWorktree> _worktrees = const [];
  List<GitReviewWorktree> _reportedWorktrees = const [];
  List<GitReviewWorktree> get worktrees => _worktrees;
  List<GitReviewWorktree> get workspaceContributors => List.unmodifiable(
    _reportedWorktrees.where((entry) => entry.path == _workspace),
  );
  GitReviewWorktree? get selectedWorktree =>
      _worktrees.where((entry) => entry.path == _workspace).firstOrNull;
  String? _workspace;
  String? get workspace => _workspace;
  List<GitReviewFile> _files = const [];
  List<GitReviewFile> get files => _files;
  GitReviewFile? _selected;
  GitReviewFile? get selected => _selected;
  GitReviewComparison _comparison = GitReviewComparison.all;
  GitReviewComparison get comparison => _comparison;
  GitReviewDiff? _diff;
  GitReviewDiff? get diff => _diff;
  bool _loading = false, _closed = false, _observed = false;
  bool get loading => _loading;
  bool get observed => _observed;
  String? _error;
  String? get error => _error;
  GitPullRequestInfo? _pullRequest;
  GitPullRequestInfo? get pullRequest => _pullRequest;
  Map<String, GitPullRequestInfo> _branchPullRequests = const {};
  Map<String, GitPullRequestInfo> get branchPullRequests => _branchPullRequests;
  GitReviewSnapshot get snapshot => GitReviewSnapshot(
    workspace: _workspace,
    selectedWorktree: selectedWorktree,
    worktrees: _worktrees,
    files: _files,
    selected: _selected,
    comparison: _comparison,
    diff: _diff,
    loading: _loading,
    observed: _observed,
    error: _error,
    pullRequest: _pullRequest,
    branchPullRequests: _branchPullRequests,
  );
  int _generation = 0;
  bool _owns(int generation) => !_closed && generation == _generation;

  Future<void> _loadPullRequest(String path, int generation) async {
    try {
      final shipInfo = await server.read('git/review/ship-info', {
        'path': path,
      });
      if (!_owns(generation)) return;
      requireCurrent();
      if (!_owns(generation)) return;
      final branch = selectedWorktree?.branch;
      final pr = GitPullRequestInfo.decodeShipInfo(
        shipInfo,
        fallbackBranch: branch,
      );
      _pullRequest = pr;
      if (pr != null) {
        final key = pr.branch ?? branch;
        if (key != null && key.isNotEmpty) {
          _branchPullRequests = Map.unmodifiable({
            ..._branchPullRequests,
            key: pr,
          });
        }
      }
    } catch (_) {
      // Best-effort: gh missing, unauthenticated, 404, or older Hermes must
      // never fail Git review or show an error banner.
    }
  }

  Future<void> refresh({bool? includePullRequest}) async {
    if (_closed || _loading) return;
    final generation = ++_generation;
    _loading = true;
    _selected = null;
    _diff = null;
    _error = null;
    _pullRequest = null;
    notifyListeners();
    try {
      requireCurrent();
      final reported = await readWorktrees();
      if (!_owns(generation)) return;
      requireCurrent();
      final path =
          _workspace ??
          reported
              .where((entry) => entry.subagentId == null)
              .firstOrNull
              ?.path ??
          reported.firstOrNull?.path;
      _reportedWorktrees = List.unmodifiable(reported);
      final seen = <String>{};
      _worktrees = List.unmodifiable(
        reported.where((entry) => seen.add(entry.path)),
      );
      if (path == null) {
        _files = const [];
        _branchPullRequests = const {};
        _observed = true;
        return;
      }
      if (!_worktrees.any((entry) => entry.path == path)) {
        _files = const [];
        _observed = false;
        throw StateError(
          _worktrees.isEmpty
              ? 'This checkout is no longer reported. Refresh to check for local checkouts.'
              : 'This checkout is no longer reported. Choose another branch.',
        );
      }
      final result = await server.read('git/review/list', {
        'path': path,
        'scope': 'uncommitted',
      });
      final files = GitReviewFile.decode(result);
      if (!_owns(generation)) return;
      requireCurrent();
      if (!_owns(generation)) return;
      _workspace = path;
      _files = files;
      _observed = true;
      if (includePullRequest ?? this.includePullRequest) {
        await _loadPullRequest(path, generation);
      }
    } catch (failure) {
      if (_owns(generation)) {
        _error = failure is StateError
            ? failure.message.toString()
            : 'Changed files could not load. Check the workspace connection and refresh.';
      }
    } finally {
      if (_owns(generation)) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> selectWorktree(
    GitReviewWorktree entry, {
    bool? includePullRequest,
  }) async {
    if (_closed ||
        _loading ||
        !_worktrees.contains(entry) ||
        _workspace == entry.path) {
      return;
    }
    final generation = ++_generation;
    _workspace = entry.path;
    _selected = null;
    _files = const [];
    _diff = null;
    _error = null;
    _pullRequest = null;
    _observed = false;
    _loading = true;
    notifyListeners();
    try {
      requireCurrent();
      final result = await server.read('git/review/list', {
        'path': entry.path,
        'scope': 'uncommitted',
      });
      final files = GitReviewFile.decode(result);
      if (!_owns(generation)) return;
      requireCurrent();
      if (!_owns(generation)) return;
      _files = files;
      _observed = true;
      if (includePullRequest ?? this.includePullRequest) {
        await _loadPullRequest(entry.path, generation);
      }
    } catch (_) {
      if (_owns(generation)) {
        _error =
            'Changed files could not load for this branch. Refresh or choose another branch.';
      }
    } finally {
      if (_owns(generation)) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> open(
    GitReviewFile file, {
    GitReviewComparison comparison = GitReviewComparison.all,
  }) async {
    if (_closed ||
        _workspace == null ||
        !_files.contains(file) ||
        comparison == GitReviewComparison.staged && !file.staged) {
      return;
    }
    if (_loading && identical(_selected, file) && _comparison == comparison) {
      return;
    }
    final generation = ++_generation;
    _selected = file;
    _comparison = comparison;
    _diff = null;
    _error = null;
    _loading = true;
    notifyListeners();
    try {
      requireCurrent();
      if (!_worktrees.any((entry) => entry.path == _workspace)) {
        throw StateError(
          'The workspace changed. Return to changed files and refresh.',
        );
      }
      final result = await server.read(
        comparison == GitReviewComparison.staged
            ? 'git/review/diff'
            : 'git/file-diff',
        {
          'path': _workspace!,
          'file': file.path,
          if (comparison == GitReviewComparison.staged) ...{
            'scope': 'uncommitted',
            'staged': 'true',
          },
        },
      );
      final text = result['diff'];
      if (text is! String) throw const FormatException('Missing Git diff');
      if (!_owns(generation)) return;
      requireCurrent();
      if (!_owns(generation)) return;
      _diff = GitReviewDiff(text);
    } catch (_) {
      if (_owns(generation)) {
        _error =
            'This diff could not load. Retry, or refresh the changed files.';
      }
    } finally {
      if (_owns(generation)) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  void showFiles() {
    if (_closed) return;
    _generation++;
    _selected = null;
    _diff = null;
    _loading = false;
    _error = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    _generation++;
    server.release();
    super.dispose();
  }
}

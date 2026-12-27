import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';

import '../dart_sdk.dart';
import '../model.dart';
import '../rule_helpers.dart';

const id = 'ARCH_VISIBILITY_KEY_OWNER';
const owner = 'lib/core/services/app_preferences.dart';
const definition = 'lib/core/models/session_visibility.dart';
const canonicalLibrary = 'package:wing/core/models/session_visibility.dart';
const members = {'preferenceKey'};

bool _candidate(SimpleIdentifier node, Source source, Snapshot snapshot) =>
    isNonLocalMemberCandidate(
      node,
      source: source,
      snapshot: snapshot,
      members: members,
      canonicalLibraries: const [definition],
    );

Future<List<Finding>> check(
  Snapshot snapshot,
  String root, {
  String? sdkPath,
}) async {
  root = Directory(root).resolveSymbolicLinksSync();
  if (sdkPath != null) dartSdkPath(root, configured: sdkPath);
  for (final path in const [owner, definition]) {
    _validateLibrary(snapshot, path);
  }
  final candidates = <Source>[];
  for (final source in snapshot.sources.values) {
    if (snapshot.libraries[source.path] == owner) continue;
    final visitor = _Candidates(source, snapshot);
    source.ast.accept(visitor);
    if (visitor.found) candidates.add(source);
  }
  if (candidates.isEmpty) return [];
  for (final source in candidates) {
    final library = snapshot.libraries[source.path]!;
    _validateLibrary(snapshot, library);
    if (hasConditionalDependencies(snapshot, library)) {
      throw const FormatException(
        'Conditional visibility provenance needs branch-specific proof',
      );
    }
    final owners = snapshot.partOwners[source.path];
    if (owners != null && owners.length != 1) {
      throw const FormatException('Ambiguous visibility caller part ownership');
    }
  }
  return resolveCandidateLibraries(
    snapshot: snapshot,
    root: root,
    sdkPath: sdkPath,
    cacheNamespace: 'visibility-key-owner',
    candidates: candidates,
    cannotResolveLibraryMessage: 'Visibility caller library cannot resolve',
    cannotResolveUnitMessage: 'Visibility caller cannot resolve',
    inspect: (source, _, unit, findings) {
      unit.unit.accept(_Resolved(source, snapshot, findings));
    },
  );
}

void _validateLibrary(Snapshot snapshot, String path) {
  final librarySource = snapshot.sources[path];
  if (librarySource == null) {
    throw const FormatException(
      'Canonical visibility ownership library missing',
    );
  }
  validateLibraryParts(
    snapshot,
    path,
    librarySource,
    ownershipMessage: 'Malformed visibility caller part ownership',
    namedPartMessage: 'Mismatched visibility caller named part',
  );
  if (snapshot.libraries[path] != path) {
    throw const FormatException('Canonical visibility owner is not a library');
  }
}

class _Candidates extends RecursiveAstVisitor<void> {
  _Candidates(this.source, this.snapshot);
  final Source source;
  final Snapshot snapshot;
  bool found = false;
  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (_candidate(node, source, snapshot)) found = true;
    super.visitSimpleIdentifier(node);
  }
}

class _Resolved extends RecursiveAstVisitor<void> {
  _Resolved(this.source, this.snapshot, this.findings);
  final Source source;
  final Snapshot snapshot;
  final List<Finding> findings;
  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (_candidate(node, source, snapshot)) {
      final declaration = node.element?.baseElement;
      if (declaration == null) {
        throw const FormatException('Unresolved visibility key access');
      }
      if (declaration is MethodElement &&
          declaration.enclosingElement?.name == 'SessionVisibility' &&
          declaration.library.uri.toString() == canonicalLibrary) {
        findings.add(
          Finding(
            id,
            source.path,
            source.lineAt(node.offset),
            'SessionVisibility.${declaration.name}@${node.offset}',
            'Derive persisted visibility keys only in AppPreferences. Other callers borrow its typed per-connection observation and commands.',
          ),
        );
      }
    }
    super.visitSimpleIdentifier(node);
  }
}

Future<void> main(List<String> args) => runStrictSnapshotRuleCli(
  args,
  id: id,
  check: check,
  printSummary: true,
  formatInputError: (_) =>
      '[$id INPUT] Invalid ownership scope, source, SDK or unresolved visibility key access.',
);

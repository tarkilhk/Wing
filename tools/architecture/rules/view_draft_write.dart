import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';

import '../dart_sdk.dart';
import '../model.dart';
import '../rule_helpers.dart';

const id = 'ARCH_VIEW_DRAFT_WRITE';
const _owner = 'lib/core/services/profile_workspace_controller.dart';

/// Forbids one property: views writing the application-owned ProfileChat.draft.
/// Syntax only selects candidates; diagnostics require resolved declaration
/// provenance. Clean views never start a semantic analysis context.
Future<List<Finding>> check(
  Snapshot snapshot,
  String root, {
  String? sdkPath,
}) async {
  root = Directory(root).resolveSymbolicLinksSync();
  if (sdkPath != null) dartSdkPath(root, configured: sdkPath);
  final candidates = <Source>[];
  for (final source in snapshot.sources.values) {
    if (!{'view', 'presentation'}.contains(snapshot.roleOf(source.path))) {
      continue;
    }
    final writes = _DraftCandidates();
    source.ast.accept(writes);
    if (writes.offsets.isNotEmpty) candidates.add(source);
  }
  if (candidates.isEmpty) return [];

  ensureNoConditionalDependencies(
    snapshot,
    candidates,
    message: (source) =>
        '${source.path}: conditional draft-write provenance requires branch-specific verification.',
  );

  return resolveCandidateUnits(
    root: root,
    sdkPath: sdkPath,
    cacheNamespace: 'view-draft-write',
    candidates: candidates,
    cannotResolveMessage: (source) =>
        '${source.path}: cannot resolve draft writes.',
    unresolvedMessage: (source) =>
        '${source.path}: unresolved draft write; use a typed owner command.',
    inspect: (source, result, findings) {
      final writes = _ResolvedDraftWrites(source, root, snapshot, findings);
      result.unit.accept(writes);
      return writes.unresolved;
    },
  );
}

class _DraftCandidates extends RecursiveAstVisitor<void> {
  final offsets = <int>{};
  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == 'draft' && node.inSetterContext()) {
      offsets.add(node.offset);
    }
    super.visitSimpleIdentifier(node);
  }
}

class _ResolvedDraftWrites extends RecursiveAstVisitor<void> {
  _ResolvedDraftWrites(this.source, this.root, this.snapshot, this.findings);
  final Source source;
  final String root;
  final Snapshot snapshot;
  final List<Finding> findings;
  bool unresolved = false;
  var occurrence = 0;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == 'draft' && node.inSetterContext()) {
      Element? element = node.element;
      AstNode target = node;
      while (target.parent is PropertyAccess ||
          target.parent is PrefixedIdentifier) {
        target = target.parent!;
      }
      if (target.parent case CompoundAssignmentExpression assignment) {
        element = assignment.writeElement ?? element;
      }
      final declaration = element?.baseElement;
      if (declaration == null) {
        unresolved = true;
      } else if (declaration is PropertyAccessorElement &&
          declaration.enclosingElement.name == 'ProfileChat' &&
          declaringFragmentLibraryOf(declaration, root, snapshot) == _owner) {
        findings.add(
          Finding(
            id,
            source.path,
            source.lineAt(node.offset),
            'ProfileChat.draft#${++occurrence}',
            'Send draft changes through the application owner command; keep persistence and revision ordering out of views.',
          ),
        );
      }
    }
    super.visitSimpleIdentifier(node);
  }
}

/// Strict independent CLI: no baseline or suppression is needed for this rule.
Future<void> main(List<String> arguments) => runTimedSnapshotRuleCli(
  arguments,
  id: id,
  unknownOptionMessage: 'Unknown view draft-write option.',
  check: check,
);

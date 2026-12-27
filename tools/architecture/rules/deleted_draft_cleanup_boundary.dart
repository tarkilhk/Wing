import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import '../dart_sdk.dart';
import '../model.dart';
import '../rule_helpers.dart';

const id = 'ARCH_DELETED_DRAFT_CLEANUP_BOUNDARY';
const _controller = 'lib/core/services/profile_workspace_controller.dart';
const _store = 'lib/core/services/deleted_draft_cleanup_store.dart';
const _attachments = 'lib/core/services/attachment_draft_service.dart';
const _ioNames = {'File', 'Directory', 'Link', 'FileSystemEntity'};
const _operations = {'delete', 'deleteSync', 'removeAll', 'removeCachedFile'};

bool _inScope(AstNode node, String library) {
  if (library == _store) {
    return node
            .thisOrAncestorOfType<ClassDeclaration>()
            ?.namePart
            .typeName
            .lexeme ==
        'DeletedDraftCleanupStore';
  }
  return library == _controller &&
      node.thisOrAncestorOfType<MethodDeclaration>()?.name.lexeme ==
          '_cleanupDeletedDraft';
}

/// One property: durable cleanup does not directly reference standard filesystem
/// types/deletion APIs or the attachment owner's general removal APIs. Syntax selects potential
/// uses; actual API identity is resolved only for candidates. This does not prove
/// ACK ordering, persistence durability, or atomic filesystem isolation.
Future<List<Finding>> check(
  Snapshot snapshot,
  String root, {
  String? sdkPath,
}) async {
  root = Directory(root).resolveSymbolicLinksSync();
  if (sdkPath != null) dartSdkPath(root, configured: sdkPath);
  final aliases = collectTypedefAliases(snapshot, _ioNames);
  final names = {...aliases, ..._operations};
  final candidates = <Source>[];
  for (final source in snapshot.sources.values) {
    final library = snapshot.libraries[source.path]!;
    if (!{_controller, _store}.contains(library)) continue;
    final visitor = _Candidates(library, names);
    source.ast.accept(visitor);
    if (visitor.found) candidates.add(source);
  }
  if (candidates.isEmpty) return [];
  ensureNoConditionalDependencies(
    snapshot,
    candidates,
    message: (source) =>
        '${source.path}: conditional cleanup provenance requires branch verification.',
  );
  return resolveCandidateUnits(
    root: root,
    sdkPath: sdkPath,
    cacheNamespace: 'deleted-draft-cleanup-boundary',
    candidates: candidates,
    cannotResolveMessage: (source) =>
        '${source.path}: unresolved cleanup unit.',
    unresolvedMessage: (source) =>
        '${source.path}: cleanup API identity is unresolved.',
    inspect: (source, result, findings) {
      final visitor = _Resolved(source, snapshot, root, names, findings);
      result.unit.accept(visitor);
      return visitor.unresolved;
    },
  );
}

class _Candidates extends RecursiveAstVisitor<void> {
  _Candidates(this.library, this.names);
  final String library;
  final Set<String> names;
  bool found = false;
  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (_inScope(node, library) &&
        names.contains(node.name) &&
        !node.inDeclarationContext()) {
      found = true;
    }
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitNamedType(NamedType node) {
    if (_inScope(node, library) && names.contains(node.name.lexeme)) {
      found = true;
    }
    super.visitNamedType(node);
  }
}

class _Resolved extends RecursiveAstVisitor<void> {
  _Resolved(this.source, this.snapshot, this.root, this.names, this.findings);
  final Source source;
  final Snapshot snapshot;
  final String root;
  final Set<String> names;
  final List<Finding> findings;
  final offsets = <int>{};
  bool unresolved = false;
  var occurrence = 0;

  void inspect(AstNode node, String name, Element? element) {
    if (!_inScope(node, snapshot.libraries[source.path]!) ||
        !names.contains(name) ||
        !offsets.add(node.offset)) {
      return;
    }
    var declaration = element?.baseElement;
    if (declaration is TypeAliasElement &&
        declaration.aliasedType is InterfaceType) {
      declaration = (declaration.aliasedType as InterfaceType).element;
    }
    if (declaration == null) {
      unresolved = true;
      return;
    }
    final uri = declaration.library?.uri.toString();
    final library = declaringFragmentLibraryOf(declaration, root, snapshot);
    final forbiddenIo = uri == 'dart:io';
    final forbiddenRemoval =
        library == _attachments &&
        declaration.enclosingElement?.name == 'AttachmentDraftService' &&
        {'removeAll', 'removeCachedFile'}.contains(name);
    if (forbiddenIo || forbiddenRemoval) {
      findings.add(
        Finding(
          id,
          source.path,
          source.lineAt(node.offset),
          '$name#${++occurrence}',
          'Use validateDeletedDraftCleanup and removeDeletedDraftCleanup; persisted paths do not authorize general filesystem removal.',
        ),
      );
    }
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (!node.inDeclarationContext()) inspect(node, node.name, node.element);
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitNamedType(NamedType node) {
    inspect(node, node.name.lexeme, node.element);
    super.visitNamedType(node);
  }
}

/// Strict independent CLI: no baseline or suppression is needed for this rule.
Future<void> main(List<String> arguments) => runTimedSnapshotRuleCli(
  arguments,
  id: id,
  unknownOptionMessage: 'Unknown deleted-draft cleanup option.',
  check: check,
);

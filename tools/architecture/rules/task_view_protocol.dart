import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';

import '../dart_sdk.dart';
import '../lexical_bindings.dart';
import '../model.dart';
import '../rule_helpers.dart';

const id = 'ARCH_TASK_VIEW_PROTOCOL';
const _methods = {
  'read',
  'write',
  'list',
  'get',
  'create',
  'update',
  'action',
  'delete',
  'runs',
  'destinations',
  'templates',
  'instantiate',
  'path',
};
const _owners = {
  'ScheduledTasksRepository':
      'lib/core/services/scheduled_tasks_repository.dart',
  'ProfileAdministration': 'lib/core/services/administration_repository.dart',
};

/// Forbids one property: task views issuing or capturing protocol operations.
/// Syntax only selects candidates; diagnostics require resolved declaration
/// provenance. The current clean pilot has no candidates and starts no resolver.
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
    if (snapshot
            .classifications[snapshot.libraries[source.path] ?? source.path]
            ?.feature !=
        'scheduled-tasks') {
      continue;
    }
    final accesses = _ProtocolCandidates(snapshot.libraries[source.path]!);
    source.ast.accept(accesses);
    if (accesses.offsets.isNotEmpty) candidates.add(source);
  }
  if (candidates.isEmpty) return [];

  ensureNoConditionalDependencies(
    snapshot,
    candidates,
    message: (source) =>
        '${source.path}: conditional task-protocol provenance requires branch-specific verification.',
  );

  return resolveCandidateUnits(
    root: root,
    sdkPath: sdkPath,
    cacheNamespace: 'task-view-protocol',
    candidates: candidates,
    cannotResolveMessage: (source) =>
        '${source.path}: cannot resolve task protocol access.',
    unresolvedMessage: (source) =>
        '${source.path}: unresolved task protocol access; use a typed owner command.',
    inspect: (source, result, findings) {
      final accesses = _ResolvedProtocolAccess(
        source,
        root,
        snapshot,
        findings,
      );
      result.unit.accept(accesses);
      return accesses.unresolved;
    },
  );
}

bool _isAccess(SimpleIdentifier node, String library) => switch (node.parent) {
  MethodInvocation call => identical(call.methodName, node),
  PropertyAccess access => identical(access.propertyName, node),
  PrefixedIdentifier access => identical(access.identifier, node),
  _ =>
    node.inGetterContext() &&
        !node.inDeclarationContext() &&
        !isProvenLocalRead(
          node,
          library: library,
          canonicalLibraries: _owners.values,
        ),
};

class _ProtocolCandidates extends RecursiveAstVisitor<void> {
  _ProtocolCandidates(this.library);
  final String library;
  final offsets = <int>{};
  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (_methods.contains(node.name) && _isAccess(node, library)) {
      offsets.add(node.offset);
    }
    super.visitSimpleIdentifier(node);
  }
}

class _ResolvedProtocolAccess extends RecursiveAstVisitor<void> {
  _ResolvedProtocolAccess(this.source, this.root, this.snapshot, this.findings);
  final Source source;
  final String root;
  final Snapshot snapshot;
  final List<Finding> findings;
  bool unresolved = false;
  var occurrence = 0;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (_methods.contains(node.name) &&
        _isAccess(node, snapshot.libraries[source.path]!)) {
      final declaration = node.element?.baseElement;
      if (declaration == null) {
        unresolved = true;
      } else if (declaration is MethodElement &&
          _owners.containsKey(declaration.enclosingElement?.name) &&
          _owners[declaration.enclosingElement?.name] ==
              declaringFragmentLibraryOf(declaration, root, snapshot)) {
        findings.add(
          Finding(
            id,
            source.path,
            source.lineAt(node.offset),
            '${declaration.enclosingElement?.name}.${node.name}#${++occurrence}',
            'Send task input through its application owner; protocol requests and their lifetime do not belong in views.',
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
  unknownOptionMessage: 'Unknown view task-protocol option.',
  check: check,
);

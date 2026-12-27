import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';

import '../model.dart';
import '../rule_helpers.dart';

const id = 'ARCH_MEMORY_VIEW_PROTOCOL';
const _views = {'lib/core/screens/administration/admin_memory_page.dart'};
const _methods = {
  'config',
  'read',
  'write',
  'requireProfile',
  'request',
  'ownedMutation',
  'settingsWrite',
  'saveSettings',
  'apiWriteOwned',
  'apiGet',
  'apiPut',
  'apiPost',
  'apiDelete',
  'fromWire',
  'fromResponse',
  'tryParse',
};
const _functions = {'administrationRows', 'jsonDecode'};
const _owners = {
  'AdministrationRepository':
      'lib/core/services/administration_repository.dart',
  'ProfileAdministration': 'lib/core/services/administration_repository.dart',
  'DashboardClient': 'lib/core/services/connection_manager.dart',
  'RetainedMemoryIdentity': 'lib/core/models/retained_memory.dart',
  'RetainedMemoryGraph': 'lib/core/models/retained_memory.dart',
  'RetainedMemoryDetail': 'lib/core/models/retained_memory.dart',
  'RetainedMemorySource': 'lib/core/models/retained_memory.dart',
};

/// Forbids one property: completed memory views issuing or capturing protocol operations.
/// Syntax only selects candidates; diagnostics require resolved declaration
/// provenance. The current clean pilot has no candidates and starts no resolver.
Future<List<Finding>> check(
  Snapshot snapshot,
  String root, {
  String? sdkPath,
}) => checkViewProtocol(
  snapshot: snapshot,
  root: root,
  sdkPath: sdkPath,
  views: _views,
  methods: _methods,
  functions: _functions,
  cacheNamespace: 'memory-view-protocol',
  label: 'memory',
  inspect: (source, resolvedRoot, result, findings) {
    final accesses = _ResolvedProtocolAccess(
      source,
      resolvedRoot,
      snapshot,
      findings,
    );
    result.unit.accept(accesses);
    return accesses.unresolved;
  },
);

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
    if ((_methods.contains(node.name) && isProtocolMemberAccess(node)) ||
        (_functions.contains(node.name) && !node.inDeclarationContext())) {
      final declaration = node.element?.baseElement;
      if (declaration == null) {
        unresolved = true;
      } else {
        final library = declaration.library?.uri.toString();
        final method =
            (declaration is MethodElement ||
                    declaration is GetterElement ||
                    declaration is FieldElement ||
                    declaration is ConstructorElement) &&
                _owners.containsKey(declaration.enclosingElement?.name) &&
                _owners[declaration.enclosingElement?.name] ==
                    declaringLibraryOf(declaration, root, snapshot) ||
            declaration is MethodElement &&
                declaration.enclosingElement?.name == 'int' &&
                node.name == 'tryParse' &&
                library == 'dart:core';
        final function =
            declaration is TopLevelFunctionElement &&
            (node.name == 'administrationRows' &&
                    declaringLibraryOf(declaration, root, snapshot) ==
                        'lib/core/services/administration_repository.dart' ||
                node.name == 'jsonDecode' && library == 'dart:convert');
        if (method || function) {
          findings.add(
            Finding(
              id,
              source.path,
              source.lineAt(node.offset),
              '${declaration.enclosingElement?.name ?? 'memory'}.${node.name}#${++occurrence}',
              'Send memory input through its application owner; protocol and memory graph/node wire parsing do not belong in views.',
            ),
          );
        }
      }
    }
    super.visitSimpleIdentifier(node);
  }
}

/// Strict independent CLI: no baseline or suppression is needed for this rule.
Future<void> main(List<String> arguments) => runTimedSnapshotRuleCli(
  arguments,
  id: id,
  unknownOptionMessage: 'Unknown view memory-protocol option.',
  check: check,
);

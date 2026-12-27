import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';

import '../dart_sdk.dart';
import '../model.dart';
import '../rule_helpers.dart';

const id = 'ARCH_SETTINGS_VIEW_PROTOCOL';
const _methods = {
  'config',
  'read',
  'write',
  'saveSettings',
  'requireProfile',
  'settingsWrite',
  'ownedMutation',
  'apiWriteOwned',
  'apiGet',
  'apiPut',
  'parse',
  'validate',
  'fromInfo',
  'tryParse',
};
const _functions = {
  'setting',
  'setSetting',
  'sameSetting',
  'shiftDecimal',
  'jsonDecode',
};
const _owners = {
  'AdministrationRepository':
      'lib/core/services/administration_repository.dart',
  'ProfileAdministration': 'lib/core/services/administration_repository.dart',
  'DashboardClient': 'lib/core/services/connection_manager.dart',
  'AdminField': 'lib/core/models/settings_edit.dart',
  'ConfiguredModel': 'lib/core/models/model_choice.dart',
};

/// Forbids one property: settings views issuing or capturing protocol operations.
/// Syntax only selects candidates; diagnostics require resolved declaration
/// provenance. The current clean pilot has no candidates and starts no resolver.
Future<List<Finding>> check(
  Snapshot snapshot,
  String root, {
  String? sdkPath,
}) async {
  root = Directory(root).resolveSymbolicLinksSync();
  if (sdkPath != null) {
    dartSdkPath(root, configured: sdkPath);
  }
  final candidates = <Source>[];
  for (final source in snapshot.sources.values) {
    if (!{'view', 'presentation'}.contains(snapshot.roleOf(source.path))) {
      continue;
    }
    if (snapshot
                .classifications[snapshot.libraries[source.path] ?? source.path]
                ?.feature !=
            'settings-and-forms' &&
        source.path !=
            'lib/core/screens/administration/admin_settings_page.dart') {
      continue;
    }
    final accesses = ProtocolCandidateVisitor(
      methods: _methods,
      functions: _functions,
      includeConstructors: false,
    );
    source.ast.accept(accesses);
    if (accesses.offsets.isNotEmpty) candidates.add(source);
  }
  if (candidates.isEmpty) return [];

  ensureNoConditionalDependencies(
    snapshot,
    candidates,
    message: (source) =>
        '${source.path}: conditional settings-protocol provenance requires branch-specific verification.',
  );

  return resolveCandidateUnits(
    root: root,
    sdkPath: sdkPath,
    cacheNamespace: 'settings-view-protocol',
    candidates: candidates,
    cannotResolveMessage: (source) =>
        '${source.path}: cannot resolve settings protocol access.',
    unresolvedMessage: (source) =>
        '${source.path}: unresolved settings protocol access; use a typed owner command.',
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
    if ((_methods.contains(node.name) &&
            isProtocolMemberAccess(node, includeConstructors: false)) ||
        (_functions.contains(node.name) && !node.inDeclarationContext())) {
      final declaration = node.element?.baseElement;
      if (declaration == null) {
        unresolved = true;
      } else {
        final library = declaration.library?.uri.toString();
        final method =
            (declaration is MethodElement ||
                declaration is GetterElement ||
                declaration is FieldElement) &&
            (_owners[declaration.enclosingElement?.name] ==
                        declaringLibraryOf(declaration, root, snapshot) &&
                    _owners.containsKey(declaration.enclosingElement?.name) ||
                {
                      'int',
                      'double',
                    }.contains(declaration.enclosingElement?.name) &&
                    node.name == 'tryParse' &&
                    library == 'dart:core');
        final function =
            declaration is TopLevelFunctionElement &&
            (_functions.contains(node.name) &&
                    declaringLibraryOf(declaration, root, snapshot) ==
                        'lib/core/models/settings_edit.dart' ||
                node.name == 'jsonDecode' && library == 'dart:convert');
        if (method || function) {
          findings.add(
            Finding(
              id,
              source.path,
              source.lineAt(node.offset),
              '${declaration.enclosingElement?.name ?? 'settings'}.${node.name}#${++occurrence}',
              'Send settings input through its application owner; protocol, config parsing and validation do not belong in views.',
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
  unknownOptionMessage: 'Unknown view settings-protocol option.',
  check: check,
);

import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';

import '../dart_sdk.dart';
import '../model.dart';
import '../rule_helpers.dart';

const id = 'ARCH_APP_PREFERENCES_VIEW';
const completedViews = {
  'lib/core/screens/app_settings_content.dart': 'AppSettingsContent',
  'lib/core/widgets/text_size_settings_card.dart': 'TextSizeSettingsCard',
  'lib/core/widgets/composer_action_settings.dart': 'ComposerActionSettings',
  'lib/main.dart': 'HomeScreenState',
};
const homeLibrary = 'lib/main.dart';
const canonicalLibrary =
    'package:shared_preferences/src/shared_preferences_legacy.dart';
const members = {
  'getInstance',
  'getKeys',
  'get',
  'getBool',
  'getInt',
  'getDouble',
  'getString',
  'getStringList',
  'containsKey',
  'setBool',
  'setInt',
  'setDouble',
  'setString',
  'setStringList',
  'remove',
  'clear',
  'reload',
  'commit',
  'setPrefix',
  'resetStatic',
  'setMockInitialValues',
};

bool _candidate(SimpleIdentifier node, Source source, Snapshot snapshot) =>
    isNonLocalMemberCandidate(
      node,
      source: source,
      snapshot: snapshot,
      members: members,
      canonicalLibraries: const [canonicalLibrary],
    );

Iterable<AstNode> _selected(CompilationUnit unit, String library) =>
    library == homeLibrary
    ? unit.declarations.whereType<ClassDeclaration>().where(
        (node) => node.namePart.typeName.lexeme == completedViews[homeLibrary],
      )
    : [unit];

Future<List<Finding>> check(
  Snapshot snapshot,
  String root, {
  String? sdkPath,
}) async {
  root = Directory(root).resolveSymbolicLinksSync();
  if (sdkPath != null) dartSdkPath(root, configured: sdkPath);
  for (final entry in completedViews.entries) {
    final librarySource = snapshot.sources[entry.key];
    if (librarySource == null) {
      throw const FormatException('Completed view library missing');
    }
    validateLibraryParts(
      snapshot,
      entry.key,
      librarySource,
      ownershipMessage: 'Malformed completed view part ownership',
      namedPartMessage: 'Mismatched completed view named part',
    );
    if (!snapshot.sources.values.any(
      (source) =>
          snapshot.libraries[source.path] == entry.key &&
          source.ast.declarations.whereType<ClassDeclaration>().any(
            (node) => node.namePart.typeName.lexeme == entry.value,
          ),
    )) {
      throw const FormatException('Completed preferences view scope missing');
    }
    if (entry.key == homeLibrary &&
        snapshot.sources.values
                .where(
                  (source) => snapshot.libraries[source.path] == homeLibrary,
                )
                .expand((source) => _selected(source.ast, homeLibrary))
                .length !=
            1) {
      throw const FormatException('Missing/ambiguous Home preference scope');
    }
  }
  final candidates = <Source>[];
  for (final source in snapshot.sources.values) {
    if (!completedViews.containsKey(snapshot.libraries[source.path])) continue;
    final visitor = _Candidates(source, snapshot);
    for (final node in _selected(
      source.ast,
      snapshot.libraries[source.path]!,
    )) {
      node.accept(visitor);
    }
    if (visitor.found) candidates.add(source);
  }
  if (candidates.isEmpty) return [];
  for (final source in candidates) {
    final library = snapshot.libraries[source.path]!;
    if (hasConditionalDependencies(snapshot, library)) {
      throw const FormatException(
        'Conditional preferences provenance needs branch-specific proof',
      );
    }
    final owners = snapshot.partOwners[source.path];
    if (owners != null && owners.length != 1) {
      throw const FormatException('Ambiguous completed view part ownership');
    }
  }
  return resolveCandidateLibraries(
    snapshot: snapshot,
    root: root,
    sdkPath: sdkPath,
    cacheNamespace: 'app-preferences-view',
    candidates: candidates,
    cannotResolveLibraryMessage: 'Preferences view library cannot resolve',
    cannotResolveUnitMessage: 'Preferences view cannot resolve',
    inspect: (source, library, unit, findings) {
      final visitor = _Resolved(source, snapshot, findings);
      for (final node in _selected(unit.unit, library)) {
        node.accept(visitor);
      }
    },
  );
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
        throw const FormatException('Unresolved preferences access');
      }
      if (declaration is MethodElement &&
          declaration.enclosingElement?.name == 'SharedPreferences' &&
          declaration.library.uri.toString() == canonicalLibrary) {
        findings.add(
          Finding(
            id,
            source.path,
            source.lineAt(node.offset),
            'SharedPreferences.${declaration.name}@${node.offset}',
            'Use the shared AppPreferences owner; completed views cannot issue or capture persisted-preference APIs.',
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
      '[$id INPUT] Invalid view scope, source, SDK or unresolved preferences access.',
);

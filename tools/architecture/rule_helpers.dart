import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';

import 'dart_sdk.dart';
import 'flutter_widget_identity.dart';
import 'lexical_bindings.dart';
import 'model.dart';
import 'semantic_context.dart';

/// Parsed CLI options for strict standalone rules accepting
/// `--root`, `--roles`, `--sdk`, and `--json`.
class StrictRuleCliOptions {
  const StrictRuleCliOptions({
    required this.root,
    required this.json,
    this.roles,
    this.sdk,
  });

  final String root;
  final String? roles;
  final String? sdk;
  final bool json;
}

/// Parses `--root`, `--roles`, `--sdk`, and `--json`, rejecting duplicate or
/// unknown flags and missing option values.
StrictRuleCliOptions parseStrictRuleCliOptions(
  List<String> arguments, {
  String? defaultRoot,
}) {
  var root = defaultRoot ?? Directory.current.path;
  String? roles;
  String? sdk;
  var json = false;
  final seen = <String>{};
  for (var index = 0; index < arguments.length; index++) {
    final option = arguments[index];
    if (!seen.add(option)) throw const FormatException('Duplicate option');
    if (option == '--json') {
      json = true;
      continue;
    }
    if (!{'--root', '--roles', '--sdk'}.contains(option) ||
        index + 1 == arguments.length) {
      throw const FormatException('Invalid option');
    }
    final value = arguments[++index];
    switch (option) {
      case '--root':
        root = value;
      case '--roles':
        roles = value;
      case '--sdk':
        sdk = value;
    }
  }
  return StrictRuleCliOptions(root: root, roles: roles, sdk: sdk, json: json);
}

/// Standalone CLI runner for semantic rules that accept only
/// `[--root PATH] [--sdk PATH]` and take a `Directory`.
Future<void> runRootSdkRuleCli(
  List<String> arguments, {
  required String id,
  required Future<List<Finding>> Function(Directory root, {String? sdkPath})
  check,
  bool reportErrorTypeOnly = false,
}) async {
  try {
    var root = '.';
    String? sdk;
    final seen = <String>{};
    for (var index = 0; index < arguments.length; index += 2) {
      if (index + 1 == arguments.length ||
          !{'--root', '--sdk'}.contains(arguments[index]) ||
          !seen.add(arguments[index])) {
        throw const FormatException('Use [--root PATH] [--sdk PATH]');
      }
      if (arguments[index] == '--root') root = arguments[index + 1];
      if (arguments[index] == '--sdk') sdk = arguments[index + 1];
    }
    final findings = await check(Directory(root), sdkPath: sdk);
    for (final finding in findings) {
      stdout.writeln(finding);
    }
    exitCode = findings.isEmpty ? 0 : 1;
  } on Object catch (error) {
    final detail = reportErrorTypeOnly ? '${error.runtimeType}' : '$error';
    stderr.writeln('[$id INPUT] $detail');
    exitCode = 2;
  }
}

/// Standalone CLI runner for strict snapshot rules that report timing metrics
/// (`parseMicros`, `totalMicros`) and elapsed milliseconds in text mode.
Future<void> runTimedSnapshotRuleCli(
  List<String> arguments, {
  required String id,
  required String unknownOptionMessage,
  required Future<List<Finding>> Function(
    Snapshot snapshot,
    String root, {
    String? sdkPath,
  })
  check,
}) async {
  try {
    var root = Directory.current.path;
    String? roles;
    String? sdkPath;
    var json = false;
    for (var i = 0; i < arguments.length; i++) {
      switch (arguments[i]) {
        case '--root':
          root = arguments[++i];
        case '--roles':
          roles = arguments[++i];
        case '--sdk':
          sdkPath = arguments[++i];
        case '--json':
          json = true;
        default:
          throw FormatException(unknownOptionMessage);
      }
    }
    root = Directory(root).resolveSymbolicLinksSync();
    final clock = Stopwatch()..start();
    final snapshot = Snapshot.load(
      root,
      roles ?? '$root/tools/architecture/roles.json',
    );
    final parseMicros = clock.elapsedMicroseconds;
    final findings = await check(snapshot, root, sdkPath: sdkPath);
    clock.stop();
    if (json) {
      stdout.writeln(
        jsonEncode({
          'id': id,
          'files': snapshot.sources.length,
          'findings': findings.map((finding) => finding.toJson()).toList(),
          'parseMicros': parseMicros,
          'totalMicros': clock.elapsedMicroseconds,
        }),
      );
    } else {
      for (final finding in findings) {
        stdout.writeln(finding);
      }
      stdout.writeln(
        '$id: ${findings.length} findings; ${clock.elapsedMilliseconds} ms in process',
      );
    }
    exitCode = findings.isEmpty ? 0 : 1;
  } catch (error) {
    stderr.writeln('[$id INPUT] $error');
    exitCode = 2;
  }
}

/// Standalone CLI runner for strict snapshot rules with duplicate-option
/// rejection and `{'id', 'files', 'findings'}` JSON output.
Future<void> runStrictSnapshotRuleCli(
  List<String> arguments, {
  required String id,
  required Future<List<Finding>> Function(
    Snapshot snapshot,
    String root, {
    String? sdkPath,
  })
  check,
  required String Function(Object error) formatInputError,
  bool printSummary = false,
}) async {
  try {
    final options = parseStrictRuleCliOptions(arguments);
    final root = Directory(options.root).resolveSymbolicLinksSync();
    final snapshot = Snapshot.load(
      root,
      options.roles ?? '$root/tools/architecture/roles.json',
    );
    final findings = await check(snapshot, root, sdkPath: options.sdk);
    if (options.json) {
      stdout.writeln(
        jsonEncode({
          'id': id,
          'files': snapshot.sources.length,
          'findings': findings.map((item) => item.toJson()).toList(),
        }),
      );
    } else {
      for (final finding in findings) {
        stdout.writeln(finding);
      }
      if (printSummary) {
        stdout.writeln('$id: ${findings.length} findings');
      }
    }
    exitCode = findings.isEmpty ? 0 : 1;
  } catch (error) {
    stderr.writeln(formatInputError(error));
    exitCode = 2;
  }
}

/// Verifies that a legacy named `part of` directive matches its containing
/// library's single named `library` directive.
void validateNamedPartOf(
  Source librarySource,
  Source part, {
  required String message,
}) {
  final ownerNames = librarySource.ast.directives
      .whereType<LibraryDirective>()
      .map((node) => node.name?.toSource())
      .toList();
  final partNames = part.ast.directives
      .whereType<PartOfDirective>()
      .map((node) => node.libraryName?.toSource())
      .toList();
  if (ownerNames.length != 1 ||
      partNames.length != 1 ||
      ownerNames.single == null ||
      ownerNames.single != partNames.single) {
    throw FormatException(message);
  }
}

/// Validates reciprocal ownership and optional single-directive and named-part
/// invariants for every declared part of [librarySource].
void validateLibraryParts(
  Snapshot snapshot,
  String library,
  Source librarySource, {
  required String ownershipMessage,
  required String namedPartMessage,
  bool requireSingleDirective = false,
}) {
  for (final target in librarySource.partTargets) {
    final part = snapshot.sources[target];
    if (part == null ||
        (requireSingleDirective && part.ast.directives.length != 1) ||
        snapshot.partOwners[target]?.length != 1 ||
        snapshot.partOwners[target]?.single != library ||
        (part.partOf != library && !part.namedPartOf)) {
      throw FormatException(ownershipMessage);
    }
    if (part.namedPartOf) {
      validateNamedPartOf(librarySource, part, message: namedPartMessage);
    }
  }
}

/// Validates a URI-only library namespace (no named `part of`, no nested parts,
/// no duplicate/unresolved parts, no orphan parts) and returns all its units.
List<Source> validateUriOnlyLibraryNamespace(
  Snapshot snapshot,
  String library, {
  required String label,
}) {
  final source = snapshot.sources[library];
  if (source == null ||
      snapshot.libraries[library] != library ||
      source.partOf != null ||
      source.namedPartOf) {
    throw FormatException('Canonical $label containing library required');
  }
  final targets = source.partTargets.toSet();
  if (targets.length !=
      source.ast.directives.whereType<PartDirective>().length) {
    throw FormatException('Unresolved or duplicate $label parts');
  }
  final units = <Source>[source];
  for (final target in targets) {
    final part = snapshot.sources[target];
    final owners = snapshot.partOwners[target] ?? const <String>[];
    if (part == null ||
        part.partOf != library ||
        part.namedPartOf ||
        part.partTargets.isNotEmpty ||
        owners.length != 1 ||
        owners.single != library ||
        snapshot.libraries[target] != library) {
      throw FormatException('Unsupported reciprocal $label part: $target');
    }
    units.add(part);
  }
  if (snapshot.sources.values.any(
    (part) => part.partOf == library && !targets.contains(part.path),
  )) {
    throw FormatException('Orphan $label part');
  }
  return units;
}

/// Reads required `.dart_tool/package_config.json` package source URIs.
Map<String, Uri> readRequiredPackageRoots(String root) {
  final config = File('$root/.dart_tool/package_config.json');
  final data = jsonDecode(config.readAsStringSync()) as Map;
  final packages = <String, Uri>{};
  for (final package in (data['packages'] as List).cast<Map>()) {
    final location = config.uri.resolve(package['rootUri'] as String);
    final directory = location.replace(
      path: location.path.endsWith('/') ? location.path : '${location.path}/',
    );
    packages[package['name'] as String] = directory.resolve(
      package['packageUri'] as String? ?? '',
    );
  }
  return packages;
}

/// Fixed-point closure of `typedef` names aliasing any type in [seedNames].
Set<String> collectTypedefAliases(
  Snapshot snapshot,
  Iterable<String> seedNames,
) {
  final names = {...seedNames};
  var changed = true;
  while (changed) {
    changed = false;
    for (final source in snapshot.sources.values) {
      for (final alias
          in source.ast.declarations.whereType<GenericTypeAlias>()) {
        final type = alias.type;
        if (type is NamedType && names.contains(type.name.lexeme)) {
          changed = names.add(alias.name.lexeme) || changed;
        }
      }
    }
  }
  return names;
}

/// Returns whether [node] is a readable reference or method-call identifier.
bool isReadableMemberAccess(SimpleIdentifier node) =>
    !node.inDeclarationContext() &&
    node.parent is! Combinator &&
    node.parent is! Label &&
    (node.inGetterContext() ||
        node.parent is MethodInvocation &&
            identical((node.parent as MethodInvocation).methodName, node));

/// Returns whether [node] is an unqualified (bare) identifier access.
bool isBareIdentifierAccess(SimpleIdentifier node) => switch (node.parent) {
  MethodInvocation call => call.target == null && !call.isCascaded,
  PropertyAccess _ || PrefixedIdentifier _ => false,
  _ => true,
};

/// Shared AST candidate predicate for member-access rules that exempt proven
/// local bare reads outside [canonicalLibraries].
bool isNonLocalMemberCandidate(
  SimpleIdentifier node, {
  required Source source,
  required Snapshot snapshot,
  required Set<String> members,
  required Iterable<String> canonicalLibraries,
}) =>
    members.contains(node.name) &&
    isReadableMemberAccess(node) &&
    !(isBareIdentifierAccess(node) &&
        isProvenLocalRead(
          node,
          library: snapshot.libraries[source.path] ?? source.path,
          canonicalLibraries: canonicalLibraries,
        ));

/// Returns whether [node] is a method, property, prefixed, or optional
/// constructor access (or non-declaration bare reference).
bool isProtocolMemberAccess(
  SimpleIdentifier node, {
  bool includeConstructors = true,
}) => switch (node.parent) {
  MethodInvocation call => identical(call.methodName, node),
  PropertyAccess access => identical(access.propertyName, node),
  PrefixedIdentifier access => identical(access.identifier, node),
  ConstructorName constructor when includeConstructors => identical(
    constructor.name,
    node,
  ),
  _ => !node.inDeclarationContext(),
};

/// Syntax prefilter collecting offsets of candidate protocol member or
/// top-level function references.
class ProtocolCandidateVisitor extends RecursiveAstVisitor<void> {
  ProtocolCandidateVisitor({
    required this.methods,
    this.functions = const {},
    this.includeConstructors = true,
  });

  final Set<String> methods;
  final Set<String> functions;
  final bool includeConstructors;
  final offsets = <int>{};

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if ((methods.contains(node.name) &&
            isProtocolMemberAccess(
              node,
              includeConstructors: includeConstructors,
            )) ||
        (functions.contains(node.name) && !node.inDeclarationContext())) {
      offsets.add(node.offset);
    }
    super.visitSimpleIdentifier(node);
  }
}

/// Returns true if [library] or any reachable local dependency declares a
/// conditional import/export configuration.
bool hasConditionalDependencies(Snapshot snapshot, String library) {
  final closure = {library, ...snapshot.reachable(library)};
  return snapshot.sources.values.any(
    (unit) =>
        closure.contains(snapshot.libraries[unit.path]) &&
        unit.ast.directives.whereType<NamespaceDirective>().any(
          (directive) => directive.configurations.isNotEmpty,
        ),
  );
}

/// Fail-closed provenance guard rejecting candidate libraries with local
/// conditional dependencies whose alternate branches a single resolver cannot
/// prove.
void ensureNoConditionalDependencies(
  Snapshot snapshot,
  Iterable<Source> candidates, {
  required String Function(Source source) message,
}) {
  for (final source in candidates) {
    final library = snapshot.libraries[source.path]!;
    if (hasConditionalDependencies(snapshot, library)) {
      throw FormatException(message(source));
    }
  }
}

/// Resolves the snapshot library key of [declaration]'s declaring library.
String? declaringLibraryOf(
  Element declaration,
  String root,
  Snapshot snapshot,
) {
  final path = declaration.library?.firstFragment.source.fullName;
  if (path == null || !path.startsWith('$root/')) {
    return null;
  }
  return snapshot.libraries[path.substring(root.length + 1)];
}

/// Resolves the snapshot library key from [declaration]'s first library
/// fragment source path.
String? declaringFragmentLibraryOf(
  Element declaration,
  String root,
  Snapshot snapshot,
) {
  final path = declaration.firstFragment.libraryFragment?.source.fullName;
  if (path == null || !path.startsWith('$root/')) {
    return null;
  }
  return snapshot.libraries[path.substring(root.length + 1)];
}

/// Resolves each candidate unit via `getResolvedUnit`, invokes [inspect],
/// fails closed when [inspect] reports unresolved identifiers, and disposes
/// the analysis context collection.
Future<List<Finding>> resolveCandidateUnits({
  required String root,
  String? sdkPath,
  required String cacheNamespace,
  required List<Source> candidates,
  required String Function(Source source) cannotResolveMessage,
  required String Function(Source source) unresolvedMessage,
  required bool Function(
    Source source,
    ResolvedUnitResult result,
    List<Finding> findings,
  )
  inspect,
}) async {
  final contexts = semanticContextCollection(
    root: root,
    includedPaths: [root],
    sdk: dartSdkPath(root, configured: sdkPath),
    cacheNamespace: cacheNamespace,
    enableSdkExperiments: false,
  );
  final findings = <Finding>[];
  try {
    for (final source in candidates) {
      final absolute = '$root/${source.path}';
      final result = await contexts
          .contextFor(absolute)
          .currentSession
          .getResolvedUnit(absolute);
      if (result is! ResolvedUnitResult) {
        throw FormatException(cannotResolveMessage(source));
      }
      if (inspect(source, result, findings)) {
        throw FormatException(unresolvedMessage(source));
      }
    }
  } finally {
    await contexts.dispose();
  }
  return findings..sort();
}

/// Resolves each candidate's proven owner library once (preserving named-part
/// imports), selects the candidate's resolved unit, invokes [inspect], and
/// disposes the analysis context collection.
Future<List<Finding>> resolveCandidateLibraries({
  required Snapshot snapshot,
  required String root,
  String? sdkPath,
  required String cacheNamespace,
  required List<Source> candidates,
  required String cannotResolveLibraryMessage,
  required String cannotResolveUnitMessage,
  required void Function(
    Source source,
    String library,
    ResolvedUnitResult unit,
    List<Finding> findings,
  )
  inspect,
  bool enableSdkExperiments = false,
}) async {
  final contexts = semanticContextCollection(
    root: root,
    includedPaths: [root],
    sdk: dartSdkPath(root, configured: sdkPath),
    cacheNamespace: cacheNamespace,
    enableSdkExperiments: enableSdkExperiments,
  );
  final findings = <Finding>[];
  final resolvedLibraries = <String, ResolvedLibraryResult>{};
  try {
    for (final source in candidates) {
      final absolute = '$root/${source.path}';
      final library = snapshot.libraries[source.path]!;
      final ownerPath = '$root/$library';
      var resolved = resolvedLibraries[library];
      if (resolved == null) {
        final result = await contexts
            .contextFor(ownerPath)
            .currentSession
            .getResolvedLibrary(ownerPath);
        if (result is! ResolvedLibraryResult) {
          throw FormatException(cannotResolveLibraryMessage);
        }
        resolved = result;
        resolvedLibraries[library] = resolved;
      }
      final units = resolved.units
          .where((unit) => unit.path == absolute)
          .toList();
      if (units.length != 1) {
        throw FormatException(cannotResolveUnitMessage);
      }
      // Resolve the proven owner library, then select its actual part unit.
      // Asking a named part to infer its owner independently can lose imports.
      inspect(source, library, units.single, findings);
    }
  } finally {
    await contexts.dispose();
  }
  return findings..sort();
}

/// Shared view-protocol rule engine for rules that scan a set of completed
/// view libraries with [ProtocolCandidateVisitor], fail closed on conditional
/// dependencies, and resolve candidate units semantically.
Future<List<Finding>> checkViewProtocol({
  required Snapshot snapshot,
  required String root,
  String? sdkPath,
  required Set<String> views,
  required Set<String> methods,
  required Set<String> functions,
  required String cacheNamespace,
  required String label,
  required bool Function(
    Source source,
    String resolvedRoot,
    ResolvedUnitResult result,
    List<Finding> findings,
  )
  inspect,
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
    if (!views.contains(snapshot.libraries[source.path] ?? source.path)) {
      continue;
    }
    final accesses = ProtocolCandidateVisitor(
      methods: methods,
      functions: functions,
    );
    source.ast.accept(accesses);
    if (accesses.offsets.isNotEmpty) {
      candidates.add(source);
    }
  }
  if (candidates.isEmpty) {
    return [];
  }
  ensureNoConditionalDependencies(
    snapshot,
    candidates,
    message: (source) =>
        '${source.path}: conditional $label-protocol provenance requires branch-specific verification.',
  );
  return resolveCandidateUnits(
    root: root,
    sdkPath: sdkPath,
    cacheNamespace: cacheNamespace,
    candidates: candidates,
    cannotResolveMessage: (source) =>
        '${source.path}: cannot resolve $label protocol access.',
    unresolvedMessage: (source) =>
        '${source.path}: unresolved $label protocol access; use a typed owner command.',
    inspect: (source, result, findings) =>
        inspect(source, root, result, findings),
  );
}

/// Authored-library AST symbol provenance resolver that reuses
/// [FlutterWidgetIdentity] for typedef harvesting and library-unit caching
/// while allowing rule-specific authored class and retired-symbol policies.
class AuthoredSymbolNamespace {
  AuthoredSymbolNamespace(
    this.snapshot, {
    required Set<String> symbols,
    required this.onClassDeclaration,
    this.onTargetDependency,
  }) : _identity = FlutterWidgetIdentity(snapshot, widgets: symbols);

  final Snapshot snapshot;
  final FlutterWidgetIdentity _identity;
  final String? Function(String originLibrary, String name) onClassDeclaration;
  final String? Function(String targetLibrary, String name)? onTargetDependency;
  final _cache = <String, String?>{};

  Set<String> get names => _identity.candidates;

  String library(String path) => snapshot.libraries[path] ?? path;

  Iterable<Source> units(String path) => _identity.units(path);

  String? symbol(
    String path,
    String name, {
    String? prefix,
    bool exported = false,
    Set<String> seen = const {},
  }) {
    final key = '$path:$name:$prefix:$exported';
    if (_cache.containsKey(key)) return _cache[key];
    final result = _lookup(
      path,
      name,
      prefix: prefix,
      exported: exported,
      seen: seen,
    );
    if (result != null || seen.isEmpty) _cache[key] = result;
    return result;
  }

  String? _lookup(
    String path,
    String name, {
    String? prefix,
    bool exported = false,
    Set<String> seen = const {},
  }) {
    final key = '$path:$name:$prefix:$exported';
    if (seen.contains(key)) return null;
    final visited = {...seen, key};
    if (prefix == null) {
      for (final unit in units(path)) {
        for (final declaration in unit.ast.declarations) {
          if (declaration is ClassDeclaration &&
              declaration.namePart.typeName.lexeme == name) {
            return onClassDeclaration(library(unit.path), name);
          }
          if (declaration is GenericTypeAlias &&
              declaration.name.lexeme == name &&
              declaration.type is NamedType) {
            final type = declaration.type as NamedType;
            return symbol(
              unit.path,
              type.name.lexeme,
              prefix: type.importPrefix?.name.lexeme,
              seen: visited,
            );
          }
        }
      }
    }
    for (final unit in units(path)) {
      for (final directive
          in unit.ast.directives.whereType<NamespaceDirective>()) {
        if (exported && directive is! ExportDirective) continue;
        if (directive is ImportDirective && directive.prefix?.name != prefix) {
          continue;
        }
        if (directive is ExportDirective && prefix != null) continue;
        if (directive.combinators.any(
          (c) =>
              c is ShowCombinator && !c.shownNames.any((n) => n.name == name) ||
              c is HideCombinator && c.hiddenNames.any((n) => n.name == name),
        )) {
          continue;
        }
        for (final uri in [
          directive.uri.stringValue,
          ...directive.configurations.map((c) => c.uri.stringValue),
        ]) {
          final target = unit.dependencies
              .where((d) => d.uri == uri)
              .firstOrNull
              ?.target;
          if (target == null) continue;
          final direct = onTargetDependency?.call(target, name);
          if (direct != null) return direct;
          final resolved = symbol(target, name, exported: true, seen: visited);
          if (resolved != null) return resolved;
        }
      }
    }
    return null;
  }
}

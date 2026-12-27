import 'dart:convert';
import 'dart:io';

import '../dart_sdk.dart';
import '../fixture_contract.dart';
import '../model.dart';
import '../proof_process.dart';

typedef SemanticRuleCheck =
    Future<List<Finding>> Function(
      Snapshot snapshot,
      String root, {
      String? sdkPath,
    });

void requireProof(bool condition, String message) {
  if (!condition) throw StateError(message);
}

String? parseCompiledBinaryArg(List<String> args) {
  if (args.isEmpty) return null;
  if (args.length != 2 ||
      args.first != '--compiled' ||
      !File(args.last).existsSync()) {
    throw const FormatException('Use [--compiled EXISTING_BINARY]');
  }
  return File(args.last).absolute.path;
}

/// Rewrites the repository package config into [workspace] with `wing`
/// pointing to [workspace] and all external package roots resolved absolutely.
void writeRebasedPackageConfig(Directory workspace) {
  final original = File('.dart_tool/package_config.json');
  final configuration = jsonDecode(original.readAsStringSync()) as Map;
  final packages = (configuration['packages'] as List).cast<Map>();
  final config = File('${workspace.path}/.dart_tool/package_config.json');
  config.parent.createSync(recursive: true);
  config.writeAsStringSync(
    jsonEncode({
      ...configuration,
      'packages': [
        for (final package in packages)
          {
            ...package,
            'rootUri': package['name'] == 'wing'
                ? workspace.uri.toString()
                : original.uri.resolve(package['rootUri'] as String).toString(),
          },
      ],
    }),
  );
}

/// Resets `lib/` in [workspace], writes fixture sources, synthetic `wing`
/// package config, and `roles.json`, returning the path to `roles.json`.
String materializeJsonFixtureWorkspace(
  Directory workspace,
  Map files, {
  required String feature,
}) {
  final sources = Directory('${workspace.path}/lib');
  if (sources.existsSync()) sources.deleteSync(recursive: true);
  final roles = <String, Object>{};
  for (final entry in files.entries) {
    final path = entry.key as String;
    final data = entry.value as Map;
    final file = File('${workspace.path}/$path');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(data['source'] as String);
    roles[path] = {
      'role': data['role'],
      'feature': feature,
      'library': data['library'] ?? path,
    };
  }
  final config = File('${workspace.path}/.dart_tool/package_config.json');
  config.parent.createSync(recursive: true);
  config.writeAsStringSync(
    jsonEncode({
      'configVersion': 2,
      'packages': [
        {
          'name': 'wing',
          'rootUri': '../',
          'packageUri': 'lib/',
          'languageVersion': '3.12',
        },
      ],
    }),
  );
  final rolesPath = '${workspace.path}/roles.json';
  File(rolesPath).writeAsStringSync(jsonEncode({'schema': 1, 'files': roles}));
  return rolesPath;
}

/// Invokes a standard `--json` architecture rule CLI, validates its exit code,
/// verifies `[ARCH_INPUT]` on exit 2 (returning `null`), or decodes and returns
/// the `problems` rows on exits 0 and 1.
Future<List<Map>?> runCliProblemsProof({
  required String caseName,
  required String ruleScript,
  required String rootPath,
  required String rolesPath,
  required int expectedExit,
}) async {
  final result = await runProofProcess(proofDartExecutable, [
    'run',
    ruleScript,
    '--root',
    rootPath,
    '--roles',
    rolesPath,
    '--json',
  ]);
  if (result.exitCode != expectedExit) {
    throw StateError(
      '$caseName: CLI ${result.exitCode}: ${result.stdout} ${result.stderr}',
    );
  }
  if (expectedExit == 2) {
    if (!(result.stderr as String).contains('[ARCH_INPUT]')) {
      throw StateError('Missing CLI input diagnostic');
    }
    return null;
  }
  return ((jsonDecode(result.stdout as String) as Map)['problems'] as List)
      .cast<Map>();
}

class SnapshotProofCase {
  const SnapshotProofCase(
    this.name,
    this.files,
    this.exit, {
    this.line = 1,
    this.libraries = const {},
    this.file,
    this.subject,
  });

  final String name;
  final Map<String, String> files;
  final int exit;
  final int line;
  final Map<String, String> libraries;
  final String? file;
  final String? subject;
}

/// Runs a snapshot-based rule proof across [cases] and verifies 3-exit CLI
/// representatives through `runProofProcess`.
Future<void> runSnapshotRuleProof({
  required String ruleId,
  required List<Finding> Function(Snapshot) check,
  required String ruleScript,
  required String tempPrefix,
  required String feature,
  required String defaultFile,
  required List<SnapshotProofCase> cases,
  String? defaultSubject,
  Map<String, String> baseFiles = const {},
  bool Function(String path, SnapshotProofCase fixture)? isViewRole,
  Set<String> cliRepresentatives = const {
    'original-direct',
    'typed-owner',
    'missing-part',
  },
  Map<String, int>? cliRepresentativeExits,
}) => withProofProcesses(() async {
  final cliExits = <int>{};
  final exercised = <String, int>{};
  for (final fixture in cases) {
    final directory = Directory.systemTemp.createTempSync(tempPrefix);
    try {
      final roles = <String, Object>{};
      final combinedFiles = baseFiles.isEmpty
          ? fixture.files
          : <String, String>{...baseFiles, ...fixture.files};
      for (final entry in combinedFiles.entries) {
        final file = File('${directory.path}/${entry.key}');
        file.parent.createSync(recursive: true);
        file.writeAsStringSync(entry.value);
        final viewRole = isViewRole != null
            ? isViewRole(entry.key, fixture)
            : entry.key == defaultFile;
        roles[entry.key] = {
          'role': viewRole ? 'view' : 'utility',
          'feature': feature,
          'library': fixture.libraries[entry.key] ?? entry.key,
        };
      }
      final rolePath = '${directory.path}/roles.json';
      File(
        rolePath,
      ).writeAsStringSync(jsonEncode({'schema': 1, 'files': roles}));
      var actual = 0;
      var findings = <Finding>[];
      try {
        final snapshot = Snapshot.load(directory.path, rolePath);
        findings = check(snapshot);
        actual = findings.isEmpty ? 0 : 1;
      } on FormatException {
        actual = 2;
      }
      final expectedFile = fixture.file ?? defaultFile;
      final expectedSubject = fixture.subject ?? defaultSubject;
      if (actual != fixture.exit ||
          (actual == 1 &&
              (findings.length != 1 ||
                  findings.single.id != ruleId ||
                  findings.single.file != expectedFile ||
                  findings.single.line != fixture.line ||
                  (expectedSubject != null &&
                      findings.single.subject != expectedSubject)))) {
        throw StateError(
          '${fixture.name}: expected ${fixture.exit}, got $actual / $findings',
        );
      }
      final runCli = cliRepresentativeExits != null
          ? cliRepresentativeExits.containsKey(fixture.name)
          : cliRepresentatives.contains(fixture.name);
      if (runCli) {
        if (cliRepresentativeExits != null) {
          if (exercised.containsKey(fixture.name) ||
              cliRepresentativeExits[fixture.name] != fixture.exit) {
            throw StateError('Duplicate or altered CLI representative');
          }
          exercised[fixture.name] = fixture.exit;
        } else {
          if (!cliExits.add(fixture.exit)) {
            throw StateError('Duplicate CLI representative');
          }
        }
        final diagnostics = await runCliProblemsProof(
          caseName: fixture.name,
          ruleScript: ruleScript,
          rootPath: directory.path,
          rolesPath: rolePath,
          expectedExit: fixture.exit,
        );
        if (diagnostics != null) {
          if (fixture.exit == 0
              ? diagnostics.isNotEmpty
              : diagnostics.length != 1 ||
                    diagnostics.single['id'] != ruleId ||
                    diagnostics.single['file'] != expectedFile ||
                    diagnostics.single['line'] != fixture.line ||
                    (expectedSubject != null &&
                        diagnostics.single['subject'] != expectedSubject)) {
            throw StateError('CLI diagnostic identity/location mismatch');
          }
        }
      }
    } finally {
      directory.deleteSync(recursive: true);
    }
  }
  if (cliRepresentativeExits != null) {
    if (exercised.length != cliRepresentativeExits.length ||
        cliRepresentativeExits.entries.any(
          (entry) => exercised[entry.key] != entry.value,
        )) {
      throw StateError('CLI exits 1/0/2 were not all proved');
    }
  } else if (cliExits.length != 3) {
    throw StateError('CLI exits 1/0/2 were not all proved');
  }
  stdout.writeln(
    '$ruleId: ${cases.length} detector fixtures; three CLI representatives passed',
  );
});

/// Runs a JSON-fixture semantic rule proof across all cases validated by
/// `validatedProofCases`, plus source and optional `--compiled` CLI checks and
/// an explicit invalid-SDK rejection check on [invalidSdkCase].
Future<void> runJsonFixtureRuleProof({
  required List<String> arguments,
  required String ruleId,
  required SemanticRuleCheck check,
  required String ruleScript,
  required String fixturePath,
  required String tempPrefix,
  required String feature,
  required Set<String> cliCases,
  String invalidSdkCase = 'owner-command',
}) => withProofProcesses(() async {
  final compiled = parseCompiledBinaryArg(arguments);
  final sdkPath = dartSdkPath(Directory.current.path);
  final fixture = jsonDecode(File(fixturePath).readAsStringSync()) as Map;
  final clock = Stopwatch()..start();
  var passed = 0;
  final workspace = Directory.systemTemp.createTempSync(tempPrefix);
  try {
    for (final entry in validatedProofCases(
      fixture['cases'],
      requiredNames: cliCases,
    )) {
      final rolesPath = materializeJsonFixtureWorkspace(
        workspace,
        entry['files'] as Map,
        feature: feature,
      );
      final snapshot = Snapshot.load(workspace.path, rolesPath);
      final expected = entry['exit'];
      List<Finding>? findings;
      var actual = 0;
      try {
        findings = await check(snapshot, workspace.path, sdkPath: sdkPath);
        actual = findings.isEmpty ? 0 : 1;
      } on FormatException {
        actual = 2;
      }
      if (actual != expected ||
          findings?.any(
                (f) =>
                    f.id != ruleId || !f.file.startsWith('lib/') || f.line < 1,
              ) ==
              true) {
        throw StateError(
          '${entry['name']}: expected exit $expected, got $actual / $findings',
        );
      }
      if (expected == 1 &&
          (findings!.length != 1 ||
              findings.single.file != entry['diagnosticFile'] ||
              findings.single.line != entry['diagnosticLine'])) {
        throw StateError(
          '${entry['name']}: diagnostic location did not match: $findings',
        );
      }
      // Prove a bad/valid/input fixture through the actual independent CLI;
      // a swallowed exit status must not pass the quality gate.
      if (cliCases.contains(entry['name'])) {
        final result = await runProofProcess(proofDartExecutable, [
          'run',
          ruleScript,
          '--root',
          workspace.path,
          '--roles',
          rolesPath,
          '--json',
        ]);
        void prove(ProcessResult result) {
          if (result.exitCode != expected) {
            throw StateError(
              '${entry['name']}: executable returned ${result.exitCode}: ${result.stdout} ${result.stderr}',
            );
          }
          if (expected == 1) {
            final output = jsonDecode(result.stdout as String) as Map;
            final diagnostic = (output['findings'] as List).single as Map;
            if (diagnostic['id'] != ruleId ||
                diagnostic['file'] != entry['diagnosticFile'] ||
                diagnostic['line'] != entry['diagnosticLine']) {
              throw StateError(
                'Executable failed intended diagnostic/location proof',
              );
            }
          }
          if (expected == 2 &&
              !(result.stderr as String).contains('[$ruleId INPUT]')) {
            throw StateError(
              'Unverifiable fixture missed typed input diagnostic',
            );
          }
        }

        prove(result);
        if (compiled != null) {
          final compiledResult = await runProofProcess(compiled, [
            '--root',
            workspace.path,
            '--roles',
            rolesPath,
            '--json',
            '--sdk',
            sdkPath,
          ]);
          prove(compiledResult);
        }
        if (entry['name'] == invalidSdkCase) {
          for (final (executable, prefix) in <(String, List<String>)>[
            (proofDartExecutable, ['run', ruleScript]),
            if (compiled != null) (compiled, <String>[]),
          ]) {
            final invalid = await runProofProcess(executable, [
              ...prefix,
              '--root',
              workspace.path,
              '--roles',
              rolesPath,
              '--json',
              '--sdk',
              '${workspace.path}/invalid-sdk',
            ]);
            if (invalid.exitCode != 2 ||
                !(invalid.stderr as String).contains('[$ruleId INPUT]')) {
              throw StateError(
                'Explicit invalid SDK must fail before no-candidate shortcut',
              );
            }
          }
        }
      }
      passed++;
    }
  } finally {
    workspace.deleteSync(recursive: true);
  }
  stdout.writeln(
    '$ruleId: $passed fixtures passed in ${clock.elapsedMilliseconds} ms',
  );
});

class CompiledProofCase {
  const CompiledProofCase(
    this.name,
    this.source, {
    required this.file,
    required this.line,
    this.extra = const {},
    this.count = 0,
    this.input = false,
    this.cli = false,
  });

  final String name;
  final String source;
  final String file;
  final Map<String, String> extra;
  final int count;
  final int line;
  final bool input;
  final bool cli;
}

class RebasedProofWorkspace {
  RebasedProofWorkspace({
    required String tempPrefix,
    required this.sourcePath,
    required this.baseSources,
    required this.role,
    required this.feature,
    this.cleanDirectories = const ['lib'],
    this.onlyUnderLib = false,
    this.substituteRoot = false,
  }) : directory = Directory.systemTemp.createTempSync(tempPrefix);

  final Directory directory;
  final String sourcePath;
  final Map<String, String> baseSources;
  final String role;
  final String feature;
  final List<String> cleanDirectories;
  final bool onlyUnderLib;
  final bool substituteRoot;

  String get rolesPath => '${directory.path}/roles.json';
  Snapshot get snapshot => Snapshot.load(directory.path, rolesPath);
  void dispose() => directory.deleteSync(recursive: true);

  void load(CompiledProofCase fixture) {
    // Recreate fixture inputs while retaining analyzer-owned SDK summaries.
    for (final name in cleanDirectories) {
      final input = Directory('${directory.path}/$name');
      if (input.existsSync()) input.deleteSync(recursive: true);
    }
    final sources = {
      ...baseSources,
      sourcePath: fixture.source,
      ...fixture.extra,
    };
    final roles = <String, Object>{};
    for (final entry in sources.entries) {
      final file = File('${directory.path}/${entry.key}');
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(
        substituteRoot
            ? entry.value.replaceAll('{{ROOT}}', directory.uri.toString())
            : entry.value,
      );
      if (!onlyUnderLib || entry.key.startsWith('lib/')) {
        roles[entry.key] = {
          'role': role,
          'feature': feature,
          'library': entry.key,
        };
      }
    }
    File(
      rolesPath,
    ).writeAsStringSync(jsonEncode({'schema': 1, 'files': roles}));
    writeRebasedPackageConfig(directory);
  }
}

/// Runs an API + source/AOT CLI proof over [cases] materialized in a workspace
/// built by [createWorkspace]. When [runAllCompiled] is true, every case runs
/// under the compiled binary when provided; otherwise compiled runs follow
/// `fixture.cli`.
Future<void> runCompiledApiCliProof({
  required List<String> args,
  required String ruleId,
  required SemanticRuleCheck check,
  required String ruleScript,
  required RebasedProofWorkspace Function() createWorkspace,
  required List<CompiledProofCase> cases,
  required bool runAllCompiled,
  bool requireTaggedInvalidSdkError = false,
}) => withProofProcesses(() async {
  final compiled = parseCompiledBinaryArg(args);
  final sdk = dartSdkPath(Directory.current.path);
  final cliExits = <String, Set<int>>{
    'source': {},
    if (compiled != null) 'aot': {},
  };
  var passed = 0;
  final workspace = createWorkspace();
  try {
    for (final fixture in cases) {
      workspace.load(fixture);
      List<Finding>? findings;
      var actual = 0;
      try {
        findings = await check(
          workspace.snapshot,
          workspace.directory.path,
          sdkPath: sdk,
        );
        actual = findings.isEmpty ? 0 : 1;
      } on FormatException {
        actual = 2;
      }
      final expected = fixture.input
          ? 2
          : fixture.count == 0
          ? 0
          : 1;
      requireProof(
        actual == expected,
        '${fixture.name}: expected $expected, got $actual: $findings',
      );
      if (!fixture.input) {
        requireProof(
          findings!.length == fixture.count,
          '${fixture.name}: wrong diagnostic count $findings',
        );
        for (final finding in findings) {
          requireProof(
            finding.id == ruleId &&
                finding.file == fixture.file &&
                finding.line == fixture.line,
            '${fixture.name}: wrong provenance/location $finding',
          );
        }
      }
      for (final (executable, prefix) in <(String, List<String>)>[
        if (fixture.cli) (proofDartExecutable, ['run', ruleScript]),
        if (compiled != null && (runAllCompiled || fixture.cli))
          (compiled, <String>[]),
      ]) {
        final result = await runProofProcess(executable, [
          ...prefix,
          '--root',
          workspace.directory.path,
          '--roles',
          workspace.rolesPath,
          '--sdk',
          sdk,
          '--json',
        ]);
        requireProof(
          result.exitCode == expected,
          '${fixture.name}: actual CLI ${result.exitCode}: ${result.stdout}${result.stderr}',
        );
        cliExits[prefix.isEmpty ? 'aot' : 'source']!.add(result.exitCode);
        if (expected == 2) {
          requireProof(
            '${result.stderr}'.contains('[$ruleId INPUT]'),
            '${fixture.name}: missing input diagnostic',
          );
        } else {
          final rows =
              ((jsonDecode(result.stdout as String) as Map)['findings'] as List)
                  .cast<Map>();
          requireProof(
            rows.length == fixture.count &&
                rows.every(
                  (finding) =>
                      finding['id'] == ruleId &&
                      finding['file'] == fixture.file &&
                      finding['line'] == fixture.line,
                ),
            '${fixture.name}: wrong CLI diagnostic',
          );
        }
        if (expected == 0) {
          final invalidSdk = await runProofProcess(executable, [
            ...prefix,
            '--root',
            workspace.directory.path,
            '--roles',
            workspace.rolesPath,
            '--sdk',
            '${workspace.directory.path}/missing-sdk',
          ]);
          requireProof(
            invalidSdk.exitCode == 2 &&
                (!requireTaggedInvalidSdkError ||
                    '${invalidSdk.stderr}'.contains('[$ruleId INPUT]')),
            '${fixture.name}: invalid SDK accepted clean scope',
          );
        }
      }
      passed++;
    }
  } finally {
    workspace.dispose();
  }
  requireProof(
    cliExits.values.every((exits) => exits.containsAll({0, 1, 2})),
    'Every enabled CLI mode must prove rejection, acceptance and input failure',
  );
  stdout.writeln(
    '$ruleId: $passed API fixtures; actual source${compiled == null ? '' : '+AOT'} CLI invalid1/valid0/input2 and invalid SDK2 passed.',
  );
});

import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';

Iterable<String?> directiveUris(Directive directive) sync* {
  if (directive is NamespaceDirective) {
    yield directive.uri.stringValue;
    for (final configuration in directive.configurations) {
      yield configuration.uri.stringValue;
    }
  } else if (directive is PartDirective) {
    yield directive.uri.stringValue;
  } else if (directive is PartOfDirective && directive.uri != null) {
    yield directive.uri!.stringValue;
  }
}

List<String>? imports(File file) {
  final result = parseString(
    content: file.readAsStringSync(),
    path: file.path,
    throwIfDiagnostics: false,
  );
  if (result.errors.isNotEmpty) return null;
  final uris = result.unit.directives.expand(directiveUris).toList();
  if (uris.contains(null)) return null;
  return uris.cast<String>();
}

void main(List<String> arguments) {
  final root = Directory(arguments.single).absolute;
  final graph = <String, List<String>?>{};
  for (final area in ['lib', 'test', 'integration_test', 'tools']) {
    final directory = Directory.fromUri(root.uri.resolve('$area/'));
    if (!directory.existsSync()) continue;
    for (final file in directory.listSync(
      recursive: true,
      followLinks: false,
    )) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final relative = file.path
          .substring(root.path.length + 1)
          .replaceAll(Platform.pathSeparator, '/');
      graph[relative] = imports(file);
    }
  }
  stdout.writeln(jsonEncode(graph));
}

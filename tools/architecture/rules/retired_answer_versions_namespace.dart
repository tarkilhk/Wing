import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import '../cli.dart' as cli;
import '../model.dart';
import '../rule_helpers.dart';

const id = 'ARCH_RETIRED_ANSWER_VERSIONS_NAMESPACE';
const library = 'lib/core/services/profile_workspace_controller.dart';
const prefix = 'answer_versions_v1_';

/// Exact retired literal namespace in its former containing workspace library.
/// This does not evaluate aliases, arbitrary expressions or storage behavior.
List<Finding> check(Snapshot snapshot) {
  final findings = <Finding>[];
  for (final source in validateUriOnlyLibraryNamespace(
    snapshot,
    library,
    label: 'retired-answer namespace',
  )) {
    final literals = _RetiredLiterals(source);
    source.ast.accept(literals);
    findings.addAll(literals.findings);
  }
  return findings..sort();
}

class _RetiredLiterals extends RecursiveAstVisitor<void> {
  _RetiredLiterals(this.source);
  final Source source;
  final findings = <Finding>[];

  bool _record(AstNode node, String? value) {
    if (value?.startsWith(prefix) != true) {
      return false;
    }
    findings.add(
      Finding(
        id,
        source.path,
        source.lineAt(node.offset),
        prefix,
        'Remove the retired answer-versions preferences namespace from its canonical workspace owner.',
      ),
    );
    return true;
  }

  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) {
    _record(node, node.value);
  }

  @override
  void visitAdjacentStrings(AdjacentStrings node) {
    // Constant adjacent literal fragments form one actual Dart string.
    if (!_record(node, node.stringValue)) {
      super.visitAdjacentStrings(node);
    }
  }

  @override
  void visitStringInterpolation(StringInterpolation node) {
    for (final fragment in node.elements.whereType<InterpolationString>()) {
      _record(fragment, fragment.value);
    }
    // Expressions inside interpolation may contain an independent literal.
    super.visitStringInterpolation(node);
  }
}

Future<void> main(List<String> arguments) =>
    cli.run([...arguments, '--strict'], {id: check});

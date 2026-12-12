import 'package:flutter/foundation.dart' show setEquals;

import 'profile_connectors.dart';

/// Effective include and exclude semantics shared by setup and suggestions.
final class McpToolFilter {
  McpToolFilter(this.include, this.exclude)
    : _exact = (include ?? exclude).toSet(),
      _patterns = [
        for (final pattern in include ?? exclude)
          if (_isPattern(pattern)) _compilePattern(pattern),
      ];

  factory McpToolFilter.decode(Object? wire) {
    if (wire == null) return McpToolFilter(null, const []);
    if (wire is! Map) throw const FormatException('Invalid MCP tool policy');
    return McpToolFilter(
      _names(wire['include']),
      _names(wire['exclude']) ?? [],
    );
  }

  final List<String>? include;
  final List<String> exclude;
  final Set<String> _exact;
  final List<RegExp> _patterns;
  bool get all => include == null && exclude.isEmpty;
  bool get hasPatterns => exclude.isNotEmpty || _patterns.isNotEmpty;

  bool allows(String name) {
    final matches =
        _exact.contains(name) ||
        _patterns.any((pattern) => pattern.hasMatch(name));
    return include != null ? matches : !matches;
  }

  Set<String> selection(Iterable<ConnectorTool> tools) => {
    for (final tool in tools)
      if (allows(tool.name)) tool.name,
    for (final name in include ?? const <String>[])
      if (!_isPattern(name)) name,
  };

  bool matchesSelection(List<String>? selection) => selection == null
      ? all
      : include != null &&
            exclude.isEmpty &&
            setEquals(include!.toSet(), selection.toSet());

  static List<String>? _names(Object? wire) => switch (wire) {
    null => null,
    String() => [wire],
    List() when wire.every((item) => item is String) => wire.cast<String>(),
    _ => throw const FormatException('Invalid MCP tool filter'),
  };
}

bool _isPattern(String name) =>
    name.contains('*') || name.contains('?') || name.contains('[');

RegExp _compilePattern(String pattern) {
  final regex = StringBuffer('^');
  for (var index = 0; index < pattern.length; index++) {
    final char = pattern[index];
    if (char == '*') {
      regex.write('.*');
    } else if (char == '?') {
      regex.write('.');
    } else if (char == '[') {
      // A leading ] inside a class is a member, as in Python fnmatch.
      var start = index + 1;
      final negated = start < pattern.length && pattern[start] == '!';
      if (negated) start++;
      final end = pattern.indexOf(
        ']',
        start < pattern.length && pattern[start] == ']' ? start + 1 : start,
      );
      if (end < 0) {
        regex.write(r'\[');
        continue;
      }
      final members = pattern.substring(start, end);
      regex.write(_characterClass(members, negated));
      index = end;
    } else {
      regex.write(RegExp.escape(char));
    }
  }
  return RegExp('$regex\$', dotAll: true, unicode: true);
}

String _characterClass(String members, bool negated) {
  final points = members.runes.toList();
  final characterClass = StringBuffer();
  String escape(int code) => '\\u{${code.toRadixString(16)}}';
  for (var index = 0; index < points.length; index++) {
    if (index + 2 < points.length && points[index + 1] == 45) {
      if (points[index] <= points[index + 2]) {
        characterClass.write(
          '${escape(points[index])}-${escape(points[index + 2])}',
        );
      }
      index += 2;
    } else {
      characterClass.write(escape(points[index]));
    }
  }
  if (characterClass.isEmpty) return negated ? '.' : '(?!)';
  return '[${negated ? '^' : ''}$characterClass]';
}

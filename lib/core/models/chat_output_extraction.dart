import 'dart:convert';

import 'package:markdown/markdown.dart' as md;

import 'answer_versions.dart';
import 'chat_output.dart';
import 'deliverable_reference.dart';
import 'media_reference.dart';
import 'user_message_content.dart';

final _media = RegExp(mediaReferencePattern, caseSensitive: false);
final _url = RegExp(r'''https?://[^\s<>"')]+''');
final _unixPath = RegExp(
  r'''(^|[\s("'`])((?:/|~[\\/]|\.\.?[\\/]|\\\\)[^\s"'`<>]+(?:\.[a-z0-9]{1,8})?)''',
  caseSensitive: false,
  multiLine: true,
);
final _windowsPath = RegExp(
  r'''(^|[\s("'`])([A-Za-z]:[\\/][^\s"'`<>]+(?:\.[a-z0-9]{1,8})?)''',
  caseSensitive: false,
  multiLine: true,
);
final _fileExtension = RegExp(
  r'\.(?:png|jpe?g|gif|webp|svg|bmp|pdf|txt|json|md|markdown|csv|docx?|xlsx?|pptx?|odt|ods|odp|rtf|epub|html?|zip|7z|rar|tar|gz|tgz|bz2|xz|avi|flac|m4a|mkv|mp3|ogg|opus|wav|webm|mp4|mov)(?:\?.*)?$',
  caseSensitive: false,
);
final _producerTool = RegExp(
  r'(?:^|_)(?:creat(?:e|ion)|download|export|generat(?:e|ion)|render|save|speech|tts|write)(?:_|$)',
  caseSensitive: false,
);
final _strongToolKey = RegExp(
  r'^(?:artifact_(?:file|image|path|url)|files?_(?:created|modified|written)|generated_(?:file|image|path|url)|media_tag|output_(?:file|path|url)|result_(?:file|path|url)|saved_to|screenshot_path)$',
  caseSensitive: false,
);
final _producerToolKey = RegExp(
  r'^(?:artifact(?:s|_(?:file|image|path|url))?|attachment(?:s|_(?:file|image|path|url))?|download(?:s|_(?:file|path|url))?|(?:audio|image|video)(?:_(?:file|path|url))?|file_path|local_path|media(?:_(?:file|path|url))?|path)$',
  caseSensitive: false,
);

typedef _AddOutput =
    void Function(String candidate, {bool explicit, bool image});

/// Extracts items in row order, preserving the first occurrence of a target.
List<ChatOutput> extractChatOutputs(Iterable<Map<String, dynamic>> history) {
  final found = <String, ChatOutput>{};

  for (final message in history) {
    if (isHiddenAnswerMessage(message)) continue;
    final id = message['id'];
    final sourceRowId = id is int && id > 0 ? id : null;

    void add(String candidate, {bool explicit = false, bool image = false}) {
      final target = normalizeMediaPath(candidate);
      if (!_looksLikeOutput(target, explicit: explicit) ||
          found.containsKey(target)) {
        return;
      }
      final file =
          isMediaFilePath(target) ||
          explicit && !isMediaWebUrl(target) && _fileExtension.hasMatch(target);
      found[target] = ChatOutput(
        kind:
            image ||
                isMediaImagePath(target) ||
                target.toLowerCase().startsWith('data:image/')
            ? ChatOutputKind.image
            : file
            ? ChatOutputKind.file
            : ChatOutputKind.link,
        path: file ? target : null,
        url: file ? null : target,
        label: _label(target),
        sourceRowId: sourceRowId,
      );
    }

    switch (message['role']) {
      case 'assistant':
        _collectText(_messageText(message), add);
      case 'tool':
        _collectTool(message, _messageText(message), add);
      case 'user':
        for (final attachment in UserMessageContent.fromMessage(
          message,
        ).attachments) {
          final item = _attachmentItem(attachment, sourceRowId);
          if (item != null) found.putIfAbsent(item.target, () => item);
        }
    }
  }
  return found.values.toList();
}

ChatOutput? _attachmentItem(
  UserMessageAttachment attachment,
  int? sourceRowId,
) {
  final target = attachment.target;
  final external = isMediaWebUrl(target);
  final embedded = attachment.isImage && target.startsWith('data:image/');
  if (target.trim().isEmpty ||
      !external && !embedded && hasUnsupportedMediaScheme(target)) {
    return null;
  }
  final local = !external && !embedded;
  return ChatOutput(
    kind: attachment.isImage
        ? ChatOutputKind.image
        : local
        ? ChatOutputKind.file
        : ChatOutputKind.link,
    path: local ? target : null,
    url: local ? null : target,
    label: attachment.name,
    sourceRowId: sourceRowId,
  );
}

void _collectText(String text, _AddOutput add) {
  for (final match in _media.allMatches(text)) {
    add(mediaReferenceTarget(match.group(1) ?? ''), explicit: true);
  }
  // Code can describe API routes, commands or examples. Only explicit MEDIA
  // above is delivery intent inside code; never scan code as implicit files.
  final prose = StringBuffer();
  void visit(md.Node node) {
    if (node is md.Text) {
      prose.writeln(node.text);
      return;
    }
    if (node is! md.Element || node.tag == 'code' || node.tag == 'pre') return;
    if (node.tag == deliverableElementTag) {
      final path = node.attributes['path'];
      if (path != null) {
        add(
          path,
          explicit: true,
          image: node.attributes['kind'] == ChatOutputKind.image.name,
        );
      }
      return;
    }
    final target = switch (node.tag) {
      'a' => node.attributes['href'],
      'img' => node.attributes['src'],
      _ => null,
    };
    if (target != null) add(target, explicit: true, image: node.tag == 'img');
    for (final child in node.children ?? const <md.Node>[]) {
      visit(child);
    }
  }

  final document = md.Document(
    inlineSyntaxes: [LiteralCodeSyntax(), PreviewDirectiveSyntax()],
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  );
  for (final node in document.parse(text)) {
    visit(node);
  }
  text = prose.toString();
  for (final match in _url.allMatches(text)) {
    add(match.group(0) ?? '');
  }
  for (final match in _unixPath.allMatches(text)) {
    add(match.group(2) ?? '');
  }
  for (final match in _windowsPath.allMatches(text)) {
    add(match.group(2) ?? '');
  }
}

void _collectTool(Map<String, dynamic> message, String text, _AddOutput add) {
  final name =
      (message['tool_name'] ?? message['name'])
          ?.toString()
          .trim()
          .toLowerCase() ??
      '';
  final producer =
      _producerTool.hasMatch(name) || name.startsWith('bfl_flux3_');
  if (producer) {
    for (final match in _media.allMatches(text)) {
      add(mediaReferenceTarget(match.group(1) ?? ''), explicit: true);
    }
  }
  if (name == 'browser_vision') {
    final screenshot = RegExp(
      r'Screenshot path:\s*([^\r\n<>]+)',
      caseSensitive: false,
    );
    for (final match in screenshot.allMatches(text)) {
      add(match.group(1) ?? '', explicit: true);
    }
  }

  final payloads = <Object?>[];
  for (final candidate in [text, _untrustedPayload(text)]) {
    if (candidate == null || candidate.trim().isEmpty) continue;
    try {
      payloads.add(jsonDecode(candidate));
    } on FormatException {
      // Tool prose is common and is not a structured output contract.
    }
  }
  final content = message['content'];
  if (content is Map && content['_multimodal'] == true) {
    payloads.add(content['meta']);
  } else if (content is! String) {
    payloads.add(content);
  }
  for (final payload in payloads) {
    _visitPayload(payload, '', producer, add);
  }
}

void _visitPayload(
  Object? value,
  String keyPath,
  bool producer,
  _AddOutput add,
) {
  if (value is String) {
    final allowed = keyPath
        .split('.')
        .where((part) => part.isNotEmpty && int.tryParse(part) == null)
        .any(
          (part) =>
              _strongToolKey.hasMatch(part) ||
              producer && _producerToolKey.hasMatch(part),
        );
    if (!allowed) return;
    for (final match in _media.allMatches(value)) {
      add(mediaReferenceTarget(match.group(1) ?? ''), explicit: true);
    }
    add(value, explicit: true);
  } else if (value is List) {
    for (var i = 0; i < value.length; i++) {
      _visitPayload(value[i], '$keyPath.$i', producer, add);
    }
  } else if (value is Map) {
    for (final entry in value.entries) {
      _visitPayload(
        entry.value,
        keyPath.isEmpty ? '${entry.key}' : '$keyPath.${entry.key}',
        producer,
        add,
      );
    }
  }
}

String _messageText(Map<String, dynamic> message) {
  for (final key in const ['content', 'text', 'context']) {
    final value = message[key];
    if (value is String && value.trim().isNotEmpty) return value;
  }
  return '';
}

String? _untrustedPayload(String text) {
  final trimmed = text.trim();
  final open = RegExp(
    r'^<untrusted_tool_result\b[^>]*>\s*',
  ).firstMatch(trimmed);
  if (open == null) return null;
  final end = trimmed.lastIndexOf('</untrusted_tool_result>');
  if (end <= open.end) return null;
  final wrapped = trimmed.substring(open.end, end).trim();
  final payload = wrapped.indexOf(RegExp(r'\r?\n\r?\n'));
  return (payload < 0 ? wrapped : wrapped.substring(payload).trim());
}

bool _looksLikeOutput(String value, {required bool explicit}) =>
    isMediaWebUrl(value) ||
    value.startsWith('data:image/') ||
    (isMediaFilePath(value) || explicit) && _fileExtension.hasMatch(value);

String _label(String target) {
  if (target.startsWith('data:image/')) return 'Embedded image';
  var value = target;
  final uri = Uri.tryParse(target);
  if (uri != null && uri.hasScheme && uri.pathSegments.isNotEmpty) {
    value = uri.pathSegments.last;
  } else {
    value =
        target
            .split(RegExp(r'[\\/]'))
            .where((part) => part.isNotEmpty)
            .lastOrNull ??
        target;
  }
  try {
    return Uri.decodeComponent(value);
  } on ArgumentError {
    return value;
  }
}

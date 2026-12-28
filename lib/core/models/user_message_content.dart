import 'answer_versions.dart';
import 'composer_reference.dart';
import 'media_reference.dart';

/// An attachment in a sent user message. Paths always belong to the server.
class UserMessageAttachment {
  final String name;
  final String target;
  final bool isImage;

  const UserMessageAttachment({
    required this.name,
    required this.target,
    required this.isImage,
  });

  bool get isVideo =>
      !isImage &&
      (isSupportedVideoMedia(name) || isSupportedVideoMedia(remotePath));

  /// Canonical server path, stripping any `@file:` / `@image:` upload receipt
  /// prefix and optional quotes.
  String get remotePath {
    final trimmed = target.trim();
    final match = _referencePrefix.firstMatch(trimmed);
    if (match == null) return target;
    var value = match.group(1)!;
    if (value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) ||
            (value.startsWith("'") && value.endsWith("'")) ||
            (value.startsWith('`') && value.endsWith('`')))) {
      value = value.substring(1, value.length - 1);
    }
    return value;
  }

  /// Passive metadata for the reading cache, without bytes or upload authority.
  bool get canCacheReadingMetadata =>
      name.isNotEmpty &&
      name.length <= 1024 &&
      target.isNotEmpty &&
      target.length <= 8192 &&
      Uri.tryParse(target.trimLeft())?.scheme.toLowerCase() != 'data';

  Map<String, dynamic> toReadingJson() => {
    'name': name,
    'target': target,
    'is_image': isImage,
  };

  static UserMessageAttachment? fromReadingJson(Object? value) {
    if (value is! Map ||
        value['name'] is! String ||
        value['target'] is! String ||
        value['is_image'] is! bool) {
      return null;
    }
    final attachment = UserMessageAttachment(
      name: value['name'] as String,
      target: value['target'] as String,
      isImage: value['is_image'] as bool,
    );
    return attachment.canCacheReadingMetadata ? attachment : null;
  }

  String get extension {
    final dot = name.lastIndexOf('.');
    return dot > 0 && dot < name.length - 1
        ? name.substring(dot + 1).toUpperCase()
        : 'FILE';
  }
}

/// Keeps attachment bytes and server references out of the visible prose.
/// Copy/edit/replay continue to use the original message projection.
class UserMessageContent {
  final String text;
  final List<UserMessageAttachment> attachments;

  const UserMessageContent(this.text, this.attachments);

  factory UserMessageContent.fromMessage(Map<String, dynamic> message) {
    final attachments = <UserMessageAttachment>[];
    final seen = <String>{};
    void add(String target, bool isImage, [String? name]) {
      if (target.isEmpty || !seen.add(target)) return;
      final uri = target.startsWith('data:') ? null : Uri.tryParse(target);
      final leaf = target.startsWith('data:')
          ? ''
          : (uri?.pathSegments.lastOrNull ??
                target.split(RegExp(r'[/\\]')).last);
      attachments.add(
        UserMessageAttachment(
          name: name?.trim().isNotEmpty == true
              ? name!
              : leaf.isNotEmpty
              ? leaf
              : isImage
              ? 'Image'
              : 'File',
          target: target,
          isImage: isImage,
        ),
      );
    }

    final submitted = message['submitted_attachments'];
    if (submitted is List<UserMessageAttachment>) {
      for (final attachment in submitted) {
        add(attachment.target, attachment.isImage, attachment.name);
      }
    }

    final imageParts = <({String target, String? name})>[];
    Object? withoutImages(Object? value) {
      if (value is List) return value.map(withoutImages).toList();
      if (value is! Map) return value;
      if (!{'image_url', 'input_image', 'image'}.contains(value['type'])) {
        return value;
      }
      final image = value['image_url'];
      final target = image is Map ? image['url'] : image ?? value['url'];
      imageParts.add((
        target: target is String ? target : '',
        name: value['name'] is String ? value['name'] as String : null,
      ));
      return '';
    }

    // Read saved image parts even when the gateway supplies a separate caption.
    final content = withoutImages(message['content'] ?? message['text']);
    final display = withoutImages(message['display_content']);
    var text = answerMessageDisplayText({
      ...message,
      'content': content,
      'display_content': display,
    });
    // Native vision replaces refs with tool-readable path hints. Flattened
    // history retains these hints, matching screenshot/image stand-ins and
    // per-turn injected context (memory recall, pre_llm_call plugin context,
    // gateway/voice notes). When Hermes stamps display_metadata.typed_ask,
    // verify it against the content prefix and image evidence first; otherwise
    // require a complete producer suffix so literal examples remain prose.
    final typedAsk = _typedAskContent(message, text, imageParts.length);
    final native = typedAsk == null
        ? _nativeImageContent(text, imageParts.length)
        : null;
    if (typedAsk != null) {
      text = typedAsk.text;
      if (typedAsk.usedNativeTargets) {
        for (final target in typedAsk.targets) {
          add(target, true);
        }
      } else {
        for (final image in imageParts) {
          add(image.target, true, image.name);
        }
      }
    } else if (native != null) {
      text = native.text;
      for (final target in native.targets) {
        add(target, true);
      }
    } else {
      for (final image in imageParts) {
        add(image.target, true, image.name);
      }
    }
    // Mid-turn steers and inbound media fallbacks prepend producer-owned path
    // notes before the authored prompt (gateway/session_busy_controls.py
    // `steer_media_text`, gateway/run_inbound.py `_prepend_inbound_media_file_notes`).
    final leadingNotes = _extractLeadingMediaNotes(text);
    if (leadingNotes != null) {
      for (final note in leadingNotes.notes) {
        add(note.target, note.isImage, note.name);
      }
      text =
          PreparedComposerMessage.parse(leadingNotes.text)?.displayMessage ??
          leadingNotes.text;
    }
    // Gateway file uploads prepend one reference per line. Only those complete
    // lines become cards; references quoted or discussed in prose stay intact.
    var imageReferences = 0;
    text = text.replaceAllMapped(_referenceLine, (match) {
      var target = match.group(2)!;
      if (target.startsWith('"') ||
          target.startsWith("'") ||
          target.startsWith('`')) {
        target = target.substring(1, target.length - 1);
      }
      add(target, match.group(1) == 'image');
      if (match.group(1) == 'image') imageReferences++;
      return '';
    }).trim();
    // The stock store appends one stand-in per image when flattening a row.
    // Only remove a complete matching suffix backed by explicit image refs.
    final lines = text.split('\n');
    var placeholders = 0;
    while (lines.isNotEmpty && _isImagePlaceholderLine(lines.last)) {
      lines.removeLast();
      placeholders++;
    }
    if (imageReferences > 0 && placeholders == imageReferences) {
      text = lines.join('\n').trimRight();
    }
    return UserMessageContent(text, List.unmodifiable(attachments));
  }
}

const _defaultImageCaption = 'What do you see in this image?';

final _referenceLine = RegExp(
  r'''^[ \t]*@(file|image):("[^"\n]+"|'[^'\n]+'|`[^`\n]+`|\S+)[ \t]*\r?$''',
  multiLine: true,
);

final _referencePrefix = RegExp(
  r'''^@(?:file|image):("[^"\n]+"|'[^'\n]+'|`[^`\n]+`|\S+)$''',
);

bool _isImagePlaceholderLine(String line) =>
    line == '[screenshot]' ||
    line == '[screenshot detail=low]' ||
    line == '[screenshot detail=high]' ||
    line == '[screenshot detail=auto]' ||
    line == '[image]';

int _countImagePlaceholders(String block) =>
    _imagePlaceholderLine.allMatches(block.replaceAll('\r\n', '\n')).length;

List<String>? _extractNativeTargets(String block) {
  final targets = <String>[];
  for (final line in block.split(RegExp(r'\r?\n'))) {
    String target;
    if (line.startsWith('[Image attached at: ')) {
      target = line.substring('[Image attached at: '.length, line.length - 1);
    } else if (line.startsWith('[Image attached: ')) {
      target = line.substring('[Image attached: '.length, line.length - 1);
    } else {
      return null;
    }
    if (target.trim().isEmpty) return null;
    targets.add(target);
  }
  return targets.isEmpty ? null : targets;
}

String _stripDefaultImageCaption(String caption) =>
    caption == _defaultImageCaption ? '' : caption;

({String text, List<String> targets, bool usedNativeTargets})? _typedAskContent(
  Map<String, dynamic> message,
  String text,
  int imagePartCount,
) {
  final rawAsk = answerMessageDisplayMetadata(message)['typed_ask'];
  if (rawAsk is! String || rawAsk.trim().isEmpty) return null;
  final ask = answerMessageDisplayText({
    'role': 'user',
    'content': rawAsk,
  }).replaceAll('\r\n', '\n');
  if (ask.isEmpty) return null;
  final normalized = text.replaceAll('\r\n', '\n');
  if (!normalized.startsWith(ask)) return null;
  final tail = normalized.substring(ask.length);
  final placeholderMatch = _leadingImagePlaceholders.firstMatch(tail);
  final placeholderBlock = placeholderMatch?.group(1) ?? '';
  final placeholders = placeholderBlock.isEmpty
      ? 0
      : _countImagePlaceholders(placeholderBlock);
  final afterPlaceholders = placeholderMatch == null
      ? tail
      : tail.substring(placeholderMatch.end);
  if (placeholders == 0) {
    if (imagePartCount == 0) return null;
  } else {
    final hasInlineImagePlaceholder = placeholderBlock.contains('\n[image]');
    if (afterPlaceholders.isNotEmpty &&
        !afterPlaceholders.startsWith('\n') &&
        !hasInlineImagePlaceholder) {
      return null;
    }
  }
  final hintsMatch = _trailingNativeHints.firstMatch(ask);
  if (hintsMatch != null) {
    final targets = _extractNativeTargets(hintsMatch.group(1)!);
    if (targets == null) return null;
    if (placeholders != 0 && placeholders != targets.length) return null;
    if (imagePartCount != 0 && imagePartCount != targets.length) return null;
    final caption = _stripDefaultImageCaption(
      ask.substring(0, hintsMatch.start).trimRight(),
    );
    return (text: caption, targets: targets, usedNativeTargets: true);
  }
  return (text: ask, targets: const <String>[], usedNativeTargets: false);
}

({String text, List<String> targets})? _nativeImageContent(
  String text,
  int imagePartCount,
) {
  final matches = _nativeImageBlock.allMatches(text).toList();
  for (final match in matches.reversed) {
    final targets = _extractNativeTargets(match.group(1)!);
    if (targets == null) continue;
    final placeholderBlock = match.group(2)!;
    final placeholders = _countImagePlaceholders(placeholderBlock);
    if (placeholders != 0 && placeholders != targets.length) continue;
    if (imagePartCount != 0 && imagePartCount != targets.length) continue;
    if (placeholders == 0 && imagePartCount == 0) continue;
    final remainder = text.substring(match.end);
    final allowAdjacentContext =
        placeholders == 0 ||
        placeholderBlock.replaceAll('\r\n', '\n').contains('\n[image]');
    if (!_isValidNativeImageRemainder(
      remainder,
      allowAdjacentContext: allowAdjacentContext,
    )) {
      continue;
    }
    final caption = _stripDefaultImageCaption(
      text.substring(0, match.start).trimRight(),
    );
    return (text: caption, targets: targets);
  }
  return null;
}

bool _isValidNativeImageRemainder(
  String remainder, {
  required bool allowAdjacentContext,
}) {
  if (remainder.trim().isEmpty) return true;
  final openMatch =
      (allowAdjacentContext
              ? _optionalNewlineMemoryOpen
              : _requiredNewlineMemoryOpen)
          .firstMatch(remainder);
  if (openMatch == null) return false;
  final closeIndex = remainder.indexOf('</memory-context>', openMatch.end);
  if (closeIndex < 0) return false;
  final inside = remainder.substring(openMatch.end, closeIndex);
  final afterClose = remainder.substring(
    closeIndex + '</memory-context>'.length,
  );
  if (afterClose.trim().isEmpty) return true;
  // compose_multimodal_context_part joins Hermes's fenced memory block and any
  // pre_llm_call plugin context with a blank line.
  return _memoryContextSystemNote.hasMatch(inside) &&
      _blankLinePrefix.hasMatch(afterClose);
}

final _imagePlaceholderLine = RegExp(
  r'\n\[(?:screenshot(?: detail=(?:low|high|auto))?|image)\]',
);

final _leadingImagePlaceholders = RegExp(
  r'^((?:\n\[(?:screenshot(?: detail=(?:low|high|auto))?|image)\])+)',
);

final _trailingNativeHints = RegExp(
  r'(?:^|\n\n)'
  r'(\[Image attached(?: at)?: [^\n\]]+\](?:\n\[Image attached(?: at)?: [^\n\]]+\])*)$',
);

final _nativeImageBlock = RegExp(
  r'(?:^|\r?\n\r?\n)'
  r'(\[Image attached(?: at)?: [^\r\n\]]+\](?:\r?\n\[Image attached(?: at)?: [^\r\n\]]+\])*)'
  r'((?:\r?\n\[(?:screenshot(?: detail=(?:low|high|auto))?|image)\])*)',
);

final _requiredNewlineMemoryOpen = RegExp(r'^\r?\n<memory-context>');
final _optionalNewlineMemoryOpen = RegExp(r'^(?:\r?\n)?<memory-context>');
final _memoryContextSystemNote = RegExp(
  r'^\r?\n\[System note:\s*The following is recalled memory context,\s*NOT new user input\.',
);
final _blankLinePrefix = RegExp(r'^\r?\n\r?\n');

typedef _LeadingMediaNote = ({String target, bool isImage, String? name});

const _steerImageNotePrefix =
    '[The user attached an image with this message. It is saved at: ';
const _steerImageNoteMiddle =
    '. Its content is not inlined here: look at it yourself with '
    'vision_analyze using image_url: ';
const _steerImageNoteSuffix = ' instead of asking the user to describe it.]';

const _inboundMediaNoteMiddle = "'. It is saved at: ";
const _inboundMediaNoteSpecs = [
  (
    prefix: "[The user sent an audio file attachment: '",
    suffix:
        ". Its content is not inlined here. If the user's request involves "
        'what the audio contains, transcribe or process it yourself — for '
        'example by passing the path to a transcription or media tool — '
        'instead of asking the user to describe it. Only ask what to do '
        'with it if their intent is genuinely unclear.]',
  ),
  (
    prefix: "[The user sent a video attachment: '",
    suffix:
        ". Its content is not inlined here. If the user's request involves "
        'what the video contains, inspect or process it yourself — for '
        'example by passing the path to a video analysis or media tool — '
        'instead of asking the user to describe it. Only ask what to do '
        'with it if their intent is genuinely unclear.]',
  ),
];

final _paragraphBreak = RegExp(r'\r?\n\r?\n');

_LeadingMediaNote? _parseLeadingMediaNote(String block) {
  if (block.contains('\n') || block.contains('\r')) return null;
  if (block.startsWith(_steerImageNotePrefix) &&
      block.endsWith(_steerImageNoteSuffix)) {
    final inner = block.substring(
      _steerImageNotePrefix.length,
      block.length - _steerImageNoteSuffix.length,
    );
    final remainder = inner.length - _steerImageNoteMiddle.length;
    if (remainder <= 0 || remainder.isOdd) return null;
    final pathLength = remainder ~/ 2;
    if (!inner.startsWith(_steerImageNoteMiddle, pathLength)) return null;
    final firstPath = inner.substring(0, pathLength);
    final secondPath = inner.substring(
      pathLength + _steerImageNoteMiddle.length,
    );
    if (firstPath != secondPath || firstPath.trim().isEmpty) return null;
    return (target: firstPath, isImage: true, name: null);
  }
  for (final spec in _inboundMediaNoteSpecs) {
    if (!block.startsWith(spec.prefix) || !block.endsWith(spec.suffix)) {
      continue;
    }
    final inner = block.substring(
      spec.prefix.length,
      block.length - spec.suffix.length,
    );
    final split = inner.indexOf(_inboundMediaNoteMiddle);
    if (split <= 0) return null;
    final name = inner.substring(0, split);
    final path = inner.substring(split + _inboundMediaNoteMiddle.length);
    if (name.trim().isEmpty || path.trim().isEmpty) return null;
    return (target: path, isImage: false, name: name);
  }
  return null;
}

({String text, List<_LeadingMediaNote> notes})? _extractLeadingMediaNotes(
  String text,
) {
  if (!text.startsWith('[The user ')) return null;
  final notes = <_LeadingMediaNote>[];
  var cursor = 0;
  while (cursor < text.length) {
    final separator = _paragraphBreak.firstMatch(text.substring(cursor));
    final blockEnd = separator == null ? text.length : cursor + separator.start;
    final note = _parseLeadingMediaNote(text.substring(cursor, blockEnd));
    if (note == null) break;
    notes.add(note);
    cursor = separator == null ? text.length : cursor + separator.end;
  }
  if (notes.isEmpty) return null;
  return (text: text.substring(cursor), notes: notes);
}

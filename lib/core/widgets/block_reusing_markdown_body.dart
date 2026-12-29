import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;

import '../models/deliverable_reference.dart';
import '../services/completion_diagnostics.dart';
import '../services/web_preview.dart';
import '../theme/wing_theme.dart';
import 'adaptive_markdown_table.dart';
import 'bot_mention_scope.dart';
import 'retained_markdown_paragraph.dart';
import 'selection_viewport.dart';
import 'studio_error.dart' show dismissTransientError, showTransientError;

/// Retains unchanged top-level prose blocks while a message grows.
///
/// Every update still parses the complete Markdown document, so a late link
/// reference or a new setext/table/list line can change an earlier block. Only
/// blocks with an identical resolved AST keep their widgets and recognizers.
class BlockReusingMarkdownBody extends MarkdownBody {
  const BlockReusingMarkdownBody({
    super.key,
    required super.data,
    super.selectable,
    super.styleSheet,
    super.styleSheetTheme,
    super.syntaxHighlighter,
    super.onSelectionChanged,
    super.onTapLink,
    super.onTapText,
    super.imageDirectory,
    super.blockSyntaxes,
    super.inlineSyntaxes,
    super.extensionSet,
    super.sizedImageBuilder,
    super.checkboxBuilder,
    super.bulletBuilder,
    super.builders,
    super.paddingBuilders,
    super.listItemCrossAxisAlignment,
    super.shrinkWrap,
    super.fitContent,
    super.softLineBreak,
    this.parsedNodes,
    this.onWebLinkMenu,
  });

  /// Background preparation supplies resolved nodes; widget work stays here.
  final List<md.Node>? parsedNodes;
  final void Function(Uri uri, Offset position, VoidCallback selectText)?
  onWebLinkMenu;

  @override
  State<MarkdownWidget> createState() => _BlockReusingMarkdownBodyState();
}

class _BlockReusingMarkdownBodyState extends State<MarkdownWidget> {
  List<_RenderedBlock> _blocks = [];
  Widget? _content;
  bool _refreshBlocks = true;
  Object? _renderingInputs;
  Map<String, String>? _mentionNames;

  @override
  void initState() {
    super.initState();
    if (CompletionDiagnostics.enabled) {
      CompletionDiagnostics.event('markdown.blocks.init');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inputs = (
      Theme.of(context),
      CupertinoTheme.of(context),
      MediaQuery.sizeOf(context),
      MediaQuery.textScalerOf(context),
      Directionality.of(context),
    );
    final names = BotMentionScope.of(context)?.names;
    // Reparenting a completed answer rechecks dependencies. Keep its rendered
    // blocks when the actual environment is unchanged.
    if (_renderingInputs == inputs && mapEquals(_mentionNames, names)) return;
    _renderingInputs = inputs;
    _mentionNames = names;
    if (CompletionDiagnostics.enabled) {
      CompletionDiagnostics.event('markdown.blocks.dependencies');
    }
    // Match the stock renderer's theme/text-scale dependencies. Viewport width
    // also matters for the message's inline attachment and image builders.
    _content = null;
    _refreshBlocks = true;
  }

  @override
  void didUpdateWidget(covariant MarkdownWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final body = widget as BlockReusingMarkdownBody;
    final oldBody = oldWidget as BlockReusingMarkdownBody;
    if (widget.data != oldWidget.data ||
        body.parsedNodes != oldBody.parsedNodes) {
      _content = null;
      if (CompletionDiagnostics.enabled) {
        CompletionDiagnostics.event('markdown.blocks.invalidate');
      }
    }
    if (widget.selectable != oldWidget.selectable ||
        widget.styleSheet != oldWidget.styleSheet ||
        widget.styleSheetTheme != oldWidget.styleSheetTheme ||
        widget.syntaxHighlighter != oldWidget.syntaxHighlighter ||
        widget.onSelectionChanged != oldWidget.onSelectionChanged ||
        widget.onTapText != oldWidget.onTapText ||
        widget.imageDirectory != oldWidget.imageDirectory ||
        widget.blockSyntaxes != oldWidget.blockSyntaxes ||
        widget.inlineSyntaxes != oldWidget.inlineSyntaxes ||
        widget.extensionSet != oldWidget.extensionSet ||
        widget.sizedImageBuilder != oldWidget.sizedImageBuilder ||
        widget.checkboxBuilder != oldWidget.checkboxBuilder ||
        widget.bulletBuilder != oldWidget.bulletBuilder ||
        widget.builders != oldWidget.builders ||
        widget.paddingBuilders != oldWidget.paddingBuilders ||
        widget.listItemCrossAxisAlignment !=
            oldWidget.listItemCrossAxisAlignment ||
        widget.fitContent != oldWidget.fitContent ||
        widget.softLineBreak != oldWidget.softLineBreak ||
        body.shrinkWrap != oldBody.shrinkWrap ||
        (body.onWebLinkMenu == null) != (oldBody.onWebLinkMenu == null) ||
        (widget.onTapLink == null) != (oldWidget.onTapLink == null)) {
      _content = null;
      _refreshBlocks = true;
    }
  }

  @override
  void dispose() {
    if (CompletionDiagnostics.enabled) {
      CompletionDiagnostics.event(
        'markdown.blocks.dispose',
        values: {'blocks': _blocks.length},
      );
    }
    for (final block in _blocks) {
      block.delegate.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_content != null) {
      if (CompletionDiagnostics.enabled) {
        CompletionDiagnostics.event('markdown.blocks.cached');
      }
      return _content!;
    }
    final buildStart = CompletionDiagnostics.enabled
        ? CompletionDiagnostics.start()
        : 0;
    final cupertino =
        widget.styleSheetTheme == MarkdownStyleSheetBaseTheme.cupertino ||
        (widget.styleSheetTheme == MarkdownStyleSheetBaseTheme.platform &&
            (Theme.of(context).platform == TargetPlatform.iOS ||
                Theme.of(context).platform == TargetPlatform.macOS));
    final fallback = cupertino
        ? MarkdownStyleSheet.fromCupertinoTheme(CupertinoTheme.of(context))
        : MarkdownStyleSheet.fromTheme(Theme.of(context));
    final style = fallback
        .copyWith(textScaler: MediaQuery.textScalerOf(context))
        .merge(widget.styleSheet);
    final parsed =
        (widget as BlockReusingMarkdownBody).parsedNodes ??
        md.Document(
          blockSyntaxes: widget.blockSyntaxes,
          inlineSyntaxes: widget.inlineSyntaxes,
          extensionSet: widget.extensionSet ?? md.ExtensionSet.gitHubFlavored,
          encodeHtml: false,
        ).parseLines(const LineSplitter().convert(widget.data));
    final nodes = BotMentionScope.of(context)?.prose(parsed) ?? parsed;
    final next = <_RenderedBlock>[];
    // Heading padding builders mutate the AST and manage document scroll keys.
    // Keep their existing full-render behavior until their anchors are assigned
    // independently of renderer traversal.
    final refresh = _refreshBlocks || widget.paddingBuilders.isNotEmpty;
    var signatureUs = 0;
    var constructionUs = 0;
    var builderUs = 0;
    var reused = 0;
    var rendered = 0;
    for (var index = 0; index < nodes.length; index++) {
      final node = nodes[index];
      final signatureStart = CompletionDiagnostics.enabled
          ? CompletionDiagnostics.start()
          : 0;
      final signature = jsonEncode(_astValue(node));
      if (CompletionDiagnostics.enabled) {
        signatureUs += CompletionDiagnostics.start() - signatureStart;
      }
      final previous = index < _blocks.length ? _blocks[index] : null;
      if (!refresh && previous?.signature == signature) {
        next.add(previous!);
        if (CompletionDiagnostics.enabled) reused++;
        continue;
      }
      previous?.delegate.dispose();
      final delegate = _BlockDelegate(this);
      final constructionStart = CompletionDiagnostics.enabled
          ? CompletionDiagnostics.start()
          : 0;
      final builder = MarkdownBuilder(
        delegate: delegate,
        selectable: widget.selectable,
        styleSheet: style,
        imageDirectory: widget.imageDirectory,
        sizedImageBuilder: widget.sizedImageBuilder,
        checkboxBuilder: widget.checkboxBuilder,
        bulletBuilder: widget.bulletBuilder,
        builders: {
          ...widget.builders,
          _adaptiveTableTag: _AdaptiveTableBuilder((cell, heading) {
            final align = switch (cell.attributes['align']) {
              'right' => WrapAlignment.end,
              'center' => WrapAlignment.center,
              _ => WrapAlignment.start,
            };
            return BlockReusingMarkdownBody(
              data: '',
              parsedNodes: [md.Element('p', cell.children ?? [])],
              selectable: widget.selectable,
              styleSheet: style.copyWith(
                p: heading
                    ? style.p?.copyWith(fontWeight: FontWeight.w600)
                    : style.p,
                textAlign: align,
              ),
              onTapLink: widget.onTapLink,
              onWebLinkMenu: (widget as BlockReusingMarkdownBody).onWebLinkMenu,
              onSelectionChanged: widget.onSelectionChanged,
              onTapText: widget.onTapText,
              sizedImageBuilder: widget.sizedImageBuilder,
              builders: widget.builders,
              fitContent: false,
            );
          }),
        },
        paddingBuilders: widget.paddingBuilders,
        fitContent: widget.fitContent,
        listItemCrossAxisAlignment: widget.listItemCrossAxisAlignment,
        onSelectionChanged: widget.onSelectionChanged,
        onTapText: widget.onTapText,
        softLineBreak: widget.softLineBreak,
      );
      if (CompletionDiagnostics.enabled) {
        constructionUs += CompletionDiagnostics.start() - constructionStart;
      }
      final builderStart = CompletionDiagnostics.enabled
          ? CompletionDiagnostics.start()
          : 0;
      final built = builder.build([_adaptTables(node)]);
      final isRetainedText =
          widget.selectable &&
          node is md.Element &&
          _retainedTextTags.contains(node.tag) &&
          !_hasCustomTextBlock(node, widget.builders);
      final blockquoteCopyText = isRetainedText && node.tag == 'blockquote'
          ? markdownBlockquoteCopyText(node)
          : '';
      final children = isRetainedText
          ? [
              for (final (position, child) in retainMarkdownText(built).indexed)
                // A grammar change (for example prose becoming a heading)
                // starts a new control lifetime even if both use a Column.
                KeyedSubtree(
                  key: ValueKey((index, node.tag, position)),
                  // Opaque nested blocks (such as stock code fences) still
                  // need the enclosing selection boundary. Retained inline
                  // controls own their nested boundaries independently.
                  child: node.tag == 'blockquote' && position == 0
                      ? _MarkdownBlockquote(
                          copyText: blockquoteCopyText,
                          child: viewportSelection(child),
                        )
                      : viewportSelection(child),
                ),
            ]
          : [for (final child in built) viewportSelection(child)];
      if (CompletionDiagnostics.enabled) {
        builderUs += CompletionDiagnostics.start() - builderStart;
        rendered++;
      }
      next.add(_RenderedBlock(signature, children, delegate));
    }
    for (var index = next.length; index < _blocks.length; index++) {
      _blocks[index].delegate.dispose();
    }
    _blocks = next;
    _refreshBlocks = false;
    final children = <Widget>[];
    for (final block in _blocks) {
      if (block.children.isEmpty) continue;
      if (children.isNotEmpty) {
        children.add(SizedBox(height: style.blockSpacing));
      }
      children.addAll(block.children);
    }
    // Keep this parent even with a single block: adding a second block must
    // retain the first block's mounted selectable text and attachment state.
    final result = _content = Column(
      mainAxisSize: (widget as MarkdownBody).shrinkWrap
          ? MainAxisSize.min
          : MainAxisSize.max,
      crossAxisAlignment: widget.fitContent
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.stretch,
      children: children,
    );
    if (CompletionDiagnostics.enabled) {
      CompletionDiagnostics.finish(
        'markdown.blocks.build',
        buildStart,
        values: {
          'blocks': nodes.length,
          'rendered': rendered,
          'reused': reused,
          'signatureUs': signatureUs,
          'builderConstructionUs': constructionUs,
          'builderBuildUs': builderUs,
          'suppliedAst':
              (widget as BlockReusingMarkdownBody).parsedNodes != null ? 1 : 0,
          'refresh': refresh ? 1 : 0,
        },
      );
    }
    return result;
  }
}

Object _astValue(md.Node node) {
  if (node is md.Text) return ['text', node.text];
  final element = node as md.Element;
  final keys = element.attributes.keys.toList()..sort();
  return [
    element.tag,
    {for (final key in keys) key: element.attributes[key]},
    element.children?.map(_astValue).toList(),
  ];
}

class _RenderedBlock {
  _RenderedBlock(this.signature, this.children, this.delegate);
  final String signature;
  final List<Widget> children;
  final _BlockDelegate delegate;
}

class _BlockDelegate implements MarkdownBuilderDelegate {
  _BlockDelegate(this.owner);
  final _BlockReusingMarkdownBodyState owner;
  final _recognizers = <GestureRecognizer>[];

  @override
  BuildContext get context => owner.context;

  @override
  GestureRecognizer createLink(String text, String? href, String title) {
    final body = owner.widget as BlockReusingMarkdownBody;
    final uri = body.selectable && body.onWebLinkMenu != null && href != null
        ? externalWebLink(href)
        : null;
    final recognizer = uri == null
        ? TapGestureRecognizer()
        : _WebLinkRecognizer();
    recognizer.onTap = () => owner.widget.onTapLink?.call(text, href, title);
    if (recognizer is _WebLinkRecognizer) {
      recognizer.onMenu = (position) =>
          _showLinkMenu(uri!, position, recognizer);
    }
    _recognizers.add(recognizer);
    return recognizer;
  }

  void _showLinkMenu(Uri uri, Offset position, _WebLinkRecognizer recognizer) {
    final callback = (owner.widget as BlockReusingMarkdownBody).onWebLinkMenu;
    if (callback == null) return;
    // Resolve the native control at the actual hit. A link can wrap, appear in
    // a table, or share its label with a different link in the same message.
    final hit = HitTestResult();
    RendererBinding.instance.hitTestInView(
      hit,
      position,
      View.of(owner.context).viewId,
    );
    final render = hit.path
        .map((entry) => entry.target)
        .whereType<RenderEditable>()
        .firstOrNull;
    if (render == null) return;
    EditableTextState? editable;
    void findEditable(Element element) {
      if (element case StatefulElement(state: final EditableTextState state)) {
        if (identical(state.renderEditable, render)) editable = state;
      } else if (editable == null) {
        element.visitChildren(findEditable);
      }
    }

    owner.context.visitChildElements(findEditable);
    final target = editable;
    if (target == null) return;

    int? start;
    var end = 0;
    var offset = 0;
    render.text?.visitChildren((span) {
      final text = span as TextSpan;
      final next = offset + text.text!.length;
      if (identical(text.recognizer, recognizer)) {
        start ??= offset;
        end = next;
      } else if (start != null) {
        return false;
      }
      offset = next;
      return true;
    });
    final begin = start;
    if (begin == null) return;
    final label = target.textEditingValue.text.substring(begin, end);
    callback(uri, position, () {
      if (!target.mounted) return;
      final value = target.textEditingValue;
      if (end > value.text.length ||
          value.text.substring(begin, end) != label) {
        return;
      }
      target.userUpdateTextEditingValue(
        value.copyWith(
          selection: TextSelection(baseOffset: begin, extentOffset: end),
        ),
        SelectionChangedCause.longPress,
      );
      target.showToolbar();
    });
  }

  @override
  TextSpan formatText(MarkdownStyleSheet styleSheet, String code) {
    code = code.replaceAll(RegExp(r'\n$'), '');
    return owner.widget.syntaxHighlighter?.format(code) ??
        TextSpan(style: styleSheet.code, text: code);
  }

  void dispose() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }
}

// Flutter Markdown expects a TapGestureRecognizer for links. Feed a native
// long-press recognizer the same span hit so it can compete with scrolling and
// ordinary text selection without enlarging or replacing the link's hit area.
class _WebLinkRecognizer extends TapGestureRecognizer {
  _WebLinkRecognizer() {
    onSecondaryTapUp = (details) => onMenu(details.globalPosition);
    _hold.onLongPressStart = (details) => onMenu(details.globalPosition);
  }

  final _hold = LongPressGestureRecognizer(
    supportedDevices: const {
      PointerDeviceKind.touch,
      PointerDeviceKind.stylus,
      PointerDeviceKind.invertedStylus,
    },
  );
  late final ValueChanged<Offset> onMenu;

  @override
  void addPointer(PointerDownEvent event) {
    _hold.addPointer(event);
    super.addPointer(event);
  }

  @override
  void dispose() {
    _hold.dispose();
    super.dispose();
  }
}

const _adaptiveTableTag = 'wing-adaptive-table';

// Adapt a copy at the renderer boundary; worker snapshots and signatures retain
// their original table semantics. Nested tables in lists/quotes use the same UI.
md.Node _adaptTables(md.Node node) {
  if (node is! md.Element) return node;
  if (node.tag == 'table') return _TableElement(node);
  return md.Element(node.tag, node.children?.map(_adaptTables).toList())
    ..attributes.addAll(node.attributes);
}

class _TableElement extends md.Element {
  _TableElement(this.table) : super(_adaptiveTableTag, []);
  final md.Element table;
}

class _AdaptiveTableBuilder extends MarkdownElementBuilder {
  _AdaptiveTableBuilder(this.cellBuilder);
  final Widget Function(md.Element, bool) cellBuilder;

  @override
  bool isBlockElement() => true;

  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => AdaptiveMarkdownTable(
    table: (element as _TableElement).table,
    cellBuilder: cellBuilder,
  );
}

// Only these stock blocks use the layout containers understood by the retained
// text adapter. A custom block anywhere inside keeps its own control lifetime.
const _retainedTextTags = {
  'p',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'ul',
  'ol',
  'li',
  'blockquote',
};

bool _hasCustomTextBlock(
  md.Node node,
  Map<String, MarkdownElementBuilder> builders,
) =>
    node is md.Element &&
    ((builders[node.tag]?.isBlockElement() ?? false) ||
        (_retainedTextTags.contains(node.tag) &&
            builders.containsKey(node.tag)) ||
        (node.children?.any((child) => _hasCustomTextBlock(child, builders)) ??
            false));

/// Extracts clean plain text from a parsed Markdown blockquote element.
///
/// Paragraphs and blocks are separated by blank lines, list items retain plain
/// markers, and inline formatting resolves to visible text without `>` markers.
String markdownBlockquoteCopyText(md.Element blockquote) =>
    _extractQuoteBlocks(blockquote.children ?? const [], listDepth: 0)
        .join('\n\n');

const _quoteBlockTags = {
  'p',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'ul',
  'ol',
  'blockquote',
  'pre',
  'table',
  'hr',
};

List<String> _extractQuoteBlocks(
  List<md.Node> nodes, {
  required int listDepth,
}) {
  final blocks = <String>[];
  final inlineRun = <md.Node>[];

  void flushInline() {
    if (inlineRun.isEmpty) return;
    final text = _extractQuoteInline(inlineRun).trim();
    inlineRun.clear();
    if (text.isNotEmpty) blocks.add(text);
  }

  for (final node in nodes) {
    if (node is md.Element && _quoteBlockTags.contains(node.tag)) {
      flushInline();
      switch (node.tag) {
        case 'blockquote':
          blocks.addAll(
            _extractQuoteBlocks(
              node.children ?? const [],
              listDepth: listDepth,
            ),
          );
        case 'ul' || 'ol':
          final list = _extractQuoteList(node, listDepth: listDepth);
          if (list.isNotEmpty) blocks.add(list);
        case 'pre':
          final code = _extractQuotePre(node);
          if (code.isNotEmpty) blocks.add(code);
        case 'table':
          final table = _extractQuoteTable(node);
          if (table.isNotEmpty) blocks.add(table);
        case 'hr':
          blocks.add('---');
        default:
          final text = _extractQuoteInline(node.children ?? const []).trim();
          if (text.isNotEmpty) blocks.add(text);
      }
    } else {
      inlineRun.add(node);
    }
  }
  flushInline();
  return blocks;
}

String _extractQuoteList(md.Element list, {required int listDepth}) {
  final ordered = list.tag == 'ol';
  var index = ordered ? (int.tryParse(list.attributes['start'] ?? '') ?? 1) : 1;
  final indent = '  ' * listDepth;
  final lines = <String>[];

  for (final item in list.children ?? const <md.Node>[]) {
    if (item is! md.Element || item.tag != 'li') continue;
    final marker = ordered ? '${index++}. ' : '- ';
    final itemChildren = item.children ?? const <md.Node>[];
    final inlineRun = <md.Node>[];
    var wroteMarker = false;

    void emitText(String text) {
      if (text.isEmpty) return;
      if (!wroteMarker) {
        lines.add('$indent$marker$text');
        wroteMarker = true;
      } else {
        lines.add('$indent  $text');
      }
    }

    void flushInline() {
      if (inlineRun.isEmpty) return;
      final text = _extractQuoteInline(inlineRun).trim();
      inlineRun.clear();
      emitText(text);
    }

    for (final child in itemChildren) {
      if (child is md.Element && _quoteBlockTags.contains(child.tag)) {
        flushInline();
        switch (child.tag) {
          case 'ul' || 'ol':
            final nested = _extractQuoteList(child, listDepth: listDepth + 1);
            if (nested.isNotEmpty) {
              if (!wroteMarker) {
                lines.add('$indent${marker.trimRight()}');
                wroteMarker = true;
              }
              lines.add(nested);
            }
          case 'blockquote':
            for (final block in _extractQuoteBlocks(
              child.children ?? const [],
              listDepth: listDepth + 1,
            )) {
              emitText(block);
            }
          case 'pre':
            emitText(_extractQuotePre(child));
          case 'table':
            emitText(_extractQuoteTable(child));
          case 'hr':
            emitText('---');
          default:
            emitText(_extractQuoteInline(child.children ?? const []).trim());
        }
      } else {
        inlineRun.add(child);
      }
    }
    flushInline();
  }
  return lines.join('\n');
}

String _extractQuotePre(md.Element pre) =>
    pre.textContent.replaceFirst(RegExp(r'\n$'), '');

String _extractQuoteTable(md.Element table) {
  final rows = <String>[];
  void collect(md.Element element) {
    for (final child in element.children ?? const <md.Node>[]) {
      if (child is! md.Element) continue;
      if (child.tag == 'tr') {
        final cells = [
          for (final cell in child.children ?? const <md.Node>[])
            if (cell is md.Element && (cell.tag == 'th' || cell.tag == 'td'))
              _extractQuoteInline(cell.children ?? const []).trim(),
        ];
        if (cells.any((cell) => cell.isNotEmpty)) {
          rows.add(cells.join('\t'));
        }
      } else {
        collect(child);
      }
    }
  }

  collect(table);
  return rows.join('\n');
}

String _extractQuoteInline(List<md.Node> nodes) {
  final buffer = StringBuffer();
  for (final node in nodes) {
    if (node is md.Text) {
      buffer.write(node.text);
      continue;
    }
    if (node is! md.Element) continue;
    switch (node.tag) {
      case 'br':
        buffer.write('\n');
      case 'img':
        buffer.write(node.attributes['alt'] ?? '');
      case deliverableElementTag:
        buffer.write(node.attributes['name'] ?? '');
      case 'wing-heading-anchor':
        break;
      case 'input':
        if (node.attributes['type'] == 'checkbox') {
          final checked =
              node.attributes.containsKey('checked') &&
              node.attributes['checked'] != 'false';
          buffer.write(checked ? '[x] ' : '[ ] ');
        }
      default:
        buffer.write(_extractQuoteInline(node.children ?? const []));
    }
  }
  return buffer.toString();
}

/// Composes a Markdown blockquote with an icon-only copy action.
class _MarkdownBlockquote extends StatelessWidget {
  const _MarkdownBlockquote({required this.copyText, required this.child});

  final String copyText;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final hasCopy = copyText.isNotEmpty;
        if (!constraints.hasBoundedWidth) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              child,
              if (hasCopy) _QuoteCopyButton(text: copyText, stacked: false),
            ],
          );
        }
        final enlarged = MediaQuery.textScalerOf(context).scale(14) > 22;
        final stacked = hasCopy && (enlarged || constraints.maxWidth < 260);
        if (stacked) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              child,
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: _QuoteCopyButton(text: copyText, stacked: true),
              ),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: child),
            if (hasCopy) _QuoteCopyButton(text: copyText, stacked: false),
          ],
        );
      },
    );
  }
}

class _QuoteCopyButton extends StatefulWidget {
  const _QuoteCopyButton({required this.text, required this.stacked});

  final String text;
  final bool stacked;

  @override
  State<_QuoteCopyButton> createState() => _QuoteCopyButtonState();
}

class _QuoteCopyButtonState extends State<_QuoteCopyButton> {
  final _errorKey = Object();
  bool _busy = false;
  bool _copied = false;
  Timer? _reset;

  @override
  void didUpdateWidget(covariant _QuoteCopyButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _reset?.cancel();
      _copied = false;
    }
  }

  Future<void> _copy() async {
    if (_busy) return;
    final text = widget.text;
    dismissTransientError(context, errorKey: _errorKey);
    _reset?.cancel();
    setState(() {
      _busy = true;
      _copied = false;
    });
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      final unchanged = widget.text == text;
      setState(() {
        _busy = false;
        _copied = unchanged;
      });
      if (unchanged) {
        _reset = Timer(const Duration(seconds: 2), () {
          if (mounted) setState(() => _copied = false);
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      showTransientError(
        context,
        'Could not copy quote. Try again.',
        errorKey: _errorKey,
        icon: Icons.copy_outlined,
      );
    }
  }

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final size = widget.stacked ? const Size(48, 48) : const Size(44, 48);
    return StudioButtonPress(
      child: IconButton(
        tooltip: 'Copy quote',
        constraints: BoxConstraints.tight(size),
        style: IconButton.styleFrom(
          minimumSize: size,
          maximumSize: size,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.standard,
          foregroundColor: _copied ? colors.primary : colors.onSurfaceVariant,
        ),
        onPressed: _busy ? null : _copy,
        icon: _busy
            ? SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 1.5,
                  value: MediaQuery.disableAnimationsOf(context) ? .75 : null,
                  semanticsLabel: 'Copying quote',
                ),
              )
            : Icon(_copied ? Icons.check : Icons.copy_outlined, size: 17),
      ),
    );
  }
}

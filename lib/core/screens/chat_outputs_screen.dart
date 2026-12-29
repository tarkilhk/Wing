import '../widgets/studio_form_actions.dart';
import '../widgets/selection_viewport.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import '../widgets/wing_app_bar.dart';
import '../widgets/studio_error.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/chat_output.dart';
import '../models/app_preferences.dart';
import '../services/chat_outputs_session.dart';
import '../services/file_open_error_message.dart';
import '../services/remote_files_client.dart' show RemoteFileDownload;
import '../widgets/chat_image_preview.dart';
import '../widgets/read_recovery.dart';
import '../widgets/resource_filename.dart';
import '../theme/wing_theme.dart';
import '../widgets/markdown_code_block.dart';
import '../widgets/markdown_message_content.dart';
import '../widgets/web_output_preview.dart';
import '../widgets/web_link_scope.dart';
import '../widgets/source_code_text.dart';
import 'administration/admin_widgets.dart'
    show adminConfirmAction, AdminActionResult, AdminNotice;
import 'pdf_preview_screen.dart';
import 'html_preview_screen.dart';

enum _FileAction { share, save, open, play }

/// Formats a byte count using B / KB / MB units with one decimal place for
/// kilobytes and megabytes.
String formatByteSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// Presents a file open/save failure as either a transient error or a retryable
/// dialog depending on whether [onRetry] is provided.
void showFileActionError(
  BuildContext context,
  Object error, {
  VoidCallback? onRetry,
  bool saving = false,
}) {
  if (!context.mounted) return;
  final message = saving
      ? fileSaveErrorMessage(error)
      : fileOpenErrorMessage(error);
  if (onRetry == null) {
    showStudioError(context, message);
    return;
  }
  unawaited(
    showDialog<void>(
      context: context,
      builder: (dialogContext) => StudioDialog(
        content: StudioError(message),
        actions: [
          const StudioButtonPress(child: CloseButton()),
          StudioButtonPress(
            child: IconButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                onRetry();
              },
              tooltip: 'Retry',
              icon: const Icon(Icons.refresh),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Runs a guarded screen-level file action with optional retry on transient
/// file-open failures.
Future<void> runFileAction({
  required BuildContext context,
  required bool Function() isMounted,
  required bool Function() isWorking,
  required void Function(String? label) setWorkingLabel,
  required Future<void> Function() action,
  required String label,
  bool offerRetry = false,
  bool saving = false,
}) async {
  if (isWorking()) return;
  setWorkingLabel(label);
  try {
    await action();
  } catch (error) {
    if (isMounted() && context.mounted) {
      showFileActionError(
        context,
        error,
        saving: saving,
        onRetry: offerRetry && canRetryFileOpen(error)
            ? () => unawaited(
                runFileAction(
                  context: context,
                  isMounted: isMounted,
                  isWorking: isWorking,
                  setWorkingLabel: setWorkingLabel,
                  action: action,
                  label: label,
                  offerRetry: true,
                  saving: saving,
                ),
              )
            : null,
      );
    }
  } finally {
    if (isMounted()) setWorkingLabel(null);
  }
}

/// Pushes the appropriate viewer route (SVG, image, HTML, PDF, or inline
/// text/markdown/binary preview) for a prepared [OutputPreview].
///
/// External-link previews ([OutputPreviewKind.external]) are handled by each
/// owning screen before calling this helper so owner-specific link routing
/// stays with its screen.
Future<void> pushPreparedOutputPreview(
  BuildContext context, {
  required OutputPreview prepared,
  required ChatOutput target,
  required bool Function() isOwnerMounted,
  required Future<RemoteFileDownload> Function(String? path) download,
  required Future<void> Function(RemoteFileDownload file) share,
  required Future<bool> Function(RemoteFileDownload file) save,
  required Future<bool> Function(RemoteFileDownload file, {String? mimeType})
  open,
  required Future<bool> Function(
    RemoteFileDownload file, {
    required String title,
    String? mimeType,
    required Map<String, int> appearance,
  })
  play,
  required Future<void> Function(String url) onOpenExternalImageUrl,
  required Future<void> Function(ChatOutput linked) onOpenRemoteFile,
  required String shareSvgErrorKey,
  required String copyErrorKey,
  required Key documentSheetKey,
}) async {
  final path = target.path;

  if (prepared.kind == OutputPreviewKind.svg) {
    final imageFile = prepared.file!;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WebOutputPreview(
          source: prepared.svgSource!,
          format: WebOutputFormat.svg,
          title: target.label,
          resourceTarget: path,
          actionLabel: 'Save or share',
          onAction: (anchor) async {
            dismissTransientError(anchor, errorKey: shareSvgErrorKey);
            try {
              await share(imageFile);
            } catch (error) {
              if (anchor.mounted) {
                showTransientError(
                  anchor,
                  fileOpenErrorMessage(error),
                  errorKey: shareSvgErrorKey,
                  icon: Icons.share_outlined,
                );
              }
            }
          },
        ),
      ),
    );
    return;
  }

  if (prepared.kind == OutputPreviewKind.image) {
    final imageFile = prepared.file;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatImagePreview(
          uri: prepared.uri,
          bytes: imageFile?.bytes,
          title: target.label,
          resourceTarget: path,
          actionLabel: imageFile == null ? 'Open in browser' : 'Save or share',
          actionIcon: imageFile == null
              ? Icons.open_in_new
              : Icons.share_outlined,
          onOpenExternal: () async {
            try {
              if (imageFile != null) {
                await share(imageFile);
              } else {
                await onOpenExternalImageUrl(target.url!);
              }
              return null;
            } catch (error) {
              return fileOpenErrorMessage(error);
            }
          },
        ),
      ),
    );
    return;
  }

  if (prepared.kind == OutputPreviewKind.html) {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => HtmlPreviewScreen(
          title: target.label,
          resourceTarget: path,
          download: () => download(path),
          share: share,
        ),
      ),
    );
    return;
  }

  if (prepared.kind == OutputPreviewKind.pdf) {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PdfPreviewScreen(
          title: target.label,
          resourceTarget: path,
          download: () => download(path),
          onOpenInApp: (file) => open(file, mimeType: 'application/pdf'),
          onShare: share,
          onSave: save,
        ),
      ),
    );
    return;
  }

  final preview = prepared.text!;
  final canOpen = prepared.canOpen;
  final canPlay = prepared.canPlay;
  final isMarkdown = prepared.isMarkdown;
  var delivering = false;
  String? deliveryError;
  var showMarkdownSource = false;

  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => StatefulBuilder(
        builder: (previewContext, setPreviewState) {
          Future<void> deliverFile(_FileAction action) async {
            if (!isOwnerMounted() || delivering) return;
            setPreviewState(() {
              delivering = true;
              deliveryError = null;
            });
            try {
              final file = await download(path);
              if (!isOwnerMounted() || !previewContext.mounted) return;
              switch (action) {
                case _FileAction.share:
                  await share(file);
                case _FileAction.save:
                  final saved = await save(file);
                  if (saved && previewContext.mounted) {
                    ScaffoldMessenger.of(previewContext).showSnackBar(
                      const SnackBar(content: Text('File saved')),
                    );
                  }
                case _FileAction.open:
                  final opened = await open(file, mimeType: preview.mimeType);
                  if (!opened && previewContext.mounted) {
                    setPreviewState(
                      () => deliveryError =
                          'No compatible app was found. Use Save or share instead.',
                    );
                  }
                case _FileAction.play:
                  final theme = Theme.of(previewContext);
                  final opened = await play(
                    file,
                    title: target.label,
                    mimeType: preview.mimeType,
                    appearance: {
                      'dark': theme.brightness == Brightness.dark ? 1 : 0,
                      'surface': theme.colorScheme.surface.toARGB32(),
                      'text': theme.colorScheme.onSurface.toARGB32(),
                      'accent': theme.colorScheme.primary.toARGB32(),
                      'onAccent': theme.colorScheme.onPrimary.toARGB32(),
                      'error': theme.colorScheme.error.toARGB32(),
                    },
                  );
                  if (!opened && previewContext.mounted) {
                    setPreviewState(
                      () => deliveryError =
                          'Media playback is unavailable on this device. Try Open in app or Save or share.',
                    );
                  }
              }
            } catch (error) {
              if (previewContext.mounted) {
                setPreviewState(
                  () => deliveryError = switch (action) {
                    _FileAction.play =>
                      'This media could not be played on this device.',
                    _FileAction.save => fileSaveErrorMessage(error),
                    _FileAction.share ||
                    _FileAction.open => fileOpenErrorMessage(error),
                  },
                );
              }
            } finally {
              if (previewContext.mounted) {
                setPreviewState(() => delivering = false);
              }
            }
          }

          final actions = <Widget>[
            if (isMarkdown)
              ResourceViewerAction(
                label: showMarkdownSource
                    ? 'Show formatted content'
                    : 'Show Raw content',
                icon: showMarkdownSource
                    ? Icons.notes_outlined
                    : Icons.code_rounded,
                onPressed: () => setPreviewState(
                  () => showMarkdownSource = !showMarkdownSource,
                ),
              ),
            ResourceViewerAction(
              label: 'Download',
              icon: Icons.download_outlined,
              onPressed: delivering
                  ? null
                  : () => deliverFile(_FileAction.save),
            ),
            if (isMarkdown) ...[
              ResourceViewerAction(
                label: 'Share file',
                icon: Icons.share_outlined,
                onPressed: delivering
                    ? null
                    : () => deliverFile(_FileAction.share),
              ),
              Builder(
                builder: (anchor) => ResourceViewerAction(
                  label: 'Copy content',
                  icon: Icons.copy_outlined,
                  onPressed: () async {
                    dismissTransientError(anchor, errorKey: copyErrorKey);
                    try {
                      await Clipboard.setData(
                        ClipboardData(text: preview.text),
                      );
                    } catch (_) {
                      if (anchor.mounted) {
                        showTransientError(
                          anchor,
                          'Could not copy this text. Try again.',
                          errorKey: copyErrorKey,
                          icon: Icons.copy_outlined,
                        );
                      }
                    }
                  },
                ),
              ),
            ],
          ];

          return Scaffold(
            appBar: ResourceViewerAppBar(
              context: previewContext,
              title: target.label,
              target: preview.path,
              actions: actions,
            ),
            body: StudioPageLoading(
              active: delivering,
              label: 'Preparing file',
              child: ListView(
                padding: const EdgeInsets.all(WingSpacing.sm),
                children: [
                  if (deliveryError case final error?)
                    StudioError(
                      error,
                      icon: Icons.insert_drive_file_outlined,
                    ),
                  if (preview.binary)
                    Text(
                      canOpen
                          ? 'Open this file in a compatible app, or save/share a copy.'
                          : 'Use Save or share to open this file in another app.',
                    )
                  else if (!isMarkdown) ...[
                    if (preview.truncated)
                      const Text(
                        'Preview shortened by Hermes. Save the file to read it all.',
                      ),
                    MarkdownCodeBlock(
                      code: preview.text,
                      language: preview.language,
                    ),
                  ] else
                    DecoratedBox(
                      key: documentSheetKey,
                      decoration: BoxDecoration(
                        color: WingTokens.of(previewContext).raised,
                        borderRadius: WingRadius.card,
                        border: Border.all(
                          color: WingTokens.of(previewContext).border,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(WingSpacing.sm),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (preview.truncated)
                              const Text(
                                'Preview shortened by Hermes. Save the file to read it all.',
                              ),
                            if (!showMarkdownSource)
                              MarkdownMessageContent(
                                data: preview.text,
                                documentPath: preview.path,
                                initialFragment: target.fragment,
                                onOpenRemoteFile: onOpenRemoteFile,
                                loadImage: (imagePath) async =>
                                    (await download(imagePath)).bytes,
                                onDownloadRemoteFile: (linked) async =>
                                    save(await download(linked.path)),
                              )
                            else
                              viewportSelection(
                                SelectableText(
                                  preview.text,
                                  style: WingTokens.of(
                                    previewContext,
                                  ).typography.mono,
                                  selectionWidthStyle: .tight,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  if (canPlay || canOpen || !isMarkdown)
                    Wrap(
                      spacing: WingSpacing.sm,
                      runSpacing: WingSpacing.sm,
                      children: [
                        if (canPlay)
                          ResourceViewerAction(
                            icon: Icons.play_arrow,
                            label: 'Play media',
                            onPressed: delivering
                                ? null
                                : () => deliverFile(_FileAction.play),
                          ),
                        if (canOpen)
                          ResourceViewerAction(
                            icon: Icons.open_in_new,
                            label: 'Open in app',
                            onPressed: delivering
                                ? null
                                : () => deliverFile(_FileAction.open),
                          ),
                        if (!isMarkdown)
                          ResourceViewerAction(
                            icon: Icons.share_outlined,
                            label: 'Save or share',
                            onPressed: delivering
                                ? null
                                : () => deliverFile(_FileAction.share),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}

class ChatOutputsScreen extends StatefulWidget {
  final String chatTitle;
  final ChatOutputsSession Function() createSession;
  final ChatOutput? initialOutput;

  const ChatOutputsScreen({
    super.key,
    required this.chatTitle,
    required this.createSession,
    this.initialOutput,
  });

  @override
  State<ChatOutputsScreen> createState() => _ChatOutputsScreenState();
}

class _ChatOutputsScreenState extends State<ChatOutputsScreen> {
  late final ChatOutputsSession _session;
  ChatOutputsObservation get _observation => _session.observation;
  String? _initialError;
  bool _initialOpening = false;
  String? _workingLabel;
  bool get _working => _workingLabel != null;
  bool _explicitRead = false;

  @override
  void initState() {
    super.initState();
    _session = widget.createSession()..addListener(_changed);
    final initialOutput = widget.initialOutput;
    if (initialOutput == null) {
      _load();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_openInitial(initialOutput));
      });
    }
  }

  Future<void> _openInitial(ChatOutput output) async {
    if (!mounted || _initialOpening) return;
    setState(() {
      _initialOpening = true;
      _initialError = null;
    });
    try {
      await _preview(output);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).maybePop();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _initialError = fileOpenErrorMessage(error);
      });
    } finally {
      if (mounted) setState(() => _initialOpening = false);
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load({bool refresh = false, bool acknowledge = false}) async {
    if (!acknowledge) return _session.load(refresh: refresh);
    if (_working ||
        _observation.retired ||
        _observation.loading ||
        _explicitRead) {
      return;
    }
    setState(() => _explicitRead = true);
    try {
      await _session.load(refresh: refresh);
    } finally {
      if (mounted) setState(() => _explicitRead = false);
    }
  }

  void _showSource(ChatOutput output) {
    if (_working || ModalRoute.isCurrentOf(context) != true) return;
    if (_session.showSource(output)) {
      Navigator.of(context).pop();
    } else {
      showStudioError(
        context,
        'Message unavailable. Reopen Chat items from the chat.',
      );
    }
  }

  @override
  void dispose() {
    _session.removeListener(_changed);
    _session.dispose();
    super.dispose();
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool offerRetry = false,
    String label = 'Opening output',
  }) => runFileAction(
    context: context,
    isMounted: () => mounted,
    isWorking: () => _working,
    setWorkingLabel: (value) => setState(() => _workingLabel = value),
    action: action,
    offerRetry: offerRetry,
    label: label,
  );

  Future<void> _preview(ChatOutput output) async {
    final prepared = await _session.prepare(output);
    if (!mounted) return;
    if (prepared.kind == OutputPreviewKind.external) {
      return _session.openLink(
        output.url!,
        WebLinkScope.destinationOf(context),
      );
    }
    await pushPreparedOutputPreview(
      context,
      prepared: prepared,
      target: output,
      isOwnerMounted: () => mounted,
      download: (path) => _session.download(path!),
      share: _session.share,
      save: _session.save,
      open: _session.open,
      play: _session.play,
      onOpenExternalImageUrl: (url) =>
          _session.openLink(url, WebLinkDestination.externalBrowser),
      onOpenRemoteFile: _preview,
      shareSvgErrorKey: 'share-svg-output',
      copyErrorKey: 'copy-output',
      documentSheetKey: const ValueKey('resource-document-sheet'),
    );
  }

  @override
  Widget build(BuildContext context) => ReadRecovery(
    shouldRetry: () =>
        widget.initialOutput == null &&
        !_working &&
        !_observation.loading &&
        _observation.retryable,
    retry: () => _load(refresh: _observation.retryRefresh),
    child: _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    if (widget.initialOutput != null) {
      return Scaffold(
        appBar: ResourceViewerAppBar(
          context: context,
          title: widget.initialOutput!.label,
          target: widget.initialOutput!.path,
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_initialError == null)
                  const StudioPageLoading.waiting(label: 'Loading outputs')
                else ...[
                  StudioError(_initialError!),
                  const SizedBox(height: 12),
                  StudioButtonPress(
                    child: TextButton(
                      onPressed: _initialOpening
                          ? null
                          : () =>
                                unawaited(_openInitial(widget.initialOutput!)),
                      child: const Text('Try again'),
                    ),
                  ),
                ],
                StudioButtonPress(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: const Text('Back to chat'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final observation = _observation;
    final outputs = observation.outputs;
    final tokens = WingTokens.of(context);
    final enlarged = MediaQuery.textScalerOf(context).scale(12) > 18;
    final error = observation.error;
    final readBlocked = _working || observation.loading || _explicitRead;
    final firstRead = observation.loading && !observation.hasObservation;
    final notice = error == null
        ? null
        : observation.retired
        ? StudioError(error)
        : StudioRetryNotice(
            message: error,
            onRetry: readBlocked
                ? null
                : () => _load(
                    refresh: observation.retryRefresh,
                    acknowledge: true,
                  ),
          );
    return Scaffold(
      appBar: WingAppBar(
        context: context,
        title: DefaultTextStyle.merge(
          style: enlarged ? tokens.typography.section : tokens.typography.title,
          child: const Text(
            'Chat items',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        contextRow: Text(
          widget.chatTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: tokens.typography.label.copyWith(color: tokens.muted),
        ),
        contextHeight: 36,
        shape: Border(bottom: BorderSide(color: tokens.border)),
      ),
      body: StudioPageLoading(
        active: _working || _explicitRead && !observation.retired || firstRead,
        label: _workingLabel ?? 'Loading chat items',
        child: firstRead
            ? const SizedBox.expand()
            : StudioRefresh(
                available: true,
                enabled: !(observation.retired || readBlocked),
                label: 'Loading chat items',
                onRefresh: () => _load(refresh: true, acknowledge: true),
                child: _items(
                  outputs,
                  emptyMessage: outputs.isNotEmpty || notice != null
                      ? null
                      : observation.hasMore
                      ? 'No items in the loaded messages.'
                      : 'No images, files, or links in this chat.',
                  footer:
                      notice ??
                      (observation.hasObservation && observation.hasMore
                          ? Center(
                              child: ResourceViewerAction(
                                label: 'Load older items',
                                icon: Icons.history,
                                onPressed: readBlocked
                                    ? null
                                    : () => _load(acknowledge: true),
                              ),
                            )
                          : null),
                ),
              ),
      ),
    );
  }

  Widget _items(
    List<ChatOutput> outputs, {
    required String? emptyMessage,
    required Widget? footer,
  }) {
    final groups = <ChatOutputKind, List<ChatOutput>>{};
    for (final output in outputs) {
      (groups[output.kind] ??= []).add(output);
    }
    final tokens = WingTokens.of(context);
    const gutters = EdgeInsets.symmetric(horizontal: WingSpacing.lg);
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (emptyMessage != null)
          SliverPadding(
            padding: const EdgeInsets.all(WingSpacing.lg),
            sliver: SliverToBoxAdapter(
              child: Text(emptyMessage, style: tokens.typography.body),
            ),
          ),
        for (final kind in ChatOutputKind.values)
          if (groups[kind] case final items?) ...[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              sliver: SliverToBoxAdapter(
                child: Semantics(
                  header: true,
                  child: Row(
                    children: [
                      Icon(
                        switch (kind) {
                          ChatOutputKind.image => Icons.image_outlined,
                          ChatOutputKind.file => Icons.description_outlined,
                          ChatOutputKind.link => Icons.link,
                        },
                        size: 16,
                        color: tokens.muted,
                      ),
                      const SizedBox(width: WingSpacing.sm),
                      Text(
                        switch (kind) {
                          ChatOutputKind.image => 'Images',
                          ChatOutputKind.file => 'Files',
                          ChatOutputKind.link => 'Links',
                        },
                        style: tokens.typography.label.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: gutters,
              sliver: DecoratedSliver(
                decoration: BoxDecoration(
                  color: tokens.raised,
                  borderRadius: WingRadius.card,
                  border: Border.all(color: tokens.border),
                ),
                sliver: SliverList.separated(
                  key: ValueKey(kind),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => Divider(
                    height: 1,
                    indent: WingSpacing.sm,
                    endIndent: WingSpacing.sm,
                    color: tokens.border,
                  ),
                  itemBuilder: (context, index) => _itemRow(items[index]),
                ),
              ),
            ),
          ],
        SliverPadding(
          padding: gutters,
          sliver: SliverToBoxAdapter(
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: WingSpacing.sm),
                child: footer,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _itemRow(ChatOutput output) {
    final path = output.path;
    final target = output.target;
    final tokens = WingTokens.of(context);
    final host = output.kind == ChatOutputKind.link
        ? Uri.tryParse(target)?.host
        : null;
    final style = tokens.typography.body.copyWith(height: 1.25);
    final name = target.startsWith('data:image/')
        ? Text(
            output.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          )
        : ResourceFilename(
            target: target,
            label: host == null || host.isEmpty || host == output.label
                ? output.label
                : '${output.label} · $host',
            style: style,
          );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ResourceViewerAction(
          label: output.kind == ChatOutputKind.link
              ? 'Open link ${output.label}'
              : 'Preview ${output.label}',
          icon: Icons.visibility_outlined,
          onPressed: _working
              ? null
              : () => _run(() => _preview(output), offerRetry: true),
        ),
        if (path != null)
          ResourceViewerAction(
            label: 'Save or share ${output.label}',
            icon: Icons.share_outlined,
            onPressed: _working
                ? null
                : () => _run(
                    () async => _session.share(await _session.download(path)),
                    label: 'Preparing share',
                  ),
          ),
        if (_session.hasFileHistory(output))
          ResourceViewerAction(
            label: 'File history for ${output.label}',
            icon: Icons.history,
            onPressed: _working
                ? null
                : () async {
                    final restored = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => _FileHistoryPage(
                          create: () => _session.fileHistory(output),
                        ),
                      ),
                    );
                    if (mounted && restored == true) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('File restored.')),
                      );
                    }
                  },
          ),
        if (_session.canShowSource(output))
          ResourceViewerAction(
            label: 'Go to message',
            icon: Icons.chat_bubble_outline,
            onPressed: _working ? null : () => _showSource(output),
          ),
      ],
    );
    return Padding(
      key: ValueKey(('chat-item', target)),
      padding: const EdgeInsets.symmetric(
        horizontal: WingSpacing.sm,
        vertical: WingSpacing.xs,
      ),
      child:
          MediaQuery.textScalerOf(context).scale(12) > 18 ||
              (_session.hasFileHistory(output) &&
                  MediaQuery.sizeOf(context).width < 400)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                name,
                Align(alignment: Alignment.centerRight, child: actions),
              ],
            )
          : Row(
              children: [
                Expanded(child: name),
                actions,
              ],
            ),
    );
  }
}

class _FileHistoryPage extends StatefulWidget {
  const _FileHistoryPage({required this.create});
  final FileHistorySession Function() create;
  @override
  State<_FileHistoryPage> createState() => _FileHistoryPageState();
}

class _FileHistoryPageState extends State<_FileHistoryPage> {
  late final session = widget.create()..load();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    session.dispose();
    super.dispose();
  }

  Future<void> _restore(FileVersionPreview review) async {
    final done = await adminConfirmAction<bool>(
      context,
      'Restore this file?',
      '${session.path}\n\nVersion ${review.version.hash}\n\n'
          'This replaces only this file on disk. The chat stays unchanged.',
      action: 'Restore file',
      actionIcon: Icons.restore,
      destructive: true,
      progressLabel: 'Restoring file',
      onConfirm: () async {
        final failure = await session.restore(review);
        return failure == null
            ? const AdminActionResult.completed(true)
            : AdminActionResult.failed(failure);
      },
    );
    if (mounted && done == true) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: WingAppBar(context: context, title: const Text('File history')),
    body: ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final tokens = WingTokens.of(context);
        return StudioPageLoading(
          active: session.loading,
          label: 'Loading file history',
          child: StudioRefresh(
            enabled: !session.loading,
            available: true,
            onRefresh: session.load,
            child: ListView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(WingSpacing.lg),
              children: [
                SelectableText(session.path, style: tokens.typography.body),
                if (session.error case final error?)
                  AdminNotice.error(error, retry: session.load)
                else if (!session.loading && !session.enabled)
                  const AdminNotice('Checkpoints are off for this chat.')
                else if (!session.loading && session.versions.isEmpty)
                  const AdminNotice('No saved versions of this file.'),
                if (session.preview case final preview?) ...[
                  const SizedBox(height: WingSpacing.md),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Selected version',
                          style: tokens.typography.section,
                        ),
                      ),
                      if (session.matches != preview.version.hash)
                        StudioButtonPress(
                          child: IconButton.outlined(
                            tooltip: 'Restore this file',
                            icon: const Icon(Icons.restore),
                            onPressed: () => _restore(preview),
                          ),
                        ),
                    ],
                  ),
                  viewportSelection(
                    SelectableText(
                      preview.version.hash,
                      style: tokens.typography.mono.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                  ),
                  if (preview.unavailable case final reason?)
                    AdminNotice(reason),
                  if (preview.image case final image?)
                    Image.memory(
                      image,
                      errorBuilder: (_, _, _) =>
                          const AdminNotice.error('Image preview unavailable.'),
                    ),
                  if (preview.diff case final diff?)
                    if (diff.isEmpty)
                      const AdminNotice('Matches the current file.')
                    else ...[
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: WingSpacing.sm),
                        child: Wrap(
                          spacing: WingSpacing.md,
                          children: [
                            Text('− Current file'),
                            Text('+ Selected version'),
                          ],
                        ),
                      ),
                      WingFileDiff(diff),
                    ],
                  if (preview.text case final text?)
                    ExpansionTile(
                      title: const Text('Saved text'),
                      initiallyExpanded: preview.diff == null,
                      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [viewportSelection(SelectableText(text))],
                    ),
                  const Divider(),
                ],
                for (final version in session.versions)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    enabled: !session.loading,
                    selected: session.preview?.version.hash == version.hash,
                    title: Text(
                      version.reason.isEmpty ? 'Checkpoint' : version.reason,
                    ),
                    subtitle: Text(
                      '${version.date.toLocal().toString().split(".").first}'
                      '${session.matches == version.hash ? " · Current file" : ""}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      _scroll.jumpTo(0);
                      session.load(version);
                    },
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

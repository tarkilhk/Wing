import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/chat_output.dart';
import '../models/server_reference.dart';
import '../screens/html_preview_screen.dart';
import '../screens/pdf_preview_screen.dart';
import '../services/file_open_error_message.dart';
import '../services/pdf_preview_service.dart';
import '../services/remote_files_client.dart';
import '../services/server_files_workspace_session.dart';
import '../theme/wing_theme.dart';
import '../theme/wing_window_class.dart';
import 'chat_image_preview.dart';
import 'markdown_code_block.dart';
import 'markdown_message_content.dart';
import 'resource_filename.dart';
import 'selection_viewport.dart';
import 'studio_error.dart';
import 'studio_form_actions.dart';
import 'studio_loading.dart';
import 'web_output_preview.dart';
import 'wing_app_bar.dart';

enum _RemoteDeliveryAction { save, share, open, play }

enum _ServerChangeNotice { changed, missing }

/// Launches the appropriate Wing viewer immediately for [entry] inside
/// [session], reusing Wing's existing image, SVG, HTML, PDF, Markdown, and
/// code viewers plus in-place quick text editing and changed-file checks.
Future<void> launchRemoteFilePreview(
  BuildContext context, {
  required ServerFilesWorkspaceSession session,
  required ServerReferenceEntry entry,
  String? fragment,
}) => launchRemoteFilePathPreview(
  context,
  session: session,
  path: entry.path,
  label: entry.name,
  mimeType: entry.mime,
  initialFingerprint: RemoteFileFingerprint.fromEntry(entry),
  fragment: fragment,
);

/// Launches the appropriate Wing viewer immediately for a remote server [path].
Future<void> launchRemoteFilePathPreview(
  BuildContext context, {
  required ServerFilesWorkspaceSession session,
  required String path,
  String? label,
  String? mimeType,
  RemoteFileFingerprint? initialFingerprint,
  String? fragment,
}) async {
  session.clearChangedFlag(path);
  final resolvedLabel =
      label ?? ServerReferencePath.pathContext.basename(path);
  final normalizedMime = mimeType?.split(';').first.trim().toLowerCase();
  final lowerName = resolvedLabel.toLowerCase();
  final lowerPath = path.toLowerCase();

  final isHtml =
      normalizedMime == 'text/html' ||
      lowerName.endsWith('.html') ||
      lowerName.endsWith('.htm') ||
      lowerPath.endsWith('.html') ||
      lowerPath.endsWith('.htm');
  if (isHtml) {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => HtmlPreviewScreen(
          title: resolvedLabel,
          resourceTarget: path,
          download: () => session.download(path),
          share: session.shareDownload,
        ),
      ),
    );
    return;
  }

  if (isPdfResource(path: path, label: resolvedLabel, mimeType: mimeType)) {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PdfPreviewScreen(
          title: resolvedLabel,
          resourceTarget: path,
          download: () => session.download(path),
          onOpenInApp: (file) =>
              session.openInApp(file, mimeType: 'application/pdf'),
          onShare: session.shareDownload,
          onSave: session.saveDownload,
        ),
      ),
    );
    return;
  }

  final isSvg =
      normalizedMime == 'image/svg+xml' ||
      isSvgFilename(resolvedLabel) ||
      isSvgFilename(path);
  final isRasterImage =
      !isSvg &&
      ((normalizedMime?.startsWith('image/') ?? false) ||
          _hasRasterImageExtension(lowerName) ||
          _hasRasterImageExtension(lowerPath));
  if (isSvg || isRasterImage) {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RemoteImagePreviewScreen(
          session: session,
          path: path,
          title: resolvedLabel,
          isSvg: isSvg,
        ),
      ),
    );
    return;
  }

  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => RemoteFileViewerScreen(
        session: session,
        path: path,
        title: resolvedLabel,
        initialFingerprint: initialFingerprint,
        initialFragment: fragment,
      ),
    ),
  );
}

bool _hasRasterImageExtension(String name) => const [
  '.png',
  '.jpg',
  '.jpeg',
  '.gif',
  '.webp',
  '.bmp',
  '.ico',
].any(name.endsWith);

bool _isMarkdownFile(String title, RemoteTextPreview preview) {
  if (preview.binary) return false;
  final language = preview.language.trim().toLowerCase();
  final mime = preview.mimeType.split(';').first.trim().toLowerCase();
  final lowerTitle = title.toLowerCase();
  final lowerPath = preview.path.toLowerCase();
  return language == 'markdown' ||
      language == 'md' ||
      mime == 'text/markdown' ||
      lowerTitle.endsWith('.md') ||
      lowerTitle.endsWith('.markdown') ||
      lowerPath.endsWith('.md') ||
      lowerPath.endsWith('.markdown');
}

/// Immediately opens the destination route for a remote image or SVG, showing
/// Wing loading feedback while the authenticated bytes are downloaded.
class RemoteImagePreviewScreen extends StatefulWidget {
  const RemoteImagePreviewScreen({
    super.key,
    required this.session,
    required this.path,
    required this.title,
    required this.isSvg,
  });

  final ServerFilesWorkspaceSession session;
  final String path;
  final String title;
  final bool isSvg;

  @override
  State<RemoteImagePreviewScreen> createState() =>
      _RemoteImagePreviewScreenState();
}

class _RemoteImagePreviewScreenState extends State<RemoteImagePreviewScreen> {
  RemoteFileDownload? _file;
  String? _svgSource;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final downloaded = await widget.session.download(widget.path);
      if (!mounted) return;
      if (downloaded.bytes.length > maxFilePreviewBytes) {
        setState(() {
          _error =
              'This image is too large to preview. Download or share it instead.';
        });
        return;
      }
      String? svgSource;
      if (widget.isSvg || isSvgFilename(downloaded.filename)) {
        svgSource = utf8.decode(downloaded.bytes, allowMalformed: true);
      }
      setState(() {
        _file = downloaded;
        _svgSource = svgSource;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = fileOpenErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    if (file != null && _svgSource != null) {
      return WebOutputPreview(
        source: _svgSource!,
        format: WebOutputFormat.svg,
        title: widget.title,
        resourceTarget: widget.path,
        actionLabel: 'Save or share',
        onAction: (anchor) async {
          const key = 'server-files-share-svg';
          dismissTransientError(anchor, errorKey: key);
          try {
            await widget.session.shareDownload(file);
          } catch (error) {
            if (anchor.mounted) {
              showTransientError(
                anchor,
                fileOpenErrorMessage(error),
                errorKey: key,
                icon: Icons.share_outlined,
              );
            }
          }
        },
      );
    }
    if (file != null) {
      return ChatImagePreview(
        bytes: file.bytes,
        title: widget.title,
        resourceTarget: widget.path,
        actionLabel: 'Save or share',
        actionIcon: Icons.share_outlined,
        onOpenExternal: () async {
          try {
            await widget.session.shareDownload(file);
            return null;
          } catch (error) {
            return fileOpenErrorMessage(error);
          }
        },
      );
    }
    return Scaffold(
      appBar: ResourceViewerAppBar(
        context: context,
        title: widget.title,
        target: widget.path,
      ),
      body: SafeArea(
        child: Center(
          child: _loading
              ? const StudioPageLoading.waiting(label: 'Loading image')
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(WingSpacing.lg),
                  child: StudioRetryNotice(
                    message: _error ?? 'This image could not be loaded.',
                    onRetry: _load,
                  ),
                ),
        ),
      ),
    );
  }
}

/// Viewer for remote Markdown, code, plain text, PDF, media, and binary files.
/// Supports changed-file stat checks on foreground resume or manual refresh,
/// plus in-place quick text editing via [RemoteTextEditorScreen].
class RemoteFileViewerScreen extends StatefulWidget {
  const RemoteFileViewerScreen({
    super.key,
    required this.session,
    required this.path,
    required this.title,
    this.initialFingerprint,
    this.initialFragment,
  });

  final ServerFilesWorkspaceSession session;
  final String path;
  final String title;
  final RemoteFileFingerprint? initialFingerprint;
  final String? initialFragment;

  @override
  State<RemoteFileViewerScreen> createState() => _RemoteFileViewerScreenState();
}

class _RemoteFileViewerScreenState extends State<RemoteFileViewerScreen>
    with WidgetsBindingObserver {
  RemoteTextPreview? _preview;
  RemoteFileFingerprint? _baseline;
  _ServerChangeNotice? _changeNotice;
  bool _loading = false;
  bool _checking = false;
  bool _delivering = false;
  bool _showMarkdownSource = false;
  String? _loadError;
  String? _deliveryError;

  bool get _busy => _loading || _checking || _delivering;

  @override
  void initState() {
    super.initState();
    _baseline = widget.initialFingerprint;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadContent());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _preview != null &&
        !_loading &&
        !_checking) {
      unawaited(_checkServerStat(manual: false));
    }
  }

  Future<void> _loadContent() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _loadError = null;
      _deliveryError = null;
    });
    try {
      ServerReferenceEntry? statEntry;
      try {
        statEntry = await widget.session.statFile(widget.path);
      } catch (_) {
        statEntry = null;
      }
      final preview = await widget.session.readText(widget.path);
      if (!mounted) return;
      widget.session.clearChangedFlag(widget.path);
      if (isPdfResource(
        path: preview.path,
        label: widget.title,
        mimeType: preview.mimeType,
      )) {
        unawaited(
          Navigator.of(context).pushReplacement(
            MaterialPageRoute<void>(
              builder: (_) => PdfPreviewScreen(
                title: widget.title,
                resourceTarget: widget.path,
                download: () => widget.session.download(widget.path),
                onOpenInApp: (file) =>
                    widget.session.openInApp(file, mimeType: 'application/pdf'),
                onShare: widget.session.shareDownload,
                onSave: widget.session.saveDownload,
              ),
            ),
          ),
        );
        return;
      }
      setState(() {
        _preview = preview;
        if (statEntry != null) {
          _baseline = RemoteFileFingerprint.fromEntry(statEntry);
        }
        _changeNotice = null;
        _loadError = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _loadError = fileOpenErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _checkServerStat({required bool manual}) async {
    if (_checking || _loading) return;
    if (_preview == null) {
      if (manual) await _loadContent();
      return;
    }
    setState(() {
      _checking = true;
      if (manual) _deliveryError = null;
    });
    try {
      final result = await widget.session.checkFileChanged(
        widget.path,
        _baseline,
      );
      if (!mounted) return;
      setState(() {
        switch (result.status) {
          case RemoteFileStatStatus.changed:
            _changeNotice = _ServerChangeNotice.changed;
          case RemoteFileStatStatus.missing:
            _changeNotice = _ServerChangeNotice.missing;
          case RemoteFileStatStatus.unchanged:
            _changeNotice = null;
            if (result.fingerprint != null) {
              _baseline = result.fingerprint;
            }
        }
      });
    } catch (error) {
      if (mounted && manual) {
        setState(() => _deliveryError = fileOpenErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _deliver(_RemoteDeliveryAction action) async {
    final preview = _preview;
    if (_delivering) return;
    setState(() {
      _delivering = true;
      _deliveryError = null;
    });
    try {
      final file = await widget.session.download(widget.path);
      if (!mounted) return;
      switch (action) {
        case _RemoteDeliveryAction.save:
          final saved = await widget.session.saveDownload(file);
          if (saved && mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('File saved')));
          }
        case _RemoteDeliveryAction.share:
          await widget.session.shareDownload(file);
        case _RemoteDeliveryAction.open:
          final opened = await widget.session.openInApp(
            file,
            mimeType: preview?.mimeType,
          );
          if (!opened && mounted) {
            setState(
              () => _deliveryError =
                  'No compatible app was found. Use Save or share instead.',
            );
          }
        case _RemoteDeliveryAction.play:
          final theme = Theme.of(context);
          final opened = await widget.session.playMedia(
            file,
            title: widget.title,
            mimeType: preview?.mimeType,
            appearance: {
              'dark': theme.brightness == Brightness.dark ? 1 : 0,
              'surface': theme.colorScheme.surface.toARGB32(),
              'text': theme.colorScheme.onSurface.toARGB32(),
              'accent': theme.colorScheme.primary.toARGB32(),
              'onAccent': theme.colorScheme.onPrimary.toARGB32(),
              'error': theme.colorScheme.error.toARGB32(),
            },
          );
          if (!opened && mounted) {
            setState(
              () => _deliveryError =
                  'Media playback is unavailable on this device. Try Open in app or Save or share.',
            );
          }
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _deliveryError = switch (action) {
            _RemoteDeliveryAction.play =>
              'This media could not be played on this device.',
            _RemoteDeliveryAction.save => fileSaveErrorMessage(error),
            _RemoteDeliveryAction.share ||
            _RemoteDeliveryAction.open => fileOpenErrorMessage(error),
          },
        );
      }
    } finally {
      if (mounted) setState(() => _delivering = false);
    }
  }

  Future<void> _openEditor() async {
    final preview = _preview;
    if (preview == null || preview.binary || preview.truncated) return;
    final saved = await Navigator.of(context).push<RemoteTextEditResult>(
      MaterialPageRoute<RemoteTextEditResult>(
        builder: (_) => RemoteTextEditorScreen(
          session: widget.session,
          path: widget.path,
          title: widget.title,
          initialText: preview.text,
          baseline: _baseline,
        ),
      ),
    );
    if (!mounted || saved == null) return;
    setState(() {
      _preview = RemoteTextPreview(
        path: preview.path,
        text: saved.text,
        language: preview.language,
        mimeType: preview.mimeType,
        binary: false,
        truncated: false,
      );
      if (saved.entry != null) {
        _baseline = RemoteFileFingerprint.fromEntry(saved.entry!);
      }
      _changeNotice = null;
    });
  }

  Future<void> _copyPath(BuildContext anchor) async {
    const key = 'remote-file-copy-path';
    dismissTransientError(anchor, errorKey: key);
    try {
      await Clipboard.setData(ClipboardData(text: widget.path));
    } catch (_) {
      if (anchor.mounted) {
        showTransientError(
          anchor,
          'Could not copy this file path. Try again.',
          errorKey: key,
          icon: Icons.content_copy_outlined,
        );
      }
    }
  }

  Widget _iconAction({
    Key? key,
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
  }) => StudioButtonPress(
    child: IconButton(
      key: key,
      tooltip: tooltip,
      icon: Icon(icon),
      onPressed: onPressed,
    ),
  );

  Widget _changeBanner(BuildContext context, _ServerChangeNotice notice) {
    final tokens = WingTokens.of(context);
    final isChanged = notice == _ServerChangeNotice.changed;
    return Padding(
      padding: const EdgeInsets.only(bottom: WingSpacing.sm),
      child: StudioErrorFrame(
        key: ValueKey(
          isChanged
              ? 'remote-file-changed-banner'
              : 'remote-file-missing-banner',
        ),
        severity: isChanged
            ? StudioErrorSeverity.noResult
            : StudioErrorSeverity.error,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: WingSpacing.md,
            vertical: WingSpacing.xs,
          ),
          child: Row(
            children: [
              Icon(
                isChanged
                    ? Icons.sync_problem_outlined
                    : Icons.error_outline,
                size: 18,
                color: isChanged
                    ? StudioErrorSeverity.noResult.color(tokens)
                    : tokens.danger,
              ),
              const SizedBox(width: WingSpacing.sm),
              Expanded(
                child: Text(
                  isChanged
                      ? 'File changed on server'
                      : 'This file was moved or deleted on the server',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              if (isChanged)
                _iconAction(
                  key: const ValueKey('remote-file-reload-changed'),
                  tooltip: 'Reload file',
                  icon: Icons.refresh,
                  onPressed: _loading ? null : () => unawaited(_loadContent()),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final isMarkdown =
        preview != null && _isMarkdownFile(widget.title, preview);
    final canPlay =
        preview != null &&
        widget.session.supportsMediaPlayback(
          widget.title,
          mimeType: preview.mimeType,
        );
    final canEdit =
        widget.session.canWriteText &&
        preview != null &&
        !preview.binary &&
        !preview.truncated;

    final isTwoPane = WingWindowLayout.of(context).isTwoPane;
    final actions = <Widget>[
      if (isMarkdown)
        _iconAction(
          key: const ValueKey('remote-file-toggle-markdown'),
          tooltip: _showMarkdownSource
              ? 'Show formatted content'
              : 'Show Raw content',
          icon: _showMarkdownSource ? Icons.notes_outlined : Icons.code_rounded,
          onPressed: () =>
              setState(() => _showMarkdownSource = !_showMarkdownSource),
        ),
      if (canEdit)
        _iconAction(
          key: const ValueKey('remote-file-edit'),
          tooltip: 'Edit file',
          icon: Icons.edit_outlined,
          onPressed: _busy ? null : () => unawaited(_openEditor()),
        ),
      Builder(
        builder: (anchor) => _iconAction(
          key: const ValueKey('remote-file-copy-path'),
          tooltip: 'Copy path',
          icon: Icons.content_copy_outlined,
          onPressed: () => unawaited(_copyPath(anchor)),
        ),
      ),
      _iconAction(
        key: const ValueKey('remote-file-share'),
        tooltip: 'Share file',
        icon: Icons.share_outlined,
        onPressed: _delivering
            ? null
            : () => unawaited(_deliver(_RemoteDeliveryAction.share)),
      ),
      _iconAction(
        key: const ValueKey('remote-file-download'),
        tooltip: 'Download',
        icon: Icons.download_outlined,
        onPressed: _delivering
            ? null
            : () => unawaited(_deliver(_RemoteDeliveryAction.save)),
      ),
      if (isTwoPane)
        _iconAction(
          key: const ValueKey('remote-file-refresh'),
          tooltip: 'Refresh file',
          icon: Icons.refresh,
          onPressed: _busy
              ? null
              : () => unawaited(_checkServerStat(manual: true)),
        ),
    ];

    final tokens = WingTokens.of(context);
    return Scaffold(
      appBar: WingAppBar(
        context: context,
        title: ResourceFilename(
          target: widget.path,
          label: widget.title,
          style: WingAppBar.titleStyle(context),
        ),
        contextRow: Text(
          widget.path,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: tokens.typography.label.copyWith(color: tokens.muted),
        ),
        contextHeight: 36,
        backgroundColor: tokens.raised,
        surfaceTintColor: Colors.transparent,
        shape: Border(bottom: BorderSide(color: tokens.border)),
        actions: actions,
      ),
      body: StudioPageLoading(
        active: _loading || _delivering || _checking,
        label: _loading
            ? 'Loading file'
            : _delivering
            ? 'Preparing file'
            : 'Checking file',
        child: _loading && preview == null
            ? const SizedBox.expand()
            : preview == null
            ? Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(WingSpacing.lg),
                  child: StudioRetryNotice(
                    message: _loadError ?? 'This file could not be opened.',
                    onRetry: _loadContent,
                    busy: _loading,
                  ),
                ),
              )
            : StudioRefresh(
                available: true,
                enabled: !_busy,
                label: 'Checking file',
                onRefresh: () => _checkServerStat(manual: true),
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(WingSpacing.md),
                  children: [
                  if (_changeNotice case final notice?)
                    _changeBanner(context, notice),
                  if (_deliveryError case final error?) ...[
                    StudioError(error, icon: Icons.insert_drive_file_outlined),
                    const SizedBox(height: WingSpacing.sm),
                  ],
                  if (preview.binary)
                    Text(
                      'Open this file in a compatible app, or save/share a copy.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    )
                  else if (!isMarkdown) ...[
                    if (preview.truncated) ...[
                      Text(
                        'Preview shortened by Hermes. Download the file to read it all.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: WingSpacing.sm),
                    ],
                    MarkdownCodeBlock(
                      code: preview.text,
                      language: preview.language,
                    ),
                  ] else
                    DecoratedBox(
                      key: const ValueKey('remote-file-markdown-sheet'),
                      decoration: BoxDecoration(
                        color: tokens.raised,
                        borderRadius: WingRadius.card,
                        border: Border.all(color: tokens.border),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(WingSpacing.sm),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (preview.truncated) ...[
                              Text(
                                'Preview shortened by Hermes. Download the file to read it all.',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              const SizedBox(height: WingSpacing.sm),
                            ],
                            if (!_showMarkdownSource)
                              MarkdownMessageContent(
                                data: preview.text,
                                documentPath: preview.path,
                                initialFragment: widget.initialFragment,
                                onOpenRemoteFile: (linked) async {
                                  final linkedPath = linked.path;
                                  if (linkedPath != null && mounted) {
                                    await launchRemoteFilePathPreview(
                                      context,
                                      session: widget.session,
                                      path: linkedPath,
                                      label: linked.label,
                                      fragment: linked.fragment,
                                    );
                                  }
                                },
                                loadImage: (imagePath) async =>
                                    (await widget.session.download(
                                      imagePath,
                                    )).bytes,
                                onDownloadRemoteFile: (linked) async =>
                                    widget.session.saveDownload(
                                      await widget.session.download(
                                        linked.path!,
                                      ),
                                    ),
                              )
                            else
                              viewportSelection(
                                SelectableText(
                                  preview.text,
                                  style: tokens.typography.mono,
                                  selectionWidthStyle: .tight,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  if (canPlay || preview.binary) ...[
                    const SizedBox(height: WingSpacing.sm),
                    Wrap(
                      spacing: WingSpacing.sm,
                      runSpacing: WingSpacing.sm,
                      children: [
                        if (canPlay)
                          _iconAction(
                            key: const ValueKey('remote-file-play-media'),
                            tooltip: 'Play media',
                            icon: Icons.play_arrow,
                            onPressed: _delivering
                                ? null
                                : () => unawaited(
                                    _deliver(_RemoteDeliveryAction.play),
                                  ),
                          ),
                        _iconAction(
                          key: const ValueKey('remote-file-open-in-app'),
                          tooltip: 'Open in app',
                          icon: Icons.open_in_new,
                          onPressed: _delivering
                              ? null
                              : () => unawaited(
                                  _deliver(_RemoteDeliveryAction.open),
                                ),
                        ),
                      ],
                    ),
                  ],
                  ],
                ),
              ),
      ),
    );
  }
}

@immutable
final class RemoteTextEditResult {
  const RemoteTextEditResult({required this.text, this.entry});

  final String text;
  final ServerReferenceEntry? entry;
}

/// In-place UTF-8 text editor backed by stock `POST /api/fs/write-text` with
/// pre-write `stat` conflict protection.
class RemoteTextEditorScreen extends StatefulWidget {
  const RemoteTextEditorScreen({
    super.key,
    required this.session,
    required this.path,
    required this.title,
    required this.initialText,
    this.baseline,
  });

  final ServerFilesWorkspaceSession session;
  final String path;
  final String title;
  final String initialText;
  final RemoteFileFingerprint? baseline;

  @override
  State<RemoteTextEditorScreen> createState() => _RemoteTextEditorScreenState();
}

class _RemoteTextEditorScreenState extends State<RemoteTextEditorScreen> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialText,
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final updated = await widget.session.saveTextEdit(
        widget.path,
        _controller.text,
        widget.baseline,
      );
      if (!mounted) return;
      Navigator.of(
        context,
      ).pop(RemoteTextEditResult(text: _controller.text, entry: updated));
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = switch (error) {
            final RemoteFileConflictException conflict => conflict.message,
            final StateError stateError => stateError.message.toString(),
            final FormatException formatError => formatError.message,
            _ => 'Could not save this file. Check the connection and try again.',
          };
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: WingAppBar(
          context: context,
          automaticallyImplyLeading: false,
          title: Text(
            'Edit ${widget.title}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          contextRow: Text(
            widget.path,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tokens.typography.label.copyWith(color: tokens.muted),
          ),
          contextHeight: 36,
          backgroundColor: tokens.raised,
          surfaceTintColor: Colors.transparent,
          shape: Border(bottom: BorderSide(color: tokens.border)),
        ),
        body: StudioPageLoading(
          active: _saving,
          label: 'Saving file',
          child: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      WingSpacing.md,
                      WingSpacing.sm,
                      WingSpacing.md,
                      0,
                    ),
                    child: StudioError(
                      error,
                      key: const ValueKey('remote-file-editor-error'),
                    ),
                  ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(WingSpacing.md),
                    child: viewportSelection(
                      TextField(
                        key: const ValueKey('remote-file-editor-field'),
                        controller: _controller,
                        enabled: !_saving,
                        expands: true,
                        maxLines: null,
                        minLines: null,
                        textAlignVertical: TextAlignVertical.top,
                        keyboardType: TextInputType.multiline,
                        style: tokens.typography.mono,
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: tokens.raised,
                          border: OutlineInputBorder(
                            borderRadius: WingRadius.card,
                            borderSide: BorderSide(color: tokens.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: WingRadius.card,
                            borderSide: BorderSide(color: tokens.border),
                          ),
                          contentPadding: const EdgeInsets.all(WingSpacing.md),
                        ),
                        selectionWidthStyle: .tight,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    WingSpacing.md,
                    0,
                    WingSpacing.md,
                    WingSpacing.md,
                  ),
                  child: StudioFormActions(
                    cancelKey: const ValueKey('remote-file-editor-cancel'),
                    confirmKey: const ValueKey('remote-file-editor-save'),
                    cancelLabel: 'Cancel',
                    confirmLabel: 'Save file',
                    busy: _saving,
                    progressLabel: 'Saving file',
                    onCancel: _saving ? null : () => Navigator.of(context).pop(),
                    onConfirm: _saving ? null : () => unawaited(_save()),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

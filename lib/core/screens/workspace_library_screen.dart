import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/app_preferences.dart';
import '../models/chat_output.dart';
import '../models/library_item.dart';
import '../services/chat_outputs_session.dart';
import '../services/file_open_error_message.dart';
import '../services/server_connection_status.dart';
import '../services/workspace_library_session.dart';
import '../theme/profile_colors.dart';
import '../theme/wing_theme.dart';
import '../theme/wing_window_class.dart';
import '../utils/relative_time.dart';
import '../widgets/adaptive_inspector_pane.dart';
import '../widgets/chat_image_preview.dart';
import '../widgets/markdown_code_block.dart';
import '../widgets/markdown_message_content.dart';
import '../widgets/resource_filename.dart';
import '../widgets/selection_viewport.dart';
import '../widgets/server_connection_label.dart';
import '../widgets/studio_error.dart';
import '../widgets/studio_form_actions.dart';
import '../widgets/studio_loading.dart';
import '../widgets/web_link_scope.dart';
import '../widgets/web_output_preview.dart';
import '../widgets/wing_app_bar.dart';
import 'html_preview_screen.dart';
import 'pdf_preview_screen.dart';

enum _LibraryFileAction { share, save, open, play }

/// Cross-chat Library screen showing images, files, and links extracted from
/// recent chats across profiles.
class WorkspaceLibraryScreen extends StatefulWidget {
  const WorkspaceLibraryScreen({
    super.key,
    required this.session,
    this.onOpenMenu,
    this.connectionLabel,
    this.connectionStatus,
    this.onOpenLink,
    this.now = DateTime.now,
    this.autoRefresh = true,
  });

  final WorkspaceLibrarySession session;
  final VoidCallback? onOpenMenu;
  final String? connectionLabel;
  final ServerConnectionStatus? connectionStatus;
  final Future<void> Function(String url)? onOpenLink;
  final DateTime Function() now;
  final bool autoRefresh;

  @override
  State<WorkspaceLibraryScreen> createState() => _WorkspaceLibraryScreenState();
}

class _WorkspaceLibraryScreenState extends State<WorkspaceLibraryScreen> {
  final _searchController = TextEditingController();
  LibraryFilter _filter = LibraryFilter.all;
  String? _selectedProfile;
  String _query = '';
  (String, String, String)? _selectedItemKey;
  bool _inspectorOpen = true;
  final Map<(String, String, String), OutputPreview> _inlinePreviewCache = {};
  String? _workingLabel;

  bool get _working => _workingLabel != null;

  void _toggleInspector() {
    setState(() => _inspectorOpen = !_inspectorOpen);
  }

  void _scheduleAutoRefresh() {
    if (!widget.autoRefresh || widget.session.observation.refreshing) return;
    final session = widget.session;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(widget.session, session)) return;
      if (!session.observation.refreshing) {
        unawaited(session.refresh());
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _selectedProfile = widget.session.initialProfile;
    widget.session.addListener(_sessionChanged);
    _scheduleAutoRefresh();
  }

  @override
  void didUpdateWidget(WorkspaceLibraryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      oldWidget.session.removeListener(_sessionChanged);
      widget.session.addListener(_sessionChanged);
      _selectedProfile = widget.session.initialProfile;
      _inlinePreviewCache.clear();
      _scheduleAutoRefresh();
    }
  }

  @override
  void dispose() {
    widget.session.removeListener(_sessionChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _sessionChanged() {
    if (mounted) setState(() {});
  }

  String _relativeAge(DateTime updatedAt) => formatRelativeTime(
    widget.now(),
    updatedAt.millisecondsSinceEpoch / 1000,
  );

  void _showError(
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

  Future<void> _runPageAction(
    Future<void> Function() action, {
    bool offerRetry = false,
    bool saving = false,
    String label = 'Opening item',
  }) async {
    if (_working) return;
    setState(() => _workingLabel = label);
    try {
      await action();
    } catch (error) {
      if (mounted) {
        _showError(
          context,
          error,
          saving: saving,
          onRetry: offerRetry && canRetryFileOpen(error)
              ? () => unawaited(
                  _runPageAction(
                    action,
                    offerRetry: true,
                    saving: saving,
                    label: label,
                  ),
                )
              : null,
        );
      }
    } finally {
      if (mounted) setState(() => _workingLabel = null);
    }
  }

  Future<void> _openExternalLink(
    String url, {
    WebLinkDestination? destination,
  }) async {
    if (widget.onOpenLink != null) {
      await widget.onOpenLink!(url);
      return;
    }
    await widget.session.openLink(
      url,
      destination ?? WebLinkScope.destinationOf(context),
    );
  }

  Future<void> _previewItem(LibraryItem item, {ChatOutput? output}) async {
    final target = output ?? item.output;
    final prepared = await widget.session.prepare(item, output: target);
    if (!mounted) return;
    final path = target.path;

    if (prepared.kind == OutputPreviewKind.external) {
      return _openExternalLink(target.url!);
    }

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
              const key = 'library-share-svg';
              dismissTransientError(anchor, errorKey: key);
              try {
                await widget.session.share(imageFile);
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
            actionLabel: imageFile == null
                ? 'Open in browser'
                : 'Save or share',
            actionIcon: imageFile == null
                ? Icons.open_in_new
                : Icons.share_outlined,
            onOpenExternal: () async {
              try {
                if (imageFile != null) {
                  await widget.session.share(imageFile);
                } else {
                  await _openExternalLink(
                    target.url!,
                    destination: WebLinkDestination.externalBrowser,
                  );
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
            download: () => widget.session.download(item, path: path),
            share: widget.session.share,
          ),
        ),
      );
      return;
    }

    final preview = prepared.text!;
    final canOpen = prepared.canOpen;
    final canPlay = prepared.canPlay;
    final isPdf = prepared.isPdf;
    final isMarkdown = prepared.isMarkdown;
    var delivering = false;
    String? deliveryError;
    var showMarkdownSource = false;

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => StatefulBuilder(
          builder: (previewContext, setPreviewState) {
            Future<void> deliverFile(_LibraryFileAction action) async {
              if (!mounted || delivering) return;
              setPreviewState(() {
                delivering = true;
                deliveryError = null;
              });
              try {
                final file = await widget.session.download(item, path: path);
                if (!mounted || !previewContext.mounted) return;
                switch (action) {
                  case _LibraryFileAction.share:
                    await widget.session.share(file);
                  case _LibraryFileAction.save:
                    final saved = await widget.session.save(file);
                    if (saved && previewContext.mounted) {
                      ScaffoldMessenger.of(previewContext).showSnackBar(
                        const SnackBar(content: Text('File saved')),
                      );
                    }
                  case _LibraryFileAction.open:
                    final opened = await widget.session.open(
                      file,
                      mimeType: preview.mimeType,
                    );
                    if (!opened && previewContext.mounted) {
                      setPreviewState(
                        () => deliveryError =
                            'No compatible app was found. Use Save or share instead.',
                      );
                    }
                  case _LibraryFileAction.play:
                    final theme = Theme.of(previewContext);
                    final opened = await widget.session.play(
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
                      _LibraryFileAction.play =>
                        'This media could not be played on this device.',
                      _LibraryFileAction.save => fileSaveErrorMessage(error),
                      _LibraryFileAction.share ||
                      _LibraryFileAction.open => fileOpenErrorMessage(error),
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
                    : () => deliverFile(_LibraryFileAction.save),
              ),
              if (isMarkdown) ...[
                ResourceViewerAction(
                  label: 'Share file',
                  icon: Icons.share_outlined,
                  onPressed: delivering
                      ? null
                      : () => deliverFile(_LibraryFileAction.share),
                ),
                Builder(
                  builder: (anchor) => ResourceViewerAction(
                    label: 'Copy content',
                    icon: Icons.copy_outlined,
                    onPressed: () async {
                      dismissTransientError(
                        anchor,
                        errorKey: 'library-copy-output',
                      );
                      try {
                        await Clipboard.setData(
                          ClipboardData(text: preview.text),
                        );
                      } catch (_) {
                        if (anchor.mounted) {
                          showTransientError(
                            anchor,
                            'Could not copy this text. Try again.',
                            errorKey: 'library-copy-output',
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
                        key: const ValueKey('library-resource-document-sheet'),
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
                                  onOpenRemoteFile: (linked) =>
                                      _previewItem(item, output: linked),
                                  loadImage: (imagePath) async =>
                                      (await widget.session.download(
                                        item,
                                        path: imagePath,
                                      )).bytes,
                                  onDownloadRemoteFile: (linked) async =>
                                      widget.session.save(
                                        await widget.session.download(
                                          item,
                                          path: linked.path,
                                        ),
                                      ),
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
                    if (isPdf || canPlay || canOpen || !isMarkdown)
                      Wrap(
                        spacing: WingSpacing.sm,
                        runSpacing: WingSpacing.sm,
                        children: [
                          if (isPdf)
                            ResourceViewerAction(
                              icon: Icons.picture_as_pdf_outlined,
                              label: 'Read PDF',
                              onPressed: delivering
                                  ? null
                                  : () async {
                                      if (delivering) return;
                                      setPreviewState(() {
                                        delivering = true;
                                        deliveryError = null;
                                      });
                                      try {
                                        await Navigator.of(previewContext).push(
                                          MaterialPageRoute<void>(
                                            builder: (_) => PdfPreviewScreen(
                                              title: target.label,
                                              resourceTarget: path,
                                              download: () => widget.session
                                                  .download(item, path: path),
                                            ),
                                          ),
                                        );
                                      } finally {
                                        if (previewContext.mounted) {
                                          setPreviewState(
                                            () => delivering = false,
                                          );
                                        }
                                      }
                                    },
                            ),
                          if (canPlay)
                            ResourceViewerAction(
                              icon: Icons.play_arrow,
                              label: 'Play media',
                              onPressed: delivering
                                  ? null
                                  : () => deliverFile(_LibraryFileAction.play),
                            ),
                          if (canOpen)
                            ResourceViewerAction(
                              icon: Icons.open_in_new,
                              label: 'Open in app',
                              onPressed: delivering
                                  ? null
                                  : () => deliverFile(_LibraryFileAction.open),
                            ),
                          if (!isMarkdown)
                            ResourceViewerAction(
                              icon: Icons.share_outlined,
                              label: 'Save or share',
                              onPressed: delivering
                                  ? null
                                  : () => deliverFile(_LibraryFileAction.share),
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

  Future<void> _downloadAndSaveItem(LibraryItem item) async {
    final file = await widget.session.download(item);
    if (!mounted) return;
    final saved = await widget.session.save(file);
    if (saved && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('File saved')),
      );
    }
  }

  Future<void> _openDetails(LibraryItem item) async {
    if (WingWindowLayout.of(context).isTwoPane) {
      setState(() => _selectedItemKey = item.identityKey);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => _LibraryItemSheet(
        item: item,
        relativeAge: _relativeAge(item.updatedAt),
        onPreview: () {
          Navigator.of(sheetContext).pop();
          unawaited(
            _runPageAction(
              () => _previewItem(item),
              offerRetry: true,
              label: item.output.kind == ChatOutputKind.link
                  ? 'Opening link'
                  : 'Opening preview',
            ),
          );
        },
        onOpenSourceMessage: () {
          Navigator.of(sheetContext).pop();
          unawaited(
            _runPageAction(
              () => widget.session.openSourceMessage(item),
              label: 'Opening chat',
            ),
          );
        },
        onShare: item.output.path == null
            ? null
            : () => widget.session.shareItem(item),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final observation = widget.session.observation;
    final tokens = WingTokens.of(context);
    final enlarged = MediaQuery.textScalerOf(context).scale(12) > 18;
    final scopedItems = observation.filtered(
      filter: LibraryFilter.all,
      profileName: _selectedProfile,
      query: _query,
    );
    final counts = WorkspaceLibraryObservation.countsFor(scopedItems);
    final visibleItems = observation.filtered(
      filter: _filter,
      profileName: _selectedProfile,
      query: _query,
    );

    final images = [
      for (final item in visibleItems)
        if (item.output.kind == ChatOutputKind.image) item,
    ];
    final files = [
      for (final item in visibleItems)
        if (item.output.kind == ChatOutputKind.file) item,
    ];
    final links = [
      for (final item in visibleItems)
        if (item.output.kind == ChatOutputKind.link) item,
    ];

    final windowLayout = WingWindowLayout.of(context);
    final twoPane = windowLayout.isTwoPane;
    final selectedItem = visibleItems.isEmpty
        ? null
        : visibleItems
                  .where((item) => item.identityKey == _selectedItemKey)
                  .firstOrNull ??
              visibleItems.first;

    final canPop = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    final leading = twoPane
        ? null
        : widget.onOpenMenu != null
        ? StudioButtonPress(
            child: IconButton(
              tooltip: 'Open navigation menu',
              icon: const Icon(Icons.menu),
              onPressed: widget.onOpenMenu,
            ),
          )
        : canPop
        ? StudioButtonPress(
            child: IconButton(
              tooltip: 'Back',
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          )
        : null;

    final coverageText =
        'Indexed ${observation.indexedChatCount} of ${observation.totalKnownChatCount} '
        'recent ${observation.totalKnownChatCount == 1 ? 'chat' : 'chats'} '
        'across ${observation.profileCount} '
        '${observation.profileCount == 1 ? 'profile' : 'profiles'}. '
        'Older chats are not scanned automatically.';

    final failureMessage = observation.error ??
        (observation.failedChatCount > 0
            ? "Couldn't scan ${observation.failedChatCount} recent "
                  "${observation.failedChatCount == 1 ? 'chat' : 'chats'}. "
                  'Already indexed items are still shown.'
            : null);

    const gutters = EdgeInsets.symmetric(horizontal: WingSpacing.lg);

    return Scaffold(
      appBar: WingAppBar(
        context: context,
        leading: leading,
        automaticallyImplyLeading: false,
        title: const Text(
          'Library',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        contextRow: widget.connectionLabel == null
            ? null
            : ServerConnectionLabel(
                label: widget.connectionLabel!,
                style: Theme.of(context).textTheme.bodySmall,
                status: widget.connectionStatus,
              ),
        actions: [
          StudioButtonPress(
            child: IconButton(
              key: const ValueKey('library-refresh-button'),
              tooltip: 'Refresh library',
              icon: const Icon(Icons.refresh),
              onPressed: observation.refreshing || _working
                  ? null
                  : () => unawaited(widget.session.refresh()),
            ),
          ),
        ],
      ),
      body: StudioPageLoading(
        active: observation.refreshing || observation.loading || _working,
        label: _workingLabel ?? 'Refreshing library',
        child: Builder(
          builder: (context) {
            final masterList = CustomScrollView(
              key: const ValueKey('library-scroll'),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                WingSpacing.lg,
                WingSpacing.sm,
                WingSpacing.lg,
                WingSpacing.sm,
              ),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    viewportSelection(
                      TextField(
                        key: const ValueKey('library-search-field'),
                        controller: _searchController,
                        onChanged: (value) => setState(() => _query = value),
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: 'Search files, images, links',
                          prefixIcon: const Icon(Icons.search, size: 20),
                          suffixIcon: _query.isEmpty
                              ? null
                              : StudioButtonPress(
                                  child: IconButton(
                                    tooltip: 'Clear search',
                                    icon: const Icon(Icons.close, size: 18),
                                    onPressed: () {
                                      _searchController.clear();
                                      setState(() => _query = '');
                                    },
                                  ),
                                ),
                        ),
                        selectionWidthStyle: .tight,
                      ),
                    ),
                    const SizedBox(height: WingSpacing.sm),
                    SingleChildScrollView(
                      key: const ValueKey('library-type-filters'),
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final filter in LibraryFilter.values) ...[
                            if (filter != LibraryFilter.values.first)
                              const SizedBox(width: WingSpacing.xs),
                            StudioButtonPress(
                              child: ChoiceChip(
                                key: ValueKey('library-filter-${filter.name}'),
                                showCheckmark: false,
                                selected: _filter == filter,
                                label: Text(
                                  '${_filterLabel(filter)} (${counts.forFilter(filter)})',
                                ),
                                onSelected: (_) =>
                                    setState(() => _filter = filter),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (observation.profiles.isNotEmpty) ...[
                      const SizedBox(height: WingSpacing.xs),
                      SingleChildScrollView(
                        key: const ValueKey('library-agent-filters'),
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            Builder(
                              builder: (context) {
                                final pill = ProfilePillStyle.resolve(
                                  tokens: tokens,
                                  profileName: null,
                                  selected: _selectedProfile == null,
                                );
                                return StudioButtonPress(
                                  child: ChoiceChip(
                                    key: const ValueKey('library-agent-all'),
                                    showCheckmark: false,
                                    selected: pill.selected,
                                    backgroundColor: pill.background,
                                    selectedColor: pill.background,
                                    side: pill.side,
                                    labelStyle: TextStyle(
                                      fontFamily: WingTypography.sans,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: pill.foreground,
                                    ),
                                    label: const Text('All agents'),
                                    onSelected: (_) => setState(
                                      () => _selectedProfile = null,
                                    ),
                                  ),
                                );
                              },
                            ),
                            for (final profile in observation.profiles) ...[
                              const SizedBox(width: WingSpacing.xs),
                              Builder(
                                builder: (context) {
                                  final isSelected =
                                      _selectedProfile == profile.profileName;
                                  final pill = ProfilePillStyle.resolve(
                                    tokens: tokens,
                                    profileName: profile.profileName,
                                    selected: isSelected,
                                  );
                                  return StudioButtonPress(
                                    child: ChoiceChip(
                                      key: ValueKey(
                                        'library-agent-${profile.profileName}',
                                      ),
                                      showCheckmark: false,
                                      selected: isSelected,
                                      backgroundColor: pill.background,
                                      selectedColor: pill.background,
                                      side: pill.side,
                                      labelStyle: TextStyle(
                                        fontFamily: WingTypography.sans,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: pill.foreground,
                                      ),
                                      avatar: Opacity(
                                        opacity: isSelected ? 1 : .65,
                                        child: _LibraryProfileSquare(
                                          profileName: profile.profileName,
                                          isDefaultProfile:
                                              profile.isDefaultProfile,
                                        ),
                                      ),
                                      label: Text(profile.profileName),
                                      onSelected: (_) => setState(
                                        () => _selectedProfile = isSelected
                                            ? null
                                            : profile.profileName,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: WingSpacing.sm),
                    DecoratedBox(
                      key: const ValueKey('library-coverage-banner'),
                      decoration: BoxDecoration(
                        color: tokens.raised,
                        borderRadius: WingRadius.card,
                        border: Border.all(color: tokens.border),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: WingSpacing.md,
                          vertical: WingSpacing.sm,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 1),
                              child: Icon(
                                Icons.info_outline,
                                size: 16,
                                color: tokens.muted,
                              ),
                            ),
                            const SizedBox(width: WingSpacing.sm),
                            Expanded(
                              child: Text(
                                coverageText,
                                style: tokens.typography.label.copyWith(
                                  color: tokens.muted,
                                  fontWeight: FontWeight.w400,
                                  letterSpacing: 0,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (failureMessage != null) ...[
                      const SizedBox(height: WingSpacing.sm),
                      StudioRetryNotice(
                        key: const ValueKey('library-failure-notice'),
                        message: failureMessage,
                        onRetry: observation.refreshing
                            ? null
                            : () => unawaited(widget.session.refresh()),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (visibleItems.isEmpty && !observation.loading)
              SliverPadding(
                padding: const EdgeInsets.all(WingSpacing.lg),
                sliver: SliverToBoxAdapter(
                  child: Text(
                    observation.items.isEmpty
                        ? 'No images, files, or links found in indexed chats.'
                        : 'No items match the current search or filters.',
                    style: tokens.typography.body.copyWith(color: tokens.muted),
                  ),
                ),
              ),
            if (images.isNotEmpty) ...[
              _sectionHeader(
                context,
                icon: Icons.image_outlined,
                title: 'Images',
              ),
              SliverPadding(
                padding: gutters,
                sliver: SliverGrid(
                  key: const ValueKey('library-images-grid'),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: WingSpacing.sm,
                    mainAxisSpacing: WingSpacing.sm,
                    mainAxisExtent: enlarged ? 240 : 184,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => _LibraryImageTile(
                      item: images[index],
                      session: widget.session,
                      relativeAge: _relativeAge(images[index].updatedAt),
                      onTap: () => _openDetails(images[index]),
                    ),
                    childCount: images.length,
                  ),
                ),
              ),
            ],
            if (files.isNotEmpty) ...[
              _sectionHeader(
                context,
                icon: Icons.description_outlined,
                title: 'Files',
              ),
              _groupedListSliver(
                context,
                key: const ValueKey('library-files-list'),
                items: files,
                enlarged: enlarged,
              ),
            ],
            if (links.isNotEmpty) ...[
              _sectionHeader(context, icon: Icons.link, title: 'Links'),
              _groupedListSliver(
                context,
                key: const ValueKey('library-links-list'),
                items: links,
                enlarged: enlarged,
              ),
            ],
            const SliverPadding(
              padding: EdgeInsets.only(bottom: WingSpacing.xl),
              sliver: SliverToBoxAdapter(
                child: SafeArea(top: false, child: SizedBox.shrink()),
              ),
            ),
          ],
        );
        if (windowLayout.supportsInspector) {
          return _buildThreePaneWorkspace(
            context,
            observation: observation,
            counts: counts,
            visibleItems: visibleItems,
            images: images,
            files: files,
            links: links,
            selectedItem: selectedItem,
            enlarged: enlarged,
            coverageText: coverageText,
            failureMessage: failureMessage,
          );
        }
        if (!twoPane) return masterList;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: windowLayout.masterPaneWidth,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: BorderDirectional(
                    end: BorderSide(color: tokens.border),
                  ),
                ),
                child: masterList,
              ),
            ),
            Expanded(
              child: selectedItem == null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(WingSpacing.xl),
                        child: Text(
                          'Select an item from Library to inspect or open it.',
                          style: tokens.typography.body.copyWith(
                            color: tokens.muted,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : _buildWideDetailPane(context, selectedItem),
            ),
          ],
        );
          },
        ),
      ),
    );
  }

  List<LibraryProfileSummary> _profileFacets(
    WorkspaceLibraryObservation observation,
  ) {
    final byName = <String, LibraryProfileSummary>{
      for (final profile in observation.profiles) profile.profileName: profile,
    };
    for (final item in observation.items) {
      final existing = byName[item.profileName];
      if (existing == null ||
          (!existing.isDefaultProfile && item.isDefaultProfile)) {
        byName[item.profileName] = LibraryProfileSummary(
          profileName: item.profileName,
          isDefaultProfile: item.isDefaultProfile,
        );
      }
    }
    final list = byName.values.toList()
      ..sort((a, b) {
        if (a.isDefaultProfile != b.isDefaultProfile) {
          return a.isDefaultProfile ? -1 : 1;
        }
        return a.profileName.toLowerCase().compareTo(
          b.profileName.toLowerCase(),
        );
      });
    return list;
  }

  Widget _buildThreePaneWorkspace(
    BuildContext context, {
    required WorkspaceLibraryObservation observation,
    required LibraryCounts counts,
    required List<LibraryItem> visibleItems,
    required List<LibraryItem> images,
    required List<LibraryItem> files,
    required List<LibraryItem> links,
    required LibraryItem? selectedItem,
    required bool enlarged,
    required String coverageText,
    required String? failureMessage,
  }) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final profileFacets = _profileFacets(observation);
    final queryScopedAll = observation.filtered(
      filter: LibraryFilter.all,
      profileName: null,
      query: _query,
    );
    final profileCounts = <String, int>{};
    for (final item in queryScopedAll) {
      profileCounts.update(
        item.profileName,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }

    final pane1 = SizedBox(
      key: const ValueKey('library-facets-pane'),
      width: 248,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.raised,
          border: BorderDirectional(end: BorderSide(color: tokens.border)),
        ),
        child: ListView(
          padding: const EdgeInsets.all(WingSpacing.md),
          children: [
            viewportSelection(
              TextField(
                key: const ValueKey('library-search-field'),
                controller: _searchController,
                onChanged: (value) => setState(() => _query = value),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search library',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: _query.isEmpty
                      ? null
                      : StudioButtonPress(
                          child: IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                          ),
                        ),
                ),
                selectionWidthStyle: .tight,
              ),
            ),
            const SizedBox(height: WingSpacing.md),
            Text(
              'COLLECTIONS',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5,
                color: tokens.muted,
              ),
            ),
            const SizedBox(height: WingSpacing.xs),
            for (final filter in LibraryFilter.values)
              _LibraryFacetRow(
                key: ValueKey('library-filter-${filter.name}'),
                icon: Icon(
                  switch (filter) {
                    LibraryFilter.all => Icons.layers_outlined,
                    LibraryFilter.image => Icons.image_outlined,
                    LibraryFilter.file => Icons.description_outlined,
                    LibraryFilter.link => Icons.link,
                  },
                  size: 16,
                  color: _filter == filter ? tokens.accent : tokens.muted,
                ),
                label: _filterLabel(filter),
                count: counts.forFilter(filter),
                selected: _filter == filter,
                onTap: () => setState(() => _filter = filter),
              ),
            if (profileFacets.isNotEmpty) ...[
              const SizedBox(height: WingSpacing.md),
              Text(
                'PROFILES',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                  color: tokens.muted,
                ),
              ),
              const SizedBox(height: WingSpacing.xs),
              _LibraryFacetRow(
                key: const ValueKey('library-agent-all'),
                icon: Icon(
                  Icons.groups_outlined,
                  size: 16,
                  color: _selectedProfile == null
                      ? tokens.accent
                      : tokens.muted,
                ),
                label: 'All profiles',
                count: queryScopedAll.length,
                selected: _selectedProfile == null,
                onTap: () => setState(() => _selectedProfile = null),
              ),
              for (final profile in profileFacets)
                _LibraryFacetRow(
                  key: ValueKey('library-agent-${profile.profileName}'),
                  icon: _LibraryProfileSquare(
                    profileName: profile.profileName,
                    isDefaultProfile: profile.isDefaultProfile,
                    selected: _selectedProfile == profile.profileName,
                  ),
                  label: profile.profileName,
                  count: profileCounts[profile.profileName] ?? 0,
                  selected: _selectedProfile == profile.profileName,
                  onTap: () => setState(
                    () => _selectedProfile =
                        _selectedProfile == profile.profileName
                        ? null
                        : profile.profileName,
                  ),
                ),
            ],
            const SizedBox(height: WingSpacing.lg),
            DecoratedBox(
              key: const ValueKey('library-coverage-banner'),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: WingRadius.card,
                border: Border.all(color: tokens.border),
              ),
              child: Padding(
                padding: const EdgeInsets.all(WingSpacing.sm),
                child: Text(
                  coverageText,
                  style: tokens.typography.label.copyWith(
                    color: tokens.muted,
                    fontWeight: FontWeight.w400,
                    letterSpacing: 0,
                  ),
                ),
              ),
            ),
            if (failureMessage != null) ...[
              const SizedBox(height: WingSpacing.sm),
              StudioRetryNotice(
                key: const ValueKey('library-failure-notice'),
                message: failureMessage,
                onRetry: observation.refreshing
                    ? null
                    : () => unawaited(widget.session.refresh()),
              ),
            ],
          ],
        ),
      ),
    );

    final activeHeading = _selectedProfile == null
        ? _filterLabel(_filter)
        : '${_filterLabel(_filter)} · $_selectedProfile';

    final pane2 = Expanded(
      child: Column(
        key: const ValueKey('library-browser-pane'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 44,
            padding: const EdgeInsets.only(left: WingSpacing.lg, right: 6),
            decoration: BoxDecoration(
              color: tokens.surface,
              border: Border(
                bottom: BorderSide(color: tokens.border.withValues(alpha: 0.7)),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          activeHeading,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: tokens.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${visibleItems.length} ${visibleItems.length == 1 ? 'item' : 'items'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.muted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                AdaptiveInspectorToggleButton(
                  open: _inspectorOpen,
                  onToggle: _toggleInspector,
                  tooltip: _inspectorOpen
                      ? 'Hide item preview'
                      : 'Show item preview',
                ),
              ],
            ),
          ),
          Expanded(
            child: CustomScrollView(
              key: const ValueKey('library-scroll'),
              slivers: [
                if (visibleItems.isEmpty && !observation.loading)
                  SliverPadding(
                    padding: const EdgeInsets.all(WingSpacing.xl),
                    sliver: SliverToBoxAdapter(
                      child: Text(
                        observation.items.isEmpty
                            ? 'No images, files, or links found in indexed chats.'
                            : 'No items match the current search or filters.',
                        style: tokens.typography.body.copyWith(
                          color: tokens.muted,
                        ),
                      ),
                    ),
                  ),
                if (images.isNotEmpty) ...[
                  _sectionHeader(
                    context,
                    icon: Icons.image_outlined,
                    title: 'Images (${images.length})',
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: WingSpacing.lg,
                    ),
                    sliver: SliverGrid(
                      key: const ValueKey('library-images-grid'),
                      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 220,
                        crossAxisSpacing: WingSpacing.sm,
                        mainAxisSpacing: WingSpacing.sm,
                        mainAxisExtent: enlarged ? 240 : 192,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final imageItem = images[index];
                          return _LibraryImageTile(
                            item: imageItem,
                            session: widget.session,
                            relativeAge: _relativeAge(imageItem.updatedAt),
                            selected:
                                selectedItem?.identityKey ==
                                imageItem.identityKey,
                            onTap: () => setState(
                              () => _selectedItemKey = imageItem.identityKey,
                            ),
                            onExpand: () => unawaited(
                              _runPageAction(
                                () => _previewItem(imageItem),
                                offerRetry: true,
                                label: 'Opening preview',
                              ),
                            ),
                          );
                        },
                        childCount: images.length,
                      ),
                    ),
                  ),
                ],
                if (files.isNotEmpty) ...[
                  _sectionHeader(
                    context,
                    icon: Icons.description_outlined,
                    title: 'Files (${files.length})',
                  ),
                  _groupedListSliver(
                    context,
                    key: const ValueKey('library-files-list'),
                    items: files,
                    enlarged: enlarged,
                    selectedKey: selectedItem?.identityKey,
                  ),
                ],
                if (links.isNotEmpty) ...[
                  _sectionHeader(
                    context,
                    icon: Icons.link,
                    title: 'Links (${links.length})',
                  ),
                  _groupedListSliver(
                    context,
                    key: const ValueKey('library-links-list'),
                    items: links,
                    enlarged: enlarged,
                    selectedKey: selectedItem?.identityKey,
                  ),
                ],
                const SliverPadding(
                  padding: EdgeInsets.only(bottom: WingSpacing.xl),
                  sliver: SliverToBoxAdapter(child: SizedBox.shrink()),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return AdaptiveInspectorShortcutScope(
      onToggle: _toggleInspector,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          pane1,
          pane2,
          if (_inspectorOpen)
            AdaptiveInspectorPane(
              key: const ValueKey('library-inspector-pane'),
              title: 'Item preview',
              width: 340,
              onClose: _toggleInspector,
              child: selectedItem == null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(WingSpacing.lg),
                        child: Text(
                          'Select an image, file, or link to inspect its preview and provenance.',
                          style: tokens.typography.body.copyWith(
                            color: tokens.muted,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : _LibraryInspectorBody(
                      key: ValueKey(
                        ('library-inspector-body', selectedItem.identityKey),
                      ),
                      item: selectedItem,
                      session: widget.session,
                      relativeAge: _relativeAge(selectedItem.updatedAt),
                      cachedPreview:
                          _inlinePreviewCache[selectedItem.identityKey],
                      onCachePreview: (preview) {
                        _inlinePreviewCache[selectedItem.identityKey] = preview;
                      },
                      working: _working,
                      onPreview: () => unawaited(
                        _runPageAction(
                          () => _previewItem(selectedItem),
                          offerRetry: true,
                          label: selectedItem.output.kind == ChatOutputKind.link
                              ? 'Opening link'
                              : 'Opening preview',
                        ),
                      ),
                      onDownload: selectedItem.output.path == null
                          ? null
                          : () => unawaited(
                              _runPageAction(
                                () => _downloadAndSaveItem(selectedItem),
                                offerRetry: true,
                                saving: true,
                                label: 'Downloading file',
                              ),
                            ),
                      onOpenSourceMessage: () => unawaited(
                        _runPageAction(
                          () => widget.session.openSourceMessage(selectedItem),
                          label: 'Opening chat',
                        ),
                      ),
                    ),
            ),
        ],
      ),
    );
  }

  Widget _buildWideDetailPane(BuildContext context, LibraryItem item) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final targetText = item.output.path ?? item.output.url ?? '';
    return SingleChildScrollView(
      key: ValueKey(('library-wide-detail', item.identityKey)),
      padding: const EdgeInsets.all(WingSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _LibraryProfileSquare(
                profileName: item.profileName,
                isDefaultProfile: item.isDefaultProfile,
              ),
              const SizedBox(width: WingSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.output.label, style: theme.textTheme.titleLarge),
                    const SizedBox(height: 2),
                    Text(
                      '${item.profileName} · ${item.chatTitle} · ${_relativeAge(item.updatedAt)}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: WingSpacing.md),
          Wrap(
            spacing: WingSpacing.xs,
            runSpacing: WingSpacing.xs,
            children: [
              StudioButtonPress(
                child: IconButton.filledTonal(
                  key: const ValueKey('library-detail-preview'),
                  tooltip: item.output.kind == ChatOutputKind.link
                      ? 'Open link'
                      : 'Open preview',
                  icon: Icon(
                    item.output.kind == ChatOutputKind.link
                        ? Icons.open_in_new
                        : Icons.visibility_outlined,
                  ),
                  onPressed: _working
                      ? null
                      : () => unawaited(
                          _runPageAction(
                            () => _previewItem(item),
                            offerRetry: true,
                            label: item.output.kind == ChatOutputKind.link
                                ? 'Opening link'
                                : 'Opening preview',
                          ),
                        ),
                ),
              ),
              StudioButtonPress(
                child: IconButton.filledTonal(
                  key: const ValueKey('library-detail-source-chat'),
                  tooltip: 'Open in chat',
                  icon: const Icon(Icons.chat_bubble_outline),
                  onPressed: _working
                      ? null
                      : () => unawaited(
                          _runPageAction(
                            () => widget.session.openSourceMessage(item),
                            label: 'Opening chat',
                          ),
                        ),
                ),
              ),
              if (item.output.path != null)
                StudioButtonPress(
                  child: IconButton.filledTonal(
                    key: const ValueKey('library-detail-share'),
                    tooltip: 'Share file',
                    icon: const Icon(Icons.share_outlined),
                    onPressed: _working
                        ? null
                        : () => unawaited(
                            _runPageAction(
                              () => widget.session.shareItem(item),
                              offerRetry: true,
                              label: 'Sharing file',
                            ),
                          ),
                  ),
                ),
              if (targetText.isNotEmpty)
                StudioButtonPress(
                  child: IconButton.filledTonal(
                    key: const ValueKey('library-detail-copy'),
                    tooltip: item.output.kind == ChatOutputKind.link
                        ? 'Copy link'
                        : 'Copy path',
                    icon: const Icon(Icons.copy_outlined),
                    onPressed: () {
                      unawaited(
                        Clipboard.setData(ClipboardData(text: targetText)),
                      );
                    },
                  ),
                ),
            ],
          ),
          if (targetText.isNotEmpty) ...[
            const SizedBox(height: WingSpacing.lg),
            Container(
              padding: const EdgeInsets.all(WingSpacing.md),
              decoration: BoxDecoration(
                color: tokens.raised,
                borderRadius: WingRadius.card,
                border: Border.all(color: tokens.border),
              ),
              child: viewportSelection(
                SelectableText(
                  targetText,
                  style: tokens.typography.body.copyWith(
                    fontFamily: 'monospace',
                    fontSize: 13,
                  ),
                  selectionWidthStyle: .tight,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sectionHeader(
    BuildContext context, {
    required IconData icon,
    required String title,
  }) {
    final tokens = WingTokens.of(context);
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(
        WingSpacing.lg,
        WingSpacing.md,
        WingSpacing.lg,
        WingSpacing.xs,
      ),
      sliver: SliverToBoxAdapter(
        child: Semantics(
          header: true,
          child: Row(
            children: [
              Icon(icon, size: 16, color: tokens.muted),
              const SizedBox(width: WingSpacing.sm),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.typography.label.copyWith(color: tokens.muted),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _groupedListSliver(
    BuildContext context, {
    required Key key,
    required List<LibraryItem> items,
    required bool enlarged,
    (String, String, String)? selectedKey,
  }) {
    final tokens = WingTokens.of(context);
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: WingSpacing.lg),
      sliver: DecoratedSliver(
        decoration: BoxDecoration(
          color: tokens.raised,
          borderRadius: WingRadius.card,
          border: Border.all(color: tokens.border),
        ),
        sliver: SliverList.separated(
          key: key,
          itemCount: items.length,
          separatorBuilder: (_, _) => Divider(
            height: 1,
            indent: WingSpacing.sm,
            endIndent: WingSpacing.sm,
            color: tokens.border,
          ),
          itemBuilder: (context, index) => _LibraryListItemRow(
            item: items[index],
            relativeAge: _relativeAge(items[index].updatedAt),
            enlarged: enlarged,
            selected: selectedKey == items[index].identityKey,
            onTap: () => _openDetails(items[index]),
          ),
        ),
      ),
    );
  }

  String _filterLabel(LibraryFilter filter) => switch (filter) {
    LibraryFilter.all => 'All',
    LibraryFilter.image => 'Images',
    LibraryFilter.file => 'Files',
    LibraryFilter.link => 'Links',
  };
}

class _LibraryProfileSquare extends StatelessWidget {
  const _LibraryProfileSquare({
    required this.profileName,
    required this.isDefaultProfile,
    this.selected = false,
  });

  final String profileName;
  final bool isDefaultProfile;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final color = desktopProfileColor(profileName) ?? tokens.muted;
    final initial = profileName.trim().isEmpty
        ? '?'
        : profileName.trim().characters.first.toUpperCase();
    return ExcludeSemantics(
      child: Container(
        width: 20,
        height: 20,
        decoration: BoxDecoration(
          color: color.withValues(alpha: selected ? .30 : .22),
          borderRadius: BorderRadius.circular(3),
        ),
        foregroundDecoration: selected
            ? BoxDecoration(
                border: Border.all(
                  color: color,
                  width: 1.5,
                  strokeAlign: BorderSide.strokeAlignOutside,
                ),
                borderRadius: BorderRadius.circular(3),
              )
            : null,
        child: Center(
          child: isDefaultProfile
              ? Icon(Icons.home_outlined, size: 14, color: color)
              : Text(
                  initial,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    color: color,
                    fontSize: 9,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
      ),
    );
  }
}

class _LibraryAgentBadge extends StatelessWidget {
  const _LibraryAgentBadge({
    required this.profileName,
    required this.isDefaultProfile,
  });

  final String profileName;
  final bool isDefaultProfile;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _LibraryProfileSquare(
          profileName: profileName,
          isDefaultProfile: isDefaultProfile,
        ),
        const SizedBox(width: WingSpacing.xs),
        Flexible(
          child: Text(
            profileName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tokens.typography.label.copyWith(color: tokens.muted),
          ),
        ),
      ],
    );
  }
}

class _LibraryImageTile extends StatefulWidget {
  const _LibraryImageTile({
    required this.item,
    required this.session,
    required this.relativeAge,
    required this.onTap,
    this.selected = false,
    this.onExpand,
  });

  final LibraryItem item;
  final WorkspaceLibrarySession session;
  final String relativeAge;
  final VoidCallback onTap;
  final bool selected;
  final VoidCallback? onExpand;

  @override
  State<_LibraryImageTile> createState() => _LibraryImageTileState();
}

class _LibraryImageTileState extends State<_LibraryImageTile> {
  late Future<Uint8List?> _thumbnailFuture;

  @override
  void initState() {
    super.initState();
    _thumbnailFuture = widget.session.loadThumbnailBytes(widget.item);
  }

  @override
  void didUpdateWidget(_LibraryImageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.identityKey != widget.item.identityKey ||
        !identical(oldWidget.session, widget.session)) {
      _thumbnailFuture = widget.session.loadThumbnailBytes(widget.item);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final decodeSize = (200 * ratio).ceil();
    final item = widget.item;

    Widget placeholder() => ColoredBox(
      color: tokens.surface,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.image_outlined, size: 28, color: tokens.muted),
            const SizedBox(height: WingSpacing.xs),
            Text(
              item.extensionBadge,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tokens.typography.mono.copyWith(
                fontSize: 11,
                color: tokens.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );

    return Material(
      key: ValueKey(('library-item', item.identityKey)),
      color: widget.selected
          ? tokens.accent.withValues(alpha: 0.08)
          : tokens.raised,
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.card,
        side: BorderSide(
          color: widget.selected ? tokens.accent : tokens.border,
          width: widget.selected ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          StudioButtonPress(
            child: InkWell(
              onTap: widget.onTap,
              onDoubleTap: widget.onExpand,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: FutureBuilder<Uint8List?>(
                      future: _thumbnailFuture,
                      builder: (context, snapshot) {
                        final bytes = snapshot.data;
                        if (bytes == null || bytes.isEmpty) {
                          return placeholder();
                        }
                        return Image(
                          image: ResizeImage(
                            MemoryImage(bytes),
                            width: decodeSize,
                            height: decodeSize,
                            policy: ResizeImagePolicy.fit,
                          ),
                          fit: BoxFit.cover,
                          semanticLabel: item.output.label,
                          errorBuilder: (_, _, _) => placeholder(),
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(WingSpacing.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          item.output.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tokens.typography.section.copyWith(
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: WingSpacing.xs),
                        Row(
                          children: [
                            Expanded(
                              child: _LibraryAgentBadge(
                                profileName: item.profileName,
                                isDefaultProfile: item.isDefaultProfile,
                              ),
                            ),
                            const SizedBox(width: WingSpacing.xs),
                            Text(
                              widget.relativeAge,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tokens.typography.label.copyWith(
                                color: tokens.muted,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (widget.onExpand != null)
            Positioned(
              top: 6,
              right: 6,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.surface.withValues(alpha: 0.86),
                  borderRadius: WingRadius.control,
                  border: Border.all(
                    color: tokens.border.withValues(alpha: 0.8),
                  ),
                ),
                child: StudioButtonPress(
                  child: IconButton(
                    key: ValueKey(('library-image-expand', item.identityKey)),
                    tooltip: 'Open lightbox',
                    icon: const Icon(Icons.open_in_full, size: 15),
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 28,
                      height: 28,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: widget.onExpand,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LibraryListItemRow extends StatelessWidget {
  const _LibraryListItemRow({
    required this.item,
    required this.relativeAge,
    required this.enlarged,
    this.selected = false,
    required this.onTap,
  });

  final LibraryItem item;
  final String relativeAge;
  final bool enlarged;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final badge = DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: WingRadius.control,
        border: Border.all(color: tokens.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: WingSpacing.sm,
          vertical: WingSpacing.xs,
        ),
        child: Text(
          item.extensionBadge,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: tokens.typography.mono.copyWith(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: tokens.accent,
          ),
        ),
      ),
    );

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          item.output.label,
          maxLines: enlarged ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: tokens.typography.section.copyWith(fontSize: 15),
        ),
        const SizedBox(height: 2),
        Text(
          item.chatTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: tokens.typography.label.copyWith(color: tokens.muted),
        ),
        const SizedBox(height: 2),
        Text(
          item.output.target,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: tokens.typography.mono.copyWith(
            fontSize: 12,
            color: tokens.muted,
          ),
        ),
        const SizedBox(height: WingSpacing.xs),
        Wrap(
          spacing: WingSpacing.sm,
          runSpacing: WingSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _LibraryAgentBadge(
              profileName: item.profileName,
              isDefaultProfile: item.isDefaultProfile,
            ),
            Text(
              relativeAge,
              style: tokens.typography.label.copyWith(
                color: tokens.muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ],
    );

    return Material(
      color: selected ? tokens.accent.withValues(alpha: 0.10) : Colors.transparent,
      child: StudioButtonPress(
        child: InkWell(
          key: ValueKey(('library-item', item.identityKey)),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(WingSpacing.md),
            child: enlarged
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      badge,
                      const SizedBox(height: WingSpacing.xs),
                      details,
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      badge,
                      const SizedBox(width: WingSpacing.md),
                      Expanded(child: details),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _LibraryItemSheet extends StatefulWidget {
  const _LibraryItemSheet({
    required this.item,
    required this.relativeAge,
    required this.onPreview,
    required this.onOpenSourceMessage,
    required this.onShare,
  });

  final LibraryItem item;
  final String relativeAge;
  final VoidCallback onPreview;
  final VoidCallback onOpenSourceMessage;
  final Future<void> Function()? onShare;

  @override
  State<_LibraryItemSheet> createState() => _LibraryItemSheetState();
}

class _LibraryItemSheetState extends State<_LibraryItemSheet> {
  bool _sharing = false;
  bool _copied = false;
  String? _error;
  Timer? _copyTimer;

  @override
  void dispose() {
    _copyTimer?.cancel();
    super.dispose();
  }

  Future<void> _handleShare() async {
    final share = widget.onShare;
    if (_sharing || share == null) return;
    setState(() {
      _sharing = true;
      _error = null;
    });
    try {
      await share();
    } catch (error) {
      if (mounted) {
        setState(() => _error = fileOpenErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _handleCopy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.item.output.target));
      if (!mounted) return;
      _copyTimer?.cancel();
      setState(() {
        _copied = true;
        _error = null;
      });
      _copyTimer = Timer(const Duration(milliseconds: 1600), () {
        if (mounted) setState(() => _copied = false);
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not copy this path. Try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final item = widget.item;
    final isLink = item.output.kind == ChatOutputKind.link;
    final copyLabel = item.output.path != null ? 'Copy path' : 'Copy link';
    final previewLabel = isLink ? 'Open link' : 'Preview';

    return StudioLoadingFrame(
      child: StudioPageLoading(
        active: _sharing,
        label: 'Preparing share',
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              WingSpacing.lg,
              WingSpacing.sm,
              WingSpacing.lg,
              WingSpacing.lg,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WingModalHeader(
                  title: Text(
                    item.output.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onClose: () => Navigator.of(context).pop(),
                  closeLabel: 'Close item details',
                ),
                const SizedBox(height: WingSpacing.sm),
                Wrap(
                  spacing: WingSpacing.sm,
                  runSpacing: WingSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: tokens.surface,
                        borderRadius: WingRadius.control,
                        border: Border.all(color: tokens.border),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: WingSpacing.sm,
                          vertical: 2,
                        ),
                        child: Text(
                          item.extensionBadge,
                          style: tokens.typography.mono.copyWith(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: tokens.accent,
                          ),
                        ),
                      ),
                    ),
                    _LibraryAgentBadge(
                      profileName: item.profileName,
                      isDefaultProfile: item.isDefaultProfile,
                    ),
                    Text(
                      widget.relativeAge,
                      style: tokens.typography.label.copyWith(
                        color: tokens.muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: WingSpacing.sm),
                Text(
                  item.chatTitle,
                  style: tokens.typography.body.copyWith(color: tokens.muted),
                ),
                const SizedBox(height: WingSpacing.sm),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    borderRadius: WingRadius.card,
                    border: Border.all(color: tokens.border),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(WingSpacing.md),
                    child: viewportSelection(
                      SelectableText(
                        item.output.target,
                        style: tokens.typography.mono.copyWith(
                          color: tokens.onSurface,
                        ),
                        selectionWidthStyle: .tight,
                      ),
                    ),
                  ),
                ),
                if (_error case final error?) ...[
                  const SizedBox(height: WingSpacing.sm),
                  StudioError(error),
                ],
                if (_copied) ...[
                  const SizedBox(height: WingSpacing.xs),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      'Copied',
                      style: tokens.typography.label.copyWith(
                        color: tokens.accent,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: WingSpacing.md),
                Wrap(
                  spacing: WingSpacing.sm,
                  runSpacing: WingSpacing.sm,
                  children: [
                    StudioButtonPress(
                      child: IconButton.outlined(
                        key: const ValueKey('library-action-preview'),
                        tooltip: previewLabel,
                        onPressed: _sharing ? null : widget.onPreview,
                        constraints: const BoxConstraints.tightFor(
                          width: 48,
                          height: 48,
                        ),
                        icon: const Icon(Icons.visibility_outlined),
                      ),
                    ),
                    StudioButtonPress(
                      child: IconButton.outlined(
                        key: const ValueKey('library-action-source'),
                        tooltip: 'Go to source message',
                        onPressed: _sharing ? null : widget.onOpenSourceMessage,
                        constraints: const BoxConstraints.tightFor(
                          width: 48,
                          height: 48,
                        ),
                        icon: const Icon(Icons.chat_bubble_outline),
                      ),
                    ),
                    if (widget.onShare != null)
                      StudioButtonPress(
                        child: IconButton.outlined(
                          key: const ValueKey('library-action-share'),
                          tooltip: 'Share',
                          onPressed: _sharing ? null : _handleShare,
                          constraints: const BoxConstraints.tightFor(
                            width: 48,
                            height: 48,
                          ),
                          icon: const Icon(Icons.share_outlined),
                        ),
                      ),
                    StudioButtonPress(
                      child: IconButton.outlined(
                        key: const ValueKey('library-action-copy'),
                        tooltip: copyLabel,
                        onPressed: _handleCopy,
                        constraints: const BoxConstraints.tightFor(
                          width: 48,
                          height: 48,
                        ),
                        icon: Icon(
                          _copied ? Icons.check : Icons.copy_outlined,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LibraryFacetRow extends StatelessWidget {
  const _LibraryFacetRow({
    super.key,
    required this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final Widget icon;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected
            ? tokens.accent.withValues(alpha: 0.14)
            : Colors.transparent,
        borderRadius: WingRadius.control,
        clipBehavior: Clip.antiAlias,
        child: StudioButtonPress(
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  icon,
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: selected ? tokens.accent : tokens.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: selected ? tokens.accent : tokens.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LibraryInspectorBody extends StatefulWidget {
  const _LibraryInspectorBody({
    super.key,
    required this.item,
    required this.session,
    required this.relativeAge,
    required this.cachedPreview,
    required this.onCachePreview,
    required this.working,
    required this.onPreview,
    required this.onDownload,
    required this.onOpenSourceMessage,
  });

  final LibraryItem item;
  final WorkspaceLibrarySession session;
  final String relativeAge;
  final OutputPreview? cachedPreview;
  final ValueChanged<OutputPreview> onCachePreview;
  final bool working;
  final VoidCallback onPreview;
  final VoidCallback? onDownload;
  final VoidCallback onOpenSourceMessage;

  @override
  State<_LibraryInspectorBody> createState() => _LibraryInspectorBodyState();
}

class _LibraryInspectorBodyState extends State<_LibraryInspectorBody> {
  OutputPreview? _filePreview;
  bool _loadingFilePreview = false;
  String? _filePreviewError;

  Uint8List? _imageBytes;
  bool _loadingImage = false;
  ({int width, int height})? _imageDimensions;
  ImageStream? _imageStream;
  ImageStreamListener? _imageStreamListener;

  bool _copied = false;
  Timer? _copyTimer;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _initForItem();
  }

  @override
  void didUpdateWidget(_LibraryInspectorBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.identityKey != widget.item.identityKey ||
        !identical(oldWidget.session, widget.session)) {
      _loadGeneration++;
      _copied = false;
      _copyTimer?.cancel();
      _clearImageStream();
      _initForItem();
    }
  }

  @override
  void dispose() {
    _loadGeneration++;
    _copyTimer?.cancel();
    _clearImageStream();
    super.dispose();
  }

  void _clearImageStream() {
    if (_imageStream != null && _imageStreamListener != null) {
      _imageStream!.removeListener(_imageStreamListener!);
    }
    _imageStream = null;
    _imageStreamListener = null;
  }

  void _resolveImageDimensions(Uint8List bytes, int generation) {
    _clearImageStream();
    final stream = MemoryImage(bytes).resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (info, _) {
        if (!mounted || generation != _loadGeneration) return;
        final width = info.image.width;
        final height = info.image.height;
        if (_imageDimensions?.width != width ||
            _imageDimensions?.height != height) {
          setState(() => _imageDimensions = (width: width, height: height));
        }
      },
      onError: (_, _) {},
    );
    _imageStream = stream;
    _imageStreamListener = listener;
    stream.addListener(listener);
  }

  void _initForItem() {
    _filePreview = widget.cachedPreview;
    _loadingFilePreview = false;
    _filePreviewError = null;
    _imageBytes = null;
    _loadingImage = false;
    _imageDimensions = null;

    final kind = widget.item.output.kind;
    if (kind == ChatOutputKind.file &&
        widget.item.output.path != null &&
        _filePreview == null) {
      unawaited(_loadFilePreview());
    } else if (kind == ChatOutputKind.image) {
      unawaited(_loadImagePreview());
    }
  }

  Future<void> _loadFilePreview() async {
    final generation = _loadGeneration;
    setState(() {
      _loadingFilePreview = true;
      _filePreviewError = null;
    });
    try {
      final prepared = await widget.session.prepare(widget.item);
      if (!mounted || generation != _loadGeneration) return;
      widget.onCachePreview(prepared);
      setState(() {
        _filePreview = prepared;
        _loadingFilePreview = false;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _filePreviewError = fileOpenErrorMessage(error);
        _loadingFilePreview = false;
      });
    }
  }

  Future<void> _loadImagePreview() async {
    final generation = _loadGeneration;
    setState(() => _loadingImage = true);
    try {
      final bytes = await widget.session.loadThumbnailBytes(widget.item);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _imageBytes = bytes;
        _loadingImage = false;
      });
      if (bytes != null && bytes.isNotEmpty) {
        _resolveImageDimensions(bytes, generation);
      }
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _loadingImage = false);
    }
  }

  Future<void> _copyTarget(String text) async {
    if (text.isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      _copyTimer?.cancel();
      setState(() => _copied = true);
      _copyTimer = Timer(const Duration(milliseconds: 1600), () {
        if (mounted) setState(() => _copied = false);
      });
    } catch (_) {
      // Ignore clipboard write failure in headless environments.
    }
  }

  String _formatDate(BuildContext context, DateTime date) {
    final local = date.toLocal();
    return '${MaterialLocalizations.of(context).formatMediumDate(local)}, '
        '${TimeOfDay.fromDateTime(local).format(context)}';
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _linkDomain(String? rawUrl) {
    if (rawUrl == null || rawUrl.isEmpty) return '';
    final host = Uri.tryParse(rawUrl)?.host ?? '';
    return host.startsWith('www.') ? host.substring(4) : host;
  }

  String _snippetText(String raw) {
    const maxLines = 22;
    const maxChars = 1400;
    var text = raw;
    var clipped = false;
    final lines = text.split('\n');
    if (lines.length > maxLines) {
      text = lines.take(maxLines).join('\n');
      clipped = true;
    }
    if (text.length > maxChars) {
      text = text.substring(0, maxChars);
      clipped = true;
    }
    return clipped ? '$text\n…' : text;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final item = widget.item;
    final kind = item.output.kind;
    final targetText = item.output.path ?? item.output.url ?? '';
    final domain = kind == ChatOutputKind.link
        ? _linkDomain(item.output.url)
        : '';

    final actions = <Widget>[
      if (kind == ChatOutputKind.image) ...[
        StudioButtonPress(
          child: IconButton.filledTonal(
            key: const ValueKey('library-inspector-lightbox'),
            tooltip: 'Open lightbox',
            icon: const Icon(Icons.open_in_full, size: 18),
            onPressed: widget.working ? null : widget.onPreview,
          ),
        ),
        if (widget.onDownload != null)
          StudioButtonPress(
            child: IconButton.filledTonal(
              key: const ValueKey('library-inspector-download'),
              tooltip: 'Download image',
              icon: const Icon(Icons.download_outlined, size: 18),
              onPressed: widget.working ? null : widget.onDownload,
            ),
          ),
        StudioButtonPress(
          child: IconButton.filledTonal(
            key: const ValueKey('library-inspector-source-chat'),
            tooltip: 'Open originating chat',
            icon: const Icon(Icons.chat_bubble_outline, size: 18),
            onPressed: widget.working ? null : widget.onOpenSourceMessage,
          ),
        ),
      ] else if (kind == ChatOutputKind.file) ...[
        if (targetText.isNotEmpty)
          StudioButtonPress(
            child: IconButton.filledTonal(
              key: const ValueKey('library-inspector-copy'),
              tooltip: _copied ? 'Copied path' : 'Copy path',
              icon: Icon(_copied ? Icons.check : Icons.copy_outlined, size: 18),
              onPressed: () => unawaited(_copyTarget(targetText)),
            ),
          ),
        if (widget.onDownload != null)
          StudioButtonPress(
            child: IconButton.filledTonal(
              key: const ValueKey('library-inspector-download'),
              tooltip: 'Download file',
              icon: const Icon(Icons.download_outlined, size: 18),
              onPressed: widget.working ? null : widget.onDownload,
            ),
          ),
        StudioButtonPress(
          child: IconButton.filledTonal(
            key: const ValueKey('library-inspector-preview'),
            tooltip: 'Open preview',
            icon: const Icon(Icons.visibility_outlined, size: 18),
            onPressed: widget.working ? null : widget.onPreview,
          ),
        ),
        StudioButtonPress(
          child: IconButton.filledTonal(
            key: const ValueKey('library-inspector-source-chat'),
            tooltip: 'Open originating chat',
            icon: const Icon(Icons.chat_bubble_outline, size: 18),
            onPressed: widget.working ? null : widget.onOpenSourceMessage,
          ),
        ),
      ] else ...[
        if (targetText.isNotEmpty)
          StudioButtonPress(
            child: IconButton.filledTonal(
              key: const ValueKey('library-inspector-copy'),
              tooltip: _copied ? 'Copied URL' : 'Copy URL',
              icon: Icon(_copied ? Icons.check : Icons.copy_outlined, size: 18),
              onPressed: () => unawaited(_copyTarget(targetText)),
            ),
          ),
        StudioButtonPress(
          child: IconButton.filledTonal(
            key: const ValueKey('library-inspector-open-external'),
            tooltip: 'Open external',
            icon: const Icon(Icons.open_in_new, size: 18),
            onPressed: widget.working ? null : widget.onPreview,
          ),
        ),
        StudioButtonPress(
          child: IconButton.filledTonal(
            key: const ValueKey('library-inspector-source-chat'),
            tooltip: 'Open originating chat',
            icon: const Icon(Icons.chat_bubble_outline, size: 18),
            onPressed: widget.working ? null : widget.onOpenSourceMessage,
          ),
        ),
      ],
    ];

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: WingRadius.control,
                border: Border.all(color: tokens.border),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                child: Text(
                  item.extensionBadge,
                  style: tokens.typography.mono.copyWith(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.accent,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                item.output.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: tokens.onSurface,
                ),
              ),
            ),
          ],
        ),
        if (kind == ChatOutputKind.link && domain.isNotEmpty) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              key: const ValueKey('library-inspector-domain-pill'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: tokens.accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: tokens.accent.withValues(alpha: 0.35),
                ),
              ),
              child: Text(
                domain,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: tokens.accent,
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(spacing: 6, runSpacing: 6, children: actions),
        const SizedBox(height: 16),
        if (kind == ChatOutputKind.image) ...[
          AdaptiveInspectorSection(
            title: 'Preview',
            child: _buildImagePreviewBox(context, tokens, item),
          ),
          const SizedBox(height: 16),
        ],
        if (kind == ChatOutputKind.file) ...[
          AdaptiveInspectorSection(
            title: 'Inline preview',
            trailing: _filePreviewError != null
                ? StudioButtonPress(
                    child: IconButton(
                      tooltip: 'Retry preview',
                      icon: const Icon(Icons.refresh, size: 16),
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(
                        width: 28,
                        height: 28,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: _loadingFilePreview
                          ? null
                          : () => unawaited(_loadFilePreview()),
                    ),
                  )
                : null,
            child: _buildFileInlinePreview(context, tokens),
          ),
          const SizedBox(height: 16),
        ],
        if (kind == ChatOutputKind.link && targetText.isNotEmpty) ...[
          AdaptiveInspectorSection(
            title: 'URL',
            child: AdaptiveInspectorCard(
              key: const ValueKey('library-inspector-link-url'),
              padding: const EdgeInsets.all(10),
              child: viewportSelection(
                SelectableText(
                  targetText,
                  style: tokens.typography.mono.copyWith(
                    fontSize: 12,
                    height: 1.35,
                    color: tokens.onSurface,
                  ),
                  selectionWidthStyle: .tight,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (kind == ChatOutputKind.file && targetText.isNotEmpty) ...[
          AdaptiveInspectorSection(
            title: 'Path',
            child: AdaptiveInspectorCard(
              key: const ValueKey('library-inspector-file-path'),
              padding: const EdgeInsets.all(10),
              child: viewportSelection(
                SelectableText(
                  targetText,
                  style: tokens.typography.mono.copyWith(
                    fontSize: 12,
                    height: 1.35,
                    color: tokens.onSurface,
                  ),
                  selectionWidthStyle: .tight,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        AdaptiveInspectorSection(
          title: 'Details',
          child: AdaptiveInspectorCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (kind == ChatOutputKind.image && _imageDimensions != null)
                  AdaptiveInspectorKeyValue(
                    label: 'Dimensions',
                    value:
                        '${_imageDimensions!.width} × ${_imageDimensions!.height} px',
                    monospace: true,
                  ),
                if (kind == ChatOutputKind.image && _imageBytes != null)
                  AdaptiveInspectorKeyValue(
                    label: 'Size',
                    value: _formatBytes(_imageBytes!.length),
                    monospace: true,
                  ),
                if (kind == ChatOutputKind.file && _filePreview?.text != null)
                  AdaptiveInspectorKeyValue(
                    label: 'Preview size',
                    value: _formatBytes(
                      utf8.encode(_filePreview!.text!.text).length,
                    ),
                    monospace: true,
                  ),
                if (kind == ChatOutputKind.link && domain.isNotEmpty)
                  AdaptiveInspectorKeyValue(label: 'Domain', value: domain),
                if (kind != ChatOutputKind.link)
                  AdaptiveInspectorKeyValue(
                    label: 'Type',
                    value:
                        _filePreview?.text?.mimeType.isNotEmpty == true
                        ? _filePreview!.text!.mimeType
                        : item.extensionBadge,
                  ),
                AdaptiveInspectorKeyValue(
                  label: 'Profile',
                  value: item.profileName,
                ),
                AdaptiveInspectorKeyValue(
                  label: 'Updated',
                  value:
                      '${widget.relativeAge} · ${_formatDate(context, item.updatedAt)}',
                  showDivider: false,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        AdaptiveInspectorSection(
          title: 'Originating chat',
          child: Material(
            key: const ValueKey('library-inspector-provenance-card'),
            color: tokens.surface,
            shape: RoundedRectangleBorder(
              borderRadius: WingRadius.control,
              side: BorderSide(color: tokens.border.withValues(alpha: 0.7)),
            ),
            clipBehavior: Clip.antiAlias,
            child: StudioButtonPress(
              child: InkWell(
                onTap: widget.working ? null : widget.onOpenSourceMessage,
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    children: [
                      _LibraryProfileSquare(
                        profileName: item.profileName,
                        isDefaultProfile: item.isDefaultProfile,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.chatTitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: tokens.onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${item.profileName} · ${widget.relativeAge}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right, size: 18, color: tokens.muted),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildImagePreviewBox(
    BuildContext context,
    WingTokens tokens,
    LibraryItem item,
  ) {
    Widget content;
    if (_loadingImage) {
      content = Center(
        child: SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: tokens.accent,
            value: MediaQuery.disableAnimationsOf(context) ? 0.75 : null,
          ),
        ),
      );
    } else if (_imageBytes != null && _imageBytes!.isNotEmpty) {
      content = Image.memory(
        _imageBytes!,
        fit: BoxFit.contain,
        semanticLabel: item.output.label,
      );
    } else {
      content = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.image_outlined, size: 28, color: tokens.muted),
            const SizedBox(height: 4),
            Text(
              item.extensionBadge,
              style: tokens.typography.mono.copyWith(
                fontSize: 11,
                color: tokens.muted,
              ),
            ),
          ],
        ),
      );
    }

    return Material(
      key: const ValueKey('library-inspector-image-preview'),
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.control,
        side: BorderSide(color: tokens.border.withValues(alpha: 0.7)),
      ),
      clipBehavior: Clip.antiAlias,
      child: StudioButtonPress(
        child: InkWell(
          onTap: widget.working ? null : widget.onPreview,
          child: SizedBox(height: 180, child: content),
        ),
      ),
    );
  }

  Widget _buildFileInlinePreview(BuildContext context, WingTokens tokens) {
    final theme = Theme.of(context);
    if (_loadingFilePreview) {
      return AdaptiveInspectorCard(
        key: const ValueKey('library-inspector-file-loading'),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: tokens.accent,
                value: MediaQuery.disableAnimationsOf(context) ? 0.75 : null,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Loading preview…',
                style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
              ),
            ),
          ],
        ),
      );
    }
    if (_filePreviewError != null) {
      return AdaptiveInspectorCard(
        child: Text(
          _filePreviewError!,
          style: theme.textTheme.bodySmall?.copyWith(color: tokens.danger),
        ),
      );
    }
    final preview = _filePreview;
    if (preview == null) {
      return AdaptiveInspectorCard(
        child: Text(
          'Open preview to view this file.',
          style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
        ),
      );
    }
    if (preview.kind == OutputPreviewKind.html) {
      return AdaptiveInspectorCard(
        child: Text(
          'HTML document — open full preview to render.',
          style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
        ),
      );
    }
    if (preview.isPdf) {
      return AdaptiveInspectorCard(
        child: Text(
          'PDF document — open full preview to read pages.',
          style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
        ),
      );
    }
    final textPreview = preview.text;
    if (textPreview == null || textPreview.binary) {
      return AdaptiveInspectorCard(
        child: Text(
          'Binary file — download or open in a compatible app.',
          style: theme.textTheme.bodySmall?.copyWith(color: tokens.muted),
        ),
      );
    }
    return AdaptiveInspectorCard(
      key: const ValueKey('library-inspector-file-snippet'),
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (textPreview.truncated) ...[
            Text(
              'Shortened preview',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 11,
                color: tokens.muted,
              ),
            ),
            const SizedBox(height: 4),
          ],
          viewportSelection(
            SelectableText(
              _snippetText(textPreview.text),
              style: tokens.typography.mono.copyWith(
                fontSize: 11.5,
                height: 1.4,
                color: tokens.onSurface,
              ),
              selectionWidthStyle: .tight,
            ),
          ),
        ],
      ),
    );
  }
}

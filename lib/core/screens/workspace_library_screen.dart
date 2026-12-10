import 'dart:async';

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
  String? _workingLabel;

  bool get _working => _workingLabel != null;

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

  void _showError(BuildContext context, Object error, {VoidCallback? onRetry}) {
    if (!context.mounted) return;
    final message = fileOpenErrorMessage(error);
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
          onRetry: offerRetry && canRetryFileOpen(error)
              ? () => unawaited(
                  _runPageAction(action, offerRetry: true, label: label),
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
                    () => deliveryError = action == _LibraryFileAction.play
                        ? 'This media could not be played on this device.'
                        : fileOpenErrorMessage(error),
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
                            StudioButtonPress(
                              child: ChoiceChip(
                                key: const ValueKey('library-agent-all'),
                                showCheckmark: false,
                                selected: _selectedProfile == null,
                                label: const Text('All agents'),
                                onSelected: (_) =>
                                    setState(() => _selectedProfile = null),
                              ),
                            ),
                            for (final profile in observation.profiles) ...[
                              const SizedBox(width: WingSpacing.xs),
                              StudioButtonPress(
                                child: ChoiceChip(
                                  key: ValueKey(
                                    'library-agent-${profile.profileName}',
                                  ),
                                  showCheckmark: false,
                                  selected:
                                      _selectedProfile == profile.profileName,
                                  avatar: _LibraryProfileSquare(
                                    profileName: profile.profileName,
                                    isDefaultProfile: profile.isDefaultProfile,
                                    selected:
                                        _selectedProfile == profile.profileName,
                                  ),
                                  label: Text(profile.profileName),
                                  onSelected: (_) => setState(
                                    () => _selectedProfile =
                                        _selectedProfile == profile.profileName
                                        ? null
                                        : profile.profileName,
                                  ),
                                ),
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
  });

  final LibraryItem item;
  final WorkspaceLibrarySession session;
  final String relativeAge;
  final VoidCallback onTap;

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
      color: tokens.raised,
      shape: RoundedRectangleBorder(
        borderRadius: WingRadius.card,
        side: BorderSide(color: tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: StudioButtonPress(
        child: InkWell(
          onTap: widget.onTap,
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
                      style: tokens.typography.section.copyWith(fontSize: 14),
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
                            fontFeatures: const [FontFeature.tabularFigures()],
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
    );
  }
}

class _LibraryListItemRow extends StatelessWidget {
  const _LibraryListItemRow({
    required this.item,
    required this.relativeAge,
    required this.enlarged,
    required this.onTap,
  });

  final LibraryItem item;
  final String relativeAge;
  final bool enlarged;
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

    return StudioButtonPress(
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

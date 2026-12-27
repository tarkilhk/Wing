import 'dart:typed_data';
import 'dart:ui' show BoxWidthStyle, FontFeature;

import 'package:flutter/material.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';

import '../models/shared_draft.dart';
import '../services/shared_draft_session.dart';
import '../widgets/chat_image_preview.dart';
import '../widgets/selection_viewport.dart';
import '../widgets/studio_error.dart';
import '../widgets/studio_form_actions.dart';
import '../widgets/studio_select.dart';
import '../widgets/studio_selection_tile.dart';
import '../widgets/wing_app_bar.dart';

Future<bool> reviewSharedDraft(
  BuildContext context, {
  required SharedDraftSession session,
  required SharedDraftOffer offer,
}) async =>
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => _SharedDraftReview(session: session, offer: offer),
      ),
    ) ??
    false;

class _SharedDraftReview extends StatefulWidget {
  const _SharedDraftReview({required this.session, required this.offer});
  final SharedDraftSession session;
  final SharedDraftOffer offer;

  @override
  State<_SharedDraftReview> createState() => _SharedDraftReviewState();
}

class _SharedDraftReviewState extends State<_SharedDraftReview> {
  static const int _collapsedPhotoLimit = 8;
  static const int _collapsedFileLimit = 3;

  final Map<int, Future<Uint8List?>> _previewFutures = {};
  bool _photosExpanded = false;
  bool _filesExpanded = false;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_changed);
  }

  @override
  void dispose() {
    widget.session.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<Uint8List?> _previewFor(SharedDraftFile file) =>
      _previewFutures.putIfAbsent(
        file.index,
        () => widget.session.readImagePreview(widget.offer, file),
      );

  Future<void> _commit() async {
    final added = await widget.session.add(widget.offer);
    if (mounted && added) Navigator.of(context).pop(true);
  }

  Future<void> _discard() async {
    final discarded = await widget.session.discardActive(widget.offer);
    if (mounted && discarded) Navigator.of(context).pop(false);
  }

  void _openGallery(List<SharedDraftFile> images, int initialIndex) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _SharedPhotoGallery(
          images: images,
          initialIndex: initialIndex,
          loadBytes: _previewFor,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.session.review(widget.offer);
    final tokens = WingTokens.of(context);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final locked = state.working || state.discarding;
    final canCommit =
        !state.busy &&
        state.prepareError == null &&
        state.destinations.isNotEmpty;
    final loadingBusy = state.working || state.preparing;
    final loadingLabel = state.working
        ? 'Saving shared draft'
        : 'Loading destinations';

    return PopScope(
      canPop: !locked,
      child: Scaffold(
        appBar: WingAppBar(
          context: context,
          title: const Text(
            'Add shared content',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            StudioButtonPress(
              child: IconButton(
                key: const Key('share-discard'),
                tooltip: 'Discard shared content',
                onPressed: locked ? null : _discard,
                icon: state.discarding
                    ? SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          value: reducedMotion ? 0.75 : null,
                          semanticsLabel: 'Discarding shared content',
                        ),
                      )
                    : const Icon(Icons.delete_outline, size: 22),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: StudioLoadingRegion(
            available: !loadingBusy,
            busy: loadingBusy,
            label: loadingLabel,
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(
                      WingSpacing.lg,
                      WingSpacing.md,
                      WingSpacing.lg,
                      WingSpacing.xl,
                    ),
                    children: [
                      if (state.pendingCount > 1) ...[
                        _QueuedShareNotice(
                          pendingCount: state.pendingCount,
                          tokens: tokens,
                        ),
                        const SizedBox(height: WingSpacing.sm),
                      ],
                      _SharedContentCard(
                        text: state.text,
                        files: state.files,
                        photosExpanded: _photosExpanded,
                        filesExpanded: _filesExpanded,
                        collapsedPhotoLimit: _collapsedPhotoLimit,
                        collapsedFileLimit: _collapsedFileLimit,
                        previewFor: _previewFor,
                        onTogglePhotos: () => setState(
                          () => _photosExpanded = !_photosExpanded,
                        ),
                        onToggleFiles: () =>
                            setState(() => _filesExpanded = !_filesExpanded),
                        onOpenPhoto: _openGallery,
                      ),
                      const SizedBox(height: WingSpacing.lg),
                      if (state.destinationNotice case final notice?) ...[
                        _NoticeBanner(message: notice, tokens: tokens),
                        const SizedBox(height: WingSpacing.md),
                      ],
                      if (state.recovery case final recovery?) ...[
                        _RecoveryCard(recovery: recovery, tokens: tokens),
                        const SizedBox(height: WingSpacing.md),
                      ],
                      _DestinationHeader(
                        connectionLabel: state.connectionLabel,
                        tokens: tokens,
                      ),
                      const SizedBox(height: WingSpacing.lg),
                      if (state.preparing)
                        _DestinationSkeleton(tokens: tokens)
                      else if (state.prepareError case final prepareError?)
                        StudioRetryNotice(
                          key: const Key('share-prepare-error'),
                          message: prepareError,
                          busy: state.preparing,
                          onRetry: () =>
                              widget.session.retryPrepare(widget.offer),
                        )
                      else ...[
                        if (state.profiles.isNotEmpty) ...[
                          StudioSelect<String>(
                            key: ValueKey('share-profile-${state.profileName}'),
                            value: state.profileName,
                            label: 'Profile',
                            options: [
                              for (final profile in state.profiles)
                                (value: profile.name, label: profile.label),
                            ],
                            onChanged: state.busy
                                ? null
                                : (name) => widget.session.chooseProfile(
                                    widget.offer,
                                    name,
                                  ),
                          ),
                          const SizedBox(height: WingSpacing.md),
                        ],
                        _DestinationListCard(
                          state: state,
                          tokens: tokens,
                          onChoose: (destination) => widget.session
                              .chooseDestination(widget.offer, destination),
                        ),
                        if (state.canLoadMore) ...[
                          const SizedBox(height: WingSpacing.xs),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              StudioButtonPress(
                                child: TextButton.icon(
                                  key: const Key('share-load-more'),
                                  onPressed: state.busy || state.loadingMore
                                      ? null
                                      : () => widget.session.loadMore(
                                          widget.offer,
                                        ),
                                  icon: const Icon(Icons.expand_more),
                                  label: Text(state.loadMoreLabel),
                                ),
                              ),
                              if (state.pageError case final error?)
                                StudioError(
                                  error,
                                  key: const Key('share-review-error'),
                                  icon: Icons.expand_more,
                                ),
                            ],
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
                if (state.error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      WingSpacing.lg,
                      WingSpacing.sm,
                      WingSpacing.lg,
                      WingSpacing.xs,
                    ),
                    child: StudioError(
                      state.error!,
                      key: const Key('share-review-error'),
                    ),
                  ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    border: Border(
                      top: BorderSide(
                        color: tokens.border.withValues(alpha: 0.45),
                      ),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      WingSpacing.lg,
                      WingSpacing.sm,
                      WingSpacing.lg,
                      WingSpacing.lg,
                    ),
                    child: SizedBox(
                      width: double.infinity,
                      child: StudioFormActions(
                        onCancel: locked
                            ? null
                            : () => Navigator.maybePop(context),
                        onConfirm: canCommit ? _commit : null,
                        confirmKey: const Key('share-add-to-draft'),
                        confirmLabel: state.addLabel,
                        busy: state.working,
                        progressLabel: 'Saving shared draft',
                      ),
                    ),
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

class _QueuedShareNotice extends StatelessWidget {
  const _QueuedShareNotice({required this.pendingCount, required this.tokens});
  final int pendingCount;
  final WingTokens tokens;

  @override
  Widget build(BuildContext context) => Row(
    key: const Key('share-queue-count'),
    children: [
      Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(
          color: tokens.accent,
          shape: BoxShape.circle,
        ),
      ),
      const SizedBox(width: WingSpacing.sm),
      Expanded(
        child: Text(
          '1 of $pendingCount pending shares',
          style: tokens.typography.label.copyWith(
            color: tokens.muted,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    ],
  );
}

class _SharedContentCard extends StatelessWidget {
  const _SharedContentCard({
    required this.text,
    required this.files,
    required this.photosExpanded,
    required this.filesExpanded,
    required this.collapsedPhotoLimit,
    required this.collapsedFileLimit,
    required this.previewFor,
    required this.onTogglePhotos,
    required this.onToggleFiles,
    required this.onOpenPhoto,
  });

  final String? text;
  final List<SharedDraftFile> files;
  final bool photosExpanded;
  final bool filesExpanded;
  final int collapsedPhotoLimit;
  final int collapsedFileLimit;
  final Future<Uint8List?> Function(SharedDraftFile) previewFor;
  final VoidCallback onTogglePhotos;
  final VoidCallback onToggleFiles;
  final void Function(List<SharedDraftFile> images, int index) onOpenPhoto;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final images = [
      for (final file in files)
        if (file.isImage) file,
    ];
    final otherFiles = [
      for (final file in files)
        if (!file.isImage) file,
    ];
    final hasText = text != null && text!.isNotEmpty;
    final showBatchHeader = files.length >= 2;
    final totalBytes = files.fold<int>(0, (sum, file) => sum + file.byteLength);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.raised,
        borderRadius: WingRadius.card,
        border: Border.all(
          color: tokens.border.withValues(alpha: dark ? 0.55 : 0.8),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          WingSpacing.md,
          showBatchHeader && !hasText && images.length > collapsedPhotoLimit
              ? WingSpacing.xs
              : WingSpacing.md,
          WingSpacing.md,
          WingSpacing.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (hasText) ...[
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 160),
                child: SingleChildScrollView(
                  primary: false,
                  child: viewportSelection(
                    SelectableText(
                      text!,
                      selectionWidthStyle: BoxWidthStyle.tight,
                      style: tokens.typography.body.copyWith(
                        fontSize: 15,
                        color: tokens.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
              if (files.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: WingSpacing.md),
                  child: Divider(
                    height: 1,
                    color: tokens.border.withValues(alpha: 0.45),
                  ),
                ),
            ],
            if (showBatchHeader) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _batchSummary(
                        imageCount: images.length,
                        fileCount: otherFiles.length,
                        totalBytes: totalBytes,
                      ),
                      key: const Key('share-batch-summary'),
                      style: tokens.typography.label.copyWith(
                        fontSize: 13,
                        color: tokens.muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  if (images.length > collapsedPhotoLimit)
                    StudioButtonPress(
                      child: IconButton(
                        key: const Key('share-photos-toggle'),
                        tooltip: photosExpanded
                            ? 'Show fewer photos'
                            : 'Show all ${images.length} photos',
                        visualDensity: VisualDensity.compact,
                        style: IconButton.styleFrom(
                          minimumSize: const Size.square(40),
                          tapTargetSize: MaterialTapTargetSize.padded,
                        ),
                        onPressed: onTogglePhotos,
                        icon: Icon(
                          photosExpanded
                              ? Icons.unfold_less_rounded
                              : Icons.unfold_more_rounded,
                          size: 20,
                          color: tokens.muted,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: WingSpacing.sm),
            ],
            if (images.length == 1)
              _SinglePhotoPreviewRow(
                file: images.single,
                previewFuture: previewFor(images.single),
                tokens: tokens,
                onTap: () => onOpenPhoto(images, 0),
              )
            else if (images.length >= 2)
              _PhotoMosaicGrid(
                images: images,
                expanded: photosExpanded,
                collapsedLimit: collapsedPhotoLimit,
                previewFor: previewFor,
                onExpand: onTogglePhotos,
                onOpenPhoto: (index) => onOpenPhoto(images, index),
              ),
            if (images.isNotEmpty && otherFiles.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: WingSpacing.md),
                child: Divider(
                  height: 1,
                  color: tokens.border.withValues(alpha: 0.45),
                ),
              ),
            if (otherFiles.isNotEmpty)
              _SharedFilesList(
                files: otherFiles,
                expanded: filesExpanded,
                collapsedLimit: collapsedFileLimit,
                tokens: tokens,
                onToggle: onToggleFiles,
              ),
          ],
        ),
      ),
    );
  }

  static String _batchSummary({
    required int imageCount,
    required int fileCount,
    required int totalBytes,
  }) {
    final parts = <String>[];
    if (imageCount > 0) {
      parts.add('$imageCount ${imageCount == 1 ? 'photo' : 'photos'}');
    }
    if (fileCount > 0) {
      parts.add('$fileCount ${fileCount == 1 ? 'file' : 'files'}');
    }
    return '${parts.join(', ')} · ${_formatSize(totalBytes)}';
  }
}

class _SinglePhotoPreviewRow extends StatelessWidget {
  const _SinglePhotoPreviewRow({
    required this.file,
    required this.previewFuture,
    required this.tokens,
    required this.onTap,
  });

  final SharedDraftFile file;
  final Future<Uint8List?> previewFuture;
  final WingTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      SizedBox.square(
        dimension: 72,
        child: _SharedPhotoTile(
          file: file,
          previewFuture: previewFuture,
          onTap: onTap,
        ),
      ),
      const SizedBox(width: WingSpacing.md),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              file.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: tokens.typography.body.copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: tokens.onSurface,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              _formatSize(file.byteLength),
              style: tokens.typography.label.copyWith(
                color: tokens.muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class _PhotoMosaicGrid extends StatelessWidget {
  const _PhotoMosaicGrid({
    required this.images,
    required this.expanded,
    required this.collapsedLimit,
    required this.previewFor,
    required this.onExpand,
    required this.onOpenPhoto,
  });

  final List<SharedDraftFile> images;
  final bool expanded;
  final int collapsedLimit;
  final Future<Uint8List?> Function(SharedDraftFile) previewFor;
  final VoidCallback onExpand;
  final ValueChanged<int> onOpenPhoto;

  @override
  Widget build(BuildContext context) {
    final columns = images.length == 2
        ? 2
        : images.length == 3
        ? 3
        : 4;
    final aspectRatio = images.length == 2 ? 1.2 : 1.0;
    final hasOverflow = !expanded && images.length > collapsedLimit;
    final visibleCount = hasOverflow ? collapsedLimit : images.length;
    final hiddenCount = images.length - collapsedLimit;

    if (expanded && images.length > collapsedLimit) {
      return _ExpandedPhotoMosaic(
        images: images,
        columns: columns,
        aspectRatio: aspectRatio,
        previewFor: previewFor,
        onOpenPhoto: onOpenPhoto,
      );
    }

    return GridView.builder(
      key: const Key('share-photo-mosaic'),
      primary: false,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: WingSpacing.xs,
        mainAxisSpacing: WingSpacing.xs,
        childAspectRatio: aspectRatio,
      ),
      itemCount: visibleCount,
      itemBuilder: (context, index) {
        final isOverflowSlot = hasOverflow && index == collapsedLimit - 1;
        return _SharedPhotoTile(
          key: isOverflowSlot ? const Key('share-photos-expand') : null,
          file: images[index],
          previewFuture: previewFor(images[index]),
          overflowCount: isOverflowSlot ? hiddenCount : 0,
          onTap: isOverflowSlot ? onExpand : () => onOpenPhoto(index),
        );
      },
    );
  }
}

class _ExpandedPhotoMosaic extends StatefulWidget {
  const _ExpandedPhotoMosaic({
    required this.images,
    required this.columns,
    required this.aspectRatio,
    required this.previewFor,
    required this.onOpenPhoto,
  });

  final List<SharedDraftFile> images;
  final int columns;
  final double aspectRatio;
  final Future<Uint8List?> Function(SharedDraftFile) previewFor;
  final ValueChanged<int> onOpenPhoto;

  @override
  State<_ExpandedPhotoMosaic> createState() => _ExpandedPhotoMosaicState();
}

class _ExpandedPhotoMosaicState extends State<_ExpandedPhotoMosaic> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    key: const Key('share-photo-mosaic-expanded'),
    constraints: const BoxConstraints(maxHeight: 280),
    child: Scrollbar(
      controller: _scroll,
      thumbVisibility: true,
      child: GridView.builder(
        controller: _scroll,
        primary: false,
        shrinkWrap: true,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: widget.columns,
          crossAxisSpacing: WingSpacing.xs,
          mainAxisSpacing: WingSpacing.xs,
          childAspectRatio: widget.aspectRatio,
        ),
        itemCount: widget.images.length,
        itemBuilder: (context, index) => _SharedPhotoTile(
          file: widget.images[index],
          previewFuture: widget.previewFor(widget.images[index]),
          onTap: () => widget.onOpenPhoto(index),
        ),
      ),
    ),
  );
}

class _SharedPhotoTile extends StatelessWidget {
  const _SharedPhotoTile({
    super.key,
    required this.file,
    required this.previewFuture,
    required this.onTap,
    this.overflowCount = 0,
  });

  final SharedDraftFile file;
  final Future<Uint8List?> previewFuture;
  final VoidCallback onTap;
  final int overflowCount;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final semanticLabel = overflowCount > 0
        ? 'Show $overflowCount more ${overflowCount == 1 ? 'photo' : 'photos'}'
        : '${file.name}, ${_formatSize(file.byteLength)}';

    final tile = ClipRRect(
      borderRadius: WingRadius.control,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: WingRadius.control,
          border: Border.all(color: tokens.border.withValues(alpha: 0.4)),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            FutureBuilder<Uint8List?>(
              future: previewFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return LayoutBuilder(
                    builder: (_, constraints) => StudioSkeletonBar(
                      width: constraints.maxWidth.isFinite
                          ? constraints.maxWidth
                          : 72,
                      height: constraints.maxHeight.isFinite
                          ? constraints.maxHeight
                          : 72,
                      radius: 0,
                    ),
                  );
                }
                final bytes = snapshot.data;
                if (bytes == null || bytes.isEmpty) {
                  return Center(
                    child: Icon(
                      Icons.image_outlined,
                      size: 22,
                      color: tokens.muted.withValues(alpha: 0.75),
                    ),
                  );
                }
                return Image(
                  image: ResizeImage.resizeIfNeeded(
                    256,
                    null,
                    MemoryImage(bytes),
                  ),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  excludeFromSemantics: true,
                  frameBuilder: (context, child, frame, sync) {
                    if (reducedMotion || sync) return child;
                    return AnimatedOpacity(
                      opacity: frame == null ? 0 : 1,
                      duration: const Duration(milliseconds: 180),
                      curve: WingMotion.curve,
                      child: child,
                    );
                  },
                  errorBuilder: (_, _, _) => Center(
                    child: Icon(
                      Icons.image_outlined,
                      size: 22,
                      color: tokens.muted.withValues(alpha: 0.75),
                    ),
                  ),
                );
              },
            ),
            if (overflowCount > 0)
              ColoredBox(
                color: Colors.black.withValues(alpha: 0.58),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: WingSpacing.xs),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '+$overflowCount',
                        maxLines: 1,
                        style: tokens.typography.section.copyWith(
                          color: Colors.white,
                          fontSize: 17,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    return Semantics(
      button: true,
      label: semanticLabel,
      child: ExcludeSemantics(
        child: Tooltip(
          message: overflowCount > 0 ? semanticLabel : file.name,
          excludeFromSemantics: true,
          child: StudioButtonPress(
            child: InkWell(
              borderRadius: WingRadius.control,
              onTap: onTap,
              child: tile,
            ),
          ),
        ),
      ),
    );
  }
}

class _SharedFilesList extends StatelessWidget {
  const _SharedFilesList({
    required this.files,
    required this.expanded,
    required this.collapsedLimit,
    required this.tokens,
    required this.onToggle,
  });

  final List<SharedDraftFile> files;
  final bool expanded;
  final int collapsedLimit;
  final WingTokens tokens;
  final VoidCallback onToggle;

  static IconData _iconFor(SharedDraftFile file) {
    final mime = file.mediaType.toLowerCase();
    if (mime.startsWith('video/')) return Icons.movie_outlined;
    if (mime.startsWith('audio/')) return Icons.audio_file_outlined;
    if (mime == 'application/pdf' ||
        file.name.toLowerCase().endsWith('.pdf')) {
      return Icons.picture_as_pdf_outlined;
    }
    return Icons.insert_drive_file_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final hasOverflow = !expanded && files.length > collapsedLimit + 1;
    final shown = hasOverflow ? files.take(collapsedLimit).toList() : files;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < shown.length; i++) ...[
          if (i > 0) const SizedBox(height: WingSpacing.sm),
          Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: WingRadius.control,
                  border: Border.all(
                    color: tokens.border.withValues(alpha: 0.45),
                  ),
                ),
                child: SizedBox.square(
                  dimension: 38,
                  child: Icon(
                    _iconFor(shown[i]),
                    size: 20,
                    color: tokens.muted,
                  ),
                ),
              ),
              const SizedBox(width: WingSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      shown[i].name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.typography.body.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: tokens.onSurface,
                      ),
                    ),
                    Text(
                      _formatSize(shown[i].byteLength),
                      style: tokens.typography.label.copyWith(
                        color: tokens.muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
        if (files.length > collapsedLimit + 1) ...[
          const SizedBox(height: WingSpacing.xs),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: StudioButtonPress(
              child: TextButton(
                key: const Key('share-files-toggle'),
                onPressed: onToggle,
                child: Text(
                  expanded
                      ? 'Show fewer files'
                      : 'Show all ${files.length} files',
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _NoticeBanner extends StatelessWidget {
  const _NoticeBanner({required this.message, required this.tokens});
  final String message;
  final WingTokens tokens;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: tokens.warningSurface,
      borderRadius: WingRadius.card,
      border: Border.all(color: tokens.warning.withValues(alpha: 0.35)),
    ),
    child: Padding(
      padding: const EdgeInsets.all(WingSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 18, color: tokens.warning),
          const SizedBox(width: WingSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: tokens.typography.body.copyWith(
                fontSize: 14,
                color: tokens.onSurface,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _RecoveryCard extends StatelessWidget {
  const _RecoveryCard({required this.recovery, required this.tokens});
  final SharedDraftRecovery recovery;
  final WingTokens tokens;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: tokens.raised,
      borderRadius: WingRadius.card,
      border: Border.all(color: tokens.border.withValues(alpha: 0.65)),
    ),
    child: Padding(
      padding: const EdgeInsets.all(WingSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Choose “New chat with recovered draft” in the ${recovery.profileName} profile to keep your saved text and attachments with this content. Review before sending. Queued messages will stay paused.',
            style: tokens.typography.body.copyWith(
              fontSize: 14,
              color: tokens.onSurface,
            ),
          ),
          if (recovery.text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: WingSpacing.sm),
              child: Text(
                recovery.text,
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: tokens.typography.body.copyWith(
                  fontSize: 14,
                  color: tokens.muted,
                ),
              ),
            ),
          Text(
            '${recovery.attachmentCount} attachments · ${recovery.queuedCount} queued messages',
            style: tokens.typography.label.copyWith(
              color: tokens.muted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    ),
  );
}

class _DestinationHeader extends StatelessWidget {
  const _DestinationHeader({
    required this.connectionLabel,
    required this.tokens,
  });
  final String connectionLabel;
  final WingTokens tokens;

  @override
  Widget build(BuildContext context) {
    final stacked = MediaQuery.textScalerOf(context).scale(14) > 20;
    final heading = Text(
      'Destination',
      style: Theme.of(context).textTheme.titleMedium,
    );
    if (connectionLabel.isEmpty) return heading;
    final connection = Text(
      'Connection: $connectionLabel',
      maxLines: stacked ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      textAlign: stacked ? TextAlign.start : TextAlign.end,
      style: tokens.typography.label.copyWith(
        fontSize: 13,
        color: tokens.muted,
      ),
    );
    if (stacked) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading,
          const SizedBox(height: WingSpacing.xs),
          connection,
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        heading,
        const SizedBox(width: WingSpacing.md),
        Expanded(child: connection),
      ],
    );
  }
}

class _DestinationSkeleton extends StatelessWidget {
  const _DestinationSkeleton({required this.tokens});
  final WingTokens tokens;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      key: const Key('share-destination-skeleton'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const StudioSkeletonBar(
          width: double.infinity,
          height: 52,
          radius: WingRadius.md,
        ),
        const SizedBox(height: WingSpacing.md),
        DecoratedBox(
          decoration: BoxDecoration(
            color: tokens.raised,
            borderRadius: WingRadius.card,
            border: Border.all(
              color: tokens.border.withValues(alpha: dark ? 0.55 : 0.8),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(WingSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StudioSkeletonLine(
                  style: tokens.typography.body,
                  widthFactor: 0.44,
                ),
                const SizedBox(height: WingSpacing.lg),
                StudioSkeletonLine(
                  style: tokens.typography.body,
                  widthFactor: 0.72,
                ),
                const SizedBox(height: WingSpacing.lg),
                StudioSkeletonLine(
                  style: tokens.typography.body,
                  widthFactor: 0.60,
                ),
                const SizedBox(height: WingSpacing.lg),
                StudioSkeletonLine(
                  style: tokens.typography.body,
                  widthFactor: 0.66,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _DestinationListCard extends StatelessWidget {
  const _DestinationListCard({
    required this.state,
    required this.tokens,
    required this.onChoose,
  });

  final SharedDraftReviewState state;
  final WingTokens tokens;
  final ValueChanged<SharedDraftDestination> onChoose;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.raised,
        borderRadius: WingRadius.card,
        border: Border.all(
          color: tokens.border.withValues(alpha: dark ? 0.55 : 0.8),
        ),
      ),
      child: ClipRRect(
        borderRadius: WingRadius.card,
        child: RadioGroup<String>(
          groupValue: state.destination,
          onChanged: (value) {
            if (value != null) {
              onChoose(state.destinations.singleWhere((d) => d.id == value));
            }
          },
          child: Column(
            children: [
              for (var i = 0; i < state.destinations.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    indent: WingSpacing.md,
                    endIndent: WingSpacing.md,
                    color: tokens.border.withValues(alpha: 0.35),
                  ),
                StudioRadioTile<String>(
                  minTileHeight: 48,
                  minVerticalPadding: WingSpacing.sm,
                  key: ValueKey(state.destinations[i].presentationId),
                  value: state.destinations[i].id,
                  enabled: !state.busy,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: WingSpacing.sm,
                  ),
                  title: Text(
                    state.destinations[i].label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SharedPhotoGallery extends StatefulWidget {
  const _SharedPhotoGallery({
    required this.images,
    required this.initialIndex,
    required this.loadBytes,
  });

  final List<SharedDraftFile> images;
  final int initialIndex;
  final Future<Uint8List?> Function(SharedDraftFile) loadBytes;

  @override
  State<_SharedPhotoGallery> createState() => _SharedPhotoGalleryState();
}

class _SharedPhotoGalleryState extends State<_SharedPhotoGallery> {
  late final PageController _pages = PageController(
    initialPage: widget.initialIndex,
  );
  late int _index = widget.initialIndex;
  bool _pagingEnabled = true;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.images[_index];
    final tokens = WingTokens.of(context);
    return Scaffold(
      appBar: WingAppBar(
        context: context,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.images.length > 1
                  ? '${_index + 1} / ${widget.images.length} · ${current.name}'
                  : current.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tokens.typography.section.copyWith(
                fontSize: 15,
                color: tokens.onSurface,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              _formatSize(current.byteLength),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tokens.typography.label.copyWith(
                color: tokens.muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
      body: PageView.builder(
        controller: _pages,
        physics: _pagingEnabled
            ? const PageScrollPhysics()
            : const NeverScrollableScrollPhysics(),
        itemCount: widget.images.length,
        onPageChanged: (index) => setState(() {
          _index = index;
          _pagingEnabled = true;
        }),
        itemBuilder: (context, index) {
          final file = widget.images[index];
          return FutureBuilder<Uint8List?>(
            future: widget.loadBytes(file),
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(
                  child: CircularProgressIndicator(
                    semanticsLabel: 'Loading image',
                  ),
                );
              }
              final bytes = snapshot.data;
              if (bytes == null || bytes.isEmpty) {
                return const Center(
                  child: Padding(
                    padding: EdgeInsets.all(WingSpacing.lg),
                    child: StudioError('This image could not be previewed.'),
                  ),
                );
              }
              return ChatImageViewport(
                bytes: bytes,
                title: file.name,
                imageDecoration: const BoxDecoration(),
                onNavigationEnabled: (enabled) {
                  if (index == _index && enabled != _pagingEnabled && mounted) {
                    setState(() => _pagingEnabled = enabled);
                  }
                },
              );
            },
          );
        },
      ),
    );
  }
}

String _formatSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).ceil()} KiB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
}

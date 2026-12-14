import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/chat_output.dart';
import '../models/media_reference.dart';
import '../services/file_open_error_message.dart';
import '../services/media_preview_service.dart';
import '../theme/wing_theme.dart';
import 'studio_error.dart';
import 'chat_inline_image.dart';
import 'user_message_attachment.dart';

/// Desktop's Download / Open preview actions adapted to a phone's width.
class DeliverableAttachment extends StatefulWidget {
  const DeliverableAttachment({
    super.key,
    required this.output,
    required this.onOpen,
    required this.onDownload,
    this.loadImage,
    this.loadImages = true,
    this.videoThumbnailScope,
    this.mediaPreview,
  });

  final ChatOutput output;
  final Future<void> Function(ChatOutput)? onOpen;
  final Future<bool> Function(ChatOutput)? onDownload;
  final Future<Uint8List> Function(String path)? loadImage;
  final bool loadImages;
  final Object? videoThumbnailScope;
  final MediaPreviewService? mediaPreview;

  @override
  State<DeliverableAttachment> createState() => _DeliverableAttachmentState();
}

class _DeliverableAttachmentState extends State<DeliverableAttachment> {
  bool _opening = false;
  bool _downloading = false;
  String? _error;
  int _generation = 0;
  VideoThumbnail? _cachedVideoThumbnail;
  late Future<VideoThumbnail?>? _videoThumbnail = _loadVideoThumbnail();

  Future<VideoThumbnail?>? _loadVideoThumbnail() {
    _cachedVideoThumbnail = null;
    if (!widget.loadImages ||
        !widget.output.isVideo ||
        widget.loadImage == null ||
        widget.output.path == null) {
      return null;
    }
    final scope = widget.videoThumbnailScope ?? widget.loadImage!;
    final target = widget.output.path!;
    final cached = VideoThumbnailCache.shared.peek(scope, target);
    if (cached != null) {
      _cachedVideoThumbnail = cached;
      return Future<VideoThumbnail?>.value(cached);
    }
    final generation = _generation;
    return VideoThumbnailCache.shared
        .loadRemote(
          scope: scope,
          target: target,
          filename: widget.output.label,
          loadBytes: widget.loadImage!,
          service: widget.mediaPreview,
        )
        .then((thumbnail) {
          if (mounted && generation == _generation) {
            _cachedVideoThumbnail = thumbnail;
          }
          return thumbnail;
        });
  }

  @override
  void didUpdateWidget(DeliverableAttachment oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.output.target != widget.output.target ||
        oldWidget.output.label != widget.output.label ||
        oldWidget.loadImage != widget.loadImage ||
        oldWidget.loadImages != widget.loadImages ||
        oldWidget.videoThumbnailScope != widget.videoThumbnailScope ||
        oldWidget.mediaPreview != widget.mediaPreview ||
        oldWidget.onOpen != widget.onOpen ||
        oldWidget.onDownload != widget.onDownload) {
      _generation++;
      _opening = false;
      _downloading = false;
      _error = null;
      _videoThumbnail = _loadVideoThumbnail();
    }
  }

  Future<void> _run({required bool download}) async {
    if (download ? _downloading : _opening) return;
    final generation = _generation;
    setState(() {
      if (download) {
        _downloading = true;
      } else {
        _opening = true;
      }
      _error = null;
    });
    try {
      if (download) {
        final saved = await widget.onDownload!(widget.output);
        if (saved && mounted && generation == _generation) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('File saved')));
        }
      } else {
        await widget.onOpen!(widget.output);
      }
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(
          () => _error = download
              ? fileSaveErrorMessage(error)
              : fileOpenErrorMessage(error),
        );
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          if (download) {
            _downloading = false;
          } else {
            _opening = false;
          }
        });
      }
    }
  }

  Widget _actionIcon(
    IconData icon, {
    required bool pending,
    required String label,
  }) => SizedBox.square(
    dimension: 20,
    child: pending
        ? CircularProgressIndicator(
            strokeWidth: 2,
            backgroundColor: Theme.of(context).colorScheme.outlineVariant,
            value: MediaQuery.disableAnimationsOf(context) ? 0.75 : null,
            semanticsLabel: label,
          )
        : Icon(icon, size: 20),
  );

  String _extensionBadge() {
    final label = widget.output.label;
    final dot = label.lastIndexOf('.');
    if (dot > 0 && dot < label.length - 1) {
      return label.substring(dot + 1).toUpperCase();
    }
    return 'VIDEO';
  }

  Widget _videoDeliverable(BuildContext context, VideoThumbnail thumbnail) {
    final width = math.min(320.0, MediaQuery.sizeOf(context).width - 32);
    final duration = thumbnail.formattedDuration;
    final label = duration == null
        ? 'Open video: ${widget.output.label}'
        : 'Open video: ${widget.output.label}, $duration';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: WingSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            children: [
              VideoThumbnailSurface(
                key: const ValueKey('deliverable-video-thumbnail'),
                thumbnailBytes: thumbnail.bytes,
                badgeLabel: duration ?? _extensionBadge(),
                semanticLabel: label,
                tooltip: 'Open ${widget.output.label}',
                opening: _opening,
                onTap: widget.onOpen == null || _opening
                    ? null
                    : () => _run(download: false),
                width: width,
                constraints: BoxConstraints(
                  minWidth: math.min(200.0, width),
                  maxWidth: width,
                  minHeight: 140,
                  maxHeight: 260,
                ),
                borderRadius: WingRadius.control,
                badgeEndInset: 112,
              ),
              Positioned(
                right: WingSpacing.xs,
                bottom: WingSpacing.xs,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StudioButtonPress(
                      child: IconButton.filledTonal(
                        tooltip: 'Download',
                        style: IconButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: widget.onDownload == null || _downloading
                            ? null
                            : () => _run(download: true),
                        icon: _actionIcon(
                          Icons.download_outlined,
                          pending: _downloading,
                          label: 'Saving file',
                        ),
                      ),
                    ),
                    const SizedBox(width: WingSpacing.xs),
                    StudioButtonPress(
                      child: IconButton.filledTonal(
                        tooltip: 'Open preview',
                        style: IconButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: widget.onOpen == null || _opening
                            ? null
                            : () => _run(download: false),
                        icon: _actionIcon(
                          Icons.visibility_outlined,
                          pending: _opening,
                          label: 'Opening preview',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: WingSpacing.xs),
            StudioError(_error!),
          ],
        ],
      ),
    );
  }

  Widget _fileCard(ThemeData theme) => Container(
    margin: const EdgeInsets.symmetric(vertical: WingSpacing.xs),
    padding: const EdgeInsets.all(WingSpacing.sm),
    decoration: BoxDecoration(
      color: theme.colorScheme.surfaceContainerLow,
      border: Border.all(color: theme.colorScheme.outlineVariant),
      borderRadius: WingRadius.control,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(
              widget.output.isVideo
                  ? Icons.movie_outlined
                  : Icons.insert_drive_file_outlined,
              size: 20,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: WingSpacing.sm),
            Expanded(
              child: Text(
                widget.output.label,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            const SizedBox(width: WingSpacing.xs),
            StudioButtonPress(
              child: IconButton(
                tooltip: 'Download',
                style: IconButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: theme.colorScheme.primary,
                ),
                onPressed: widget.onDownload == null || _downloading
                    ? null
                    : () => _run(download: true),
                icon: _actionIcon(
                  Icons.download_outlined,
                  pending: _downloading,
                  label: 'Saving file',
                ),
              ),
            ),
            StudioButtonPress(
              child: IconButton(
                tooltip: 'Open preview',
                style: IconButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: theme.colorScheme.primary,
                ),
                onPressed: widget.onOpen == null || _opening
                    ? null
                    : () => _run(download: false),
                icon: _actionIcon(
                  Icons.visibility_outlined,
                  pending: _opening,
                  label: 'Opening preview',
                ),
              ),
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: WingSpacing.xs),
          StudioError(_error!),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.output.kind == ChatOutputKind.image && !widget.output.isSvg) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: WingSpacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ChatInlineImage(
              target: widget.output.target,
              title: widget.output.label,
              loadImage: widget.loadImage,
              downloadAction: StudioButtonPress(
                child: IconButton.filledTonal(
                  tooltip: _downloading ? 'Saving image' : 'Download image',
                  style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: widget.onDownload == null || _downloading
                      ? null
                      : () => _run(download: true),
                  icon: _actionIcon(
                    Icons.download_outlined,
                    pending: _downloading,
                    label: 'Saving image',
                  ),
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: WingSpacing.xs),
              StudioError(_error!),
            ],
          ],
        ),
      );
    }
    if (widget.output.isVideo && _videoThumbnail != null) {
      if (_cachedVideoThumbnail case final cached?) {
        return _videoDeliverable(context, cached);
      }
      return FutureBuilder<VideoThumbnail?>(
        future: _videoThumbnail,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.done &&
              snapshot.data != null) {
            return _videoDeliverable(context, snapshot.data!);
          }
          return _fileCard(theme);
        },
      );
    }
    return _fileCard(theme);
  }
}

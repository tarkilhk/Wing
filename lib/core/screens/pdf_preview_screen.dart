import 'dart:async';

import 'package:flutter/material.dart';
import 'package:wing/core/widgets/studio_loading.dart';

import '../services/pdf_preview_service.dart';
import '../services/remote_files_client.dart';
import '../widgets/resource_filename.dart';
import '../widgets/studio_error.dart';

class PdfPreviewScreen extends StatefulWidget {
  final String title;
  final String? resourceTarget;
  final Future<RemoteFileDownload> Function() download;
  final Future<bool> Function(RemoteFileDownload file)? onOpenInApp;
  final Future<void> Function(RemoteFileDownload file)? onShare;
  final Future<bool> Function(RemoteFileDownload file)? onSave;
  final PdfPreviewService service;

  const PdfPreviewScreen({
    super.key,
    required this.title,
    this.resourceTarget,
    required this.download,
    this.onOpenInApp,
    this.onShare,
    this.onSave,
    this.service = const PdfPreviewService(),
  });

  @override
  State<PdfPreviewScreen> createState() => _PdfPreviewScreenState();
}

class _PdfPreviewScreenState extends State<PdfPreviewScreen> {
  late final _reader = widget.service.createReader(
    widget.download,
    openInApp: widget.onOpenInApp,
    share: widget.onShare,
    save: widget.onSave,
  );

  @override
  void initState() {
    super.initState();
    unawaited(_reader.load());
  }

  Future<void> _openInApp(BuildContext anchor) async {
    const key = 'pdf-open-in-app';
    dismissTransientError(anchor, errorKey: key);
    final result = await _reader.openInApp();
    if (anchor.mounted && result.error != null) {
      showTransientError(
        anchor,
        result.error!,
        errorKey: key,
        icon: Icons.open_in_new,
        severity: result.noCompatibleApp
            ? StudioErrorSeverity.noResult
            : StudioErrorSeverity.error,
      );
    }
  }

  Future<void> _share(BuildContext anchor) async {
    const key = 'pdf-share';
    dismissTransientError(anchor, errorKey: key);
    final error = await _reader.share();
    if (anchor.mounted && error != null) {
      showTransientError(
        anchor,
        error,
        errorKey: key,
        icon: Icons.share_outlined,
      );
    }
  }

  Future<void> _save(BuildContext anchor) async {
    const key = 'pdf-save';
    dismissTransientError(anchor, errorKey: key);
    final result = await _reader.save();
    if (!anchor.mounted) return;
    if (result.error != null) {
      showTransientError(
        anchor,
        result.error!,
        errorKey: key,
        icon: Icons.download_outlined,
      );
    } else if (result.saved) {
      ScaffoldMessenger.of(
        anchor,
      ).showSnackBar(const SnackBar(content: Text('File saved')));
    }
  }

  @override
  void dispose() {
    _reader.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _reader,
    builder: (context, _) {
      final observation = _reader.observation;
      final actions = <Widget>[
        if (widget.onOpenInApp != null)
          Builder(
            builder: (anchor) => ResourceViewerAction(
              label: 'Open in app',
              icon: Icons.open_in_new,
              onPressed: observation.busy
                  ? null
                  : () => unawaited(_openInApp(anchor)),
            ),
          ),
        if (widget.onShare != null)
          Builder(
            builder: (anchor) => ResourceViewerAction(
              label: 'Save or share',
              icon: Icons.share_outlined,
              onPressed: observation.busy
                  ? null
                  : () => unawaited(_share(anchor)),
            ),
          ),
        if (widget.onSave != null)
          Builder(
            builder: (anchor) => ResourceViewerAction(
              label: 'Download',
              icon: Icons.download_outlined,
              onPressed: observation.busy
                  ? null
                  : () => unawaited(_save(anchor)),
            ),
          ),
      ];
      return Scaffold(
        appBar: ResourceViewerAppBar(
          context: context,
          title: widget.title,
          target: widget.resourceTarget,
          actions: actions,
        ),
        body: StudioPageLoading(
          active: observation.busy,
          label: observation.loading ? 'Loading PDF' : 'Preparing file',
          child: SafeArea(
            child: Center(
              child: observation.loading
                  ? const SizedBox.shrink()
                  : observation.error != null
                  ? SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: StudioRetryNotice(
                        message: observation.error!,
                        onRetry: _reader.load,
                        busy: observation.busy,
                      ),
                    )
                  : InteractiveViewer(
                      key: ValueKey(observation.page),
                      minScale: 1,
                      maxScale: 5,
                      child: Image.memory(
                        observation.pageImage!,
                        fit: BoxFit.contain,
                        semanticLabel: 'PDF page ${observation.page + 1}',
                        errorBuilder: (_, _, _) => const Padding(
                          padding: EdgeInsets.all(16),
                          child: StudioError(
                            'This page could not be displayed. Open it in '
                            'another app, or save/share it.',
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ),
        bottomNavigationBar: observation.pageCount == null
            ? null
            : SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    children: [
                      ResourceViewerAction(
                        label: 'Previous page',
                        onPressed: observation.busy || observation.page == 0
                            ? null
                            : () => _reader.showPage(observation.page - 1),
                        icon: Icons.chevron_left,
                      ),
                      Expanded(
                        child: Text(
                          'Page ${observation.page + 1} of ${observation.pageCount!}',
                          textAlign: TextAlign.center,
                        ),
                      ),
                      ResourceViewerAction(
                        label: 'Next page',
                        onPressed:
                            observation.busy ||
                                observation.page + 1 >= observation.pageCount!
                            ? null
                            : () => _reader.showPage(observation.page + 1),
                        icon: Icons.chevron_right,
                      ),
                    ],
                  ),
                ),
              ),
      );
    },
  );
}

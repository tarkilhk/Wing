import 'dart:async';

import 'package:flutter/material.dart';

import '../models/server_reference.dart';
import '../services/pdf_preview_service.dart';
import '../services/server_connection_status.dart';
import '../services/server_files_workspace_session.dart';
import '../theme/wing_theme.dart';
import '../widgets/remote_file_preview_launcher.dart';
import '../widgets/selection_viewport.dart';
import '../widgets/studio_error.dart';
import '../widgets/studio_form_actions.dart';
import '../widgets/studio_loading.dart';
import '../widgets/studio_operation_banner.dart';
import '../widgets/wing_app_bar.dart';

/// Stock Hermes project and chat files workspace screen.
/// Supports browsing directories, creating folders, uploading from device,
/// deleting files/folders, viewing files, and conflict-checked text editing.
class ServerFilesScreen extends StatefulWidget {
  const ServerFilesScreen({
    super.key,
    required this.createSession,
    this.initialPath,
    this.title = 'Files',
    this.connectionLabel,
    this.connectionStatus,
    this.onOpenMenu,
  });

  final ServerFilesWorkspaceSession Function() createSession;
  final String? initialPath;
  final String title;
  final String? connectionLabel;
  final ServerConnectionStatus? connectionStatus;
  final VoidCallback? onOpenMenu;

  @override
  State<ServerFilesScreen> createState() => _ServerFilesScreenState();
}

class _ServerFilesScreenState extends State<ServerFilesScreen>
    with WidgetsBindingObserver {
  late final ServerFilesWorkspaceSession _session;
  final StudioOperationController _operation = StudioOperationController();

  @override
  void initState() {
    super.initState();
    _session = widget.createSession()..addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_session.open(widget.initialPath));
  }

  @override
  void dispose() {
    _operation.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _session.removeListener(_changed);
    _session.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_session.refresh(quiet: true));
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _openNewFolderDialog() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _NewFolderDialog(session: _session),
    );
  }

  Future<void> _openRenameDialog(ServerReferenceEntry entry) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RenameItemDialog(session: _session, entry: entry),
    );
  }

  Future<void> _confirmDelete(ServerReferenceEntry entry) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _DeleteItemDialog(session: _session, entry: entry),
    );
  }

  Future<void> _openFile(ServerReferenceEntry entry) async {
    await launchRemoteFilePreview(context, session: _session, entry: entry);
  }

  Future<void> _uploadFile() async {
    if (!_session.canUpload) return;
    _operation.start(
      title: 'Uploading file…',
      detail: 'Sending file to Hermes',
    );
    try {
      final uploaded = await _session.uploadPickedFile();
      if (!mounted) return;
      if (uploaded != null && _session.error == null) {
        _operation.succeed(
          title: 'File uploaded',
          detail: 'Saved ${uploaded.name} to Hermes.',
        );
      } else {
        _operation.clear();
      }
    } catch (_) {
      if (mounted) _operation.clear();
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

  IconData _entryIcon(ServerReferenceEntry entry) {
    if (entry.directory) return Icons.folder_outlined;
    final mime = entry.mime?.split(';').first.trim().toLowerCase() ?? '';
    final lower = entry.name.toLowerCase();
    if (mime.startsWith('image/') ||
        const [
          '.png',
          '.jpg',
          '.jpeg',
          '.gif',
          '.webp',
          '.svg',
          '.bmp',
        ].any(lower.endsWith)) {
      return Icons.image_outlined;
    }
    if (isPdfResource(label: entry.name, mimeType: entry.mime)) {
      return Icons.picture_as_pdf_outlined;
    }
    if (mime.startsWith('audio/')) return Icons.audiotrack_outlined;
    if (mime.startsWith('video/')) return Icons.movie_outlined;
    if (mime == 'text/markdown' ||
        lower.endsWith('.md') ||
        lower.endsWith('.markdown') ||
        lower.endsWith('.txt')) {
      return Icons.description_outlined;
    }
    if (const [
      '.dart',
      '.py',
      '.js',
      '.ts',
      '.tsx',
      '.jsx',
      '.json',
      '.yaml',
      '.yml',
      '.toml',
      '.sh',
      '.html',
      '.htm',
      '.css',
      '.sql',
      '.rs',
      '.go',
      '.kt',
      '.java',
      '.c',
      '.cpp',
      '.h',
      '.xml',
    ].any(lower.endsWith)) {
      return Icons.code_rounded;
    }
    return Icons.insert_drive_file_outlined;
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Widget _entryRow(BuildContext context, ServerReferenceEntry entry) {
    final theme = Theme.of(context);
    final tokens = WingTokens.of(context);
    final updated =
        !entry.directory && _session.changedPaths.contains(entry.path);
    final accent = entry.directory ? theme.colorScheme.primary : tokens.muted;

    return StudioButtonPress(
      child: ListTile(
        key: ValueKey('server-file-entry-${entry.path}'),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: WingSpacing.md,
          vertical: WingSpacing.xs,
        ),
        minTileHeight: 56,
        leading: ExcludeSemantics(
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: entry.directory
                  ? theme.colorScheme.primary.withValues(alpha: .14)
                  : tokens.surface,
              borderRadius: WingRadius.control,
              border: entry.directory ? null : Border.all(color: tokens.border),
            ),
            alignment: Alignment.center,
            child: Icon(_entryIcon(entry), size: 20, color: accent),
          ),
        ),
        title: Text(
          entry.name,
          maxLines: MediaQuery.textScalerOf(context).scale(14) > 20 ? 3 : 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: entry.directory && !updated
            ? null
            : Wrap(
                spacing: WingSpacing.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (entry.size case final size?)
                    Text(
                      _formatSize(size),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                  if (updated)
                    Container(
                      key: ValueKey('server-file-updated-${entry.path}'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary.withValues(alpha: .14),
                        borderRadius: WingRadius.control,
                      ),
                      child: Text(
                        'Updated',
                        style: tokens.typography.label.copyWith(
                          color: theme.colorScheme.primary,
                          fontSize: 11,
                        ),
                      ),
                    ),
                ],
              ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_session.fsRenameSupported)
              _iconAction(
                key: ValueKey('server-file-rename-${entry.path}'),
                tooltip: 'Rename ${entry.name}',
                icon: Icons.drive_file_rename_outline,
                onPressed: _session.busy
                    ? null
                    : () => unawaited(_openRenameDialog(entry)),
              ),
            if (_session.canDelete)
              _iconAction(
                key: ValueKey('server-file-delete-${entry.path}'),
                tooltip: 'Delete ${entry.name}',
                icon: Icons.delete_outline,
                onPressed: _session.busy
                    ? null
                    : () => unawaited(_confirmDelete(entry)),
              ),
            if (entry.directory)
              ExcludeSemantics(
                child: Icon(Icons.chevron_right, size: 20, color: tokens.muted),
              ),
          ],
        ),
        onTap: _session.busy
            ? null
            : entry.directory
            ? () => unawaited(_session.open(entry.path))
            : () => unawaited(_openFile(entry)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final canPop = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    final leading = widget.onOpenMenu != null
        ? _iconAction(
            tooltip: 'Open navigation menu',
            icon: Icons.menu,
            onPressed: widget.onOpenMenu,
          )
        : canPop
        ? _iconAction(
            tooltip: 'Back',
            icon: Icons.arrow_back,
            onPressed: () => Navigator.of(context).maybePop(),
          )
        : null;

    final pathLabel =
        _session.displayedPath ?? widget.initialPath ?? 'Hermes files';
    final rootTooltip = _session.rootLabel != null
        ? 'Open ${_session.rootLabel}'
        : 'Open root folder';
    final entries = _session.entries;
    final directoryLoaded = _session.directory != null;
    final firstLoad = !directoryLoaded && _session.loading;

    return PopScope(
      canPop: !_session.canGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _session.canGoBack) {
          unawaited(_session.goBack());
        }
      },
      child: Scaffold(
        appBar: WingAppBar(
          context: context,
          leading: leading,
          automaticallyImplyLeading: false,
          title: Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          contextRow: Tooltip(
            message: pathLabel,
            child: Text(
              pathLabel,
              key: const ValueKey('server-files-current-path'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tokens.typography.label.copyWith(color: tokens.muted),
            ),
          ),
          contextHeight: 36,
          backgroundColor: tokens.raised,
          surfaceTintColor: Colors.transparent,
          shape: Border(bottom: BorderSide(color: tokens.border)),
          actions: [
            _iconAction(
              key: const ValueKey('server-files-up'),
              tooltip: 'Parent folder',
              icon: Icons.arrow_upward,
              onPressed: _session.canGoUp
                  ? () => unawaited(_session.openParent())
                  : null,
            ),
            _iconAction(
              key: const ValueKey('server-files-root'),
              tooltip: rootTooltip,
              icon: Icons.home_outlined,
              onPressed: _session.canGoRoot
                  ? () => unawaited(_session.openRoot())
                  : null,
            ),
            if (_session.filePicker != null)
              _iconAction(
                key: const ValueKey('server-files-upload'),
                tooltip: 'Upload file',
                icon: Icons.upload_file_outlined,
                onPressed: _session.canUpload
                    ? () => unawaited(_uploadFile())
                    : null,
              ),
            _iconAction(
              key: const ValueKey('server-files-new-folder'),
              tooltip: 'New folder',
              icon: Icons.create_new_folder_outlined,
              onPressed: _session.canCreateFolder
                  ? () => unawaited(_openNewFolderDialog())
                  : null,
            ),
          ],
        ),
        body: StudioPageLoading(
          active: _session.showHeaderLoading,
          label: _session.activeOperationLabel ?? 'Loading files',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StudioOperationBanner.controlled(
                controller: _operation,
                bannerKey: const ValueKey('server-files-operation-banner'),
                pulseBoxKey: const ValueKey('server-files-operation-pulse-box'),
                settledBoxKey: const ValueKey(
                  'server-files-operation-settled-box',
                ),
                successIndicatorKey: const ValueKey(
                  'server-files-operation-success-icon',
                ),
                dismissKey: const ValueKey('server-files-operation-dismiss'),
                dismissTooltip: 'Dismiss upload status',
              ),
              Expanded(
                child: StudioRefresh(
                  available: directoryLoaded,
                  enabled: !_session.busy,
                  onRefresh: () => _session.refresh(),
                  label: 'Refreshing files',
                  child: CustomScrollView(
                    key: const ValueKey('server-files-scroll'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      if (_session.error case final error?)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(
                            WingSpacing.lg,
                            WingSpacing.md,
                            WingSpacing.lg,
                            WingSpacing.sm,
                          ),
                          sliver: SliverToBoxAdapter(
                            child: StudioRetryNotice(
                              key: const ValueKey('server-files-error'),
                              message: error,
                              onRetry: _session.busy
                                  ? null
                                  : () => unawaited(_session.retry()),
                              busy: _session.busy,
                            ),
                          ),
                        ),
                      if (firstLoad)
                        const SliverFillRemaining(
                          hasScrollBody: false,
                          child: SizedBox.shrink(),
                        )
                      else if (directoryLoaded && entries.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.all(WingSpacing.xl),
                              child: Text(
                                'This folder is empty.',
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(color: tokens.muted),
                              ),
                            ),
                          ),
                        )
                      else if (directoryLoaded)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(
                            WingSpacing.lg,
                            WingSpacing.md,
                            WingSpacing.lg,
                            WingSpacing.xl,
                          ),
                          sliver: DecoratedSliver(
                            decoration: BoxDecoration(
                              color: tokens.raised,
                              borderRadius: WingRadius.card,
                              border: Border.all(color: tokens.border),
                            ),
                            sliver: SliverList.separated(
                              itemCount: entries.length,
                              separatorBuilder: (_, _) => Divider(
                                height: 1,
                                indent: WingSpacing.md,
                                endIndent: WingSpacing.md,
                                color: tokens.border,
                              ),
                              itemBuilder: (context, index) =>
                                  _entryRow(context, entries[index]),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NewFolderDialog extends StatefulWidget {
  const _NewFolderDialog({required this.session});

  final ServerFilesWorkspaceSession session;

  @override
  State<_NewFolderDialog> createState() => _NewFolderDialogState();
}

class _NewFolderDialogState extends State<_NewFolderDialog> {
  final _controller = TextEditingController();
  bool _pending = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _controller.text.trim();
    if (_pending || name.isEmpty) return;
    setState(() {
      _pending = true;
      _error = null;
    });
    final created = await widget.session.createFolder(name);
    if (!mounted) return;
    if (created) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _pending = false;
        _error =
            widget.session.error ??
            'Could not create this folder. Check the name and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_pending,
    child: StudioDialog(
      scrollable: true,
      title: const Text('New folder'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            viewportSelection(
              TextField(
                key: const ValueKey('server-files-new-folder-input'),
                controller: _controller,
                enabled: !_pending,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => unawaited(_submit()),
                decoration: const InputDecoration(labelText: 'Folder name'),
                selectionWidthStyle: .tight,
              ),
            ),
            if (_error case final error?) ...[
              const SizedBox(height: WingSpacing.sm),
              StudioError(error),
            ],
          ],
        ),
      ),
      actions: [
        StudioFormActions(
          cancelKey: const ValueKey('server-files-new-folder-cancel'),
          confirmKey: const ValueKey('server-files-new-folder-confirm'),
          cancelLabel: 'Cancel',
          confirmLabel: 'Create folder',
          busy: _pending,
          progressLabel: 'Creating folder',
          onCancel: _pending ? null : () => Navigator.of(context).pop(),
          onConfirm: _pending || _controller.text.trim().isEmpty
              ? null
              : () => unawaited(_submit()),
        ),
      ],
    ),
  );
}

class _DeleteItemDialog extends StatefulWidget {
  const _DeleteItemDialog({required this.session, required this.entry});

  final ServerFilesWorkspaceSession session;
  final ServerReferenceEntry entry;

  @override
  State<_DeleteItemDialog> createState() => _DeleteItemDialogState();
}

class _DeleteItemDialogState extends State<_DeleteItemDialog> {
  bool _pending = false;
  String? _error;

  Future<void> _confirm() async {
    if (_pending) return;
    setState(() {
      _pending = true;
      _error = null;
    });
    final deleted = await widget.session.deleteItem(widget.entry);
    if (!mounted) return;
    if (deleted) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _pending = false;
        _error =
            widget.session.error ??
            'Could not delete "${widget.entry.name}". Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    return PopScope(
      canPop: !_pending,
      child: StudioDialog(
        scrollable: true,
        title: Text(entry.directory ? 'Delete folder?' : 'Delete file?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              entry.directory
                  ? 'Permanently delete "${entry.name}" and all files and subfolders inside it on the server? This cannot be undone.'
                  : 'Permanently delete "${entry.name}" on the server? This cannot be undone.',
            ),
            if (_error case final error?) ...[
              const SizedBox(height: WingSpacing.sm),
              StudioError(error),
            ],
          ],
        ),
        actions: [
          StudioFormActions(
            cancelKey: const ValueKey('server-files-delete-cancel'),
            confirmKey: const ValueKey('server-files-delete-confirm'),
            cancelLabel: 'Cancel',
            confirmLabel: entry.directory ? 'Delete folder' : 'Delete file',
            confirmIcon: Icons.delete_outline,
            destructive: true,
            busy: _pending,
            progressLabel: entry.directory
                ? 'Deleting folder'
                : 'Deleting file',
            onCancel: _pending ? null : () => Navigator.of(context).pop(),
            onConfirm: _pending ? null : () => unawaited(_confirm()),
          ),
        ],
      ),
    );
  }
}

class _RenameItemDialog extends StatefulWidget {
  const _RenameItemDialog({required this.session, required this.entry});

  final ServerFilesWorkspaceSession session;
  final ServerReferenceEntry entry;

  @override
  State<_RenameItemDialog> createState() => _RenameItemDialogState();
}

class _RenameItemDialogState extends State<_RenameItemDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.entry.name,
  );
  bool _pending = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final trimmed = _controller.text.trim();
    if (_pending || trimmed.isEmpty || trimmed == widget.entry.name) return;
    if (trimmed == '.' ||
        trimmed == '..' ||
        trimmed.contains('/') ||
        trimmed.contains('\\')) {
      setState(() {
        _error = 'Enter a valid name without path separators.';
      });
      return;
    }
    setState(() {
      _pending = true;
      _error = null;
    });
    final renamed = await widget.session.renameEntry(widget.entry, trimmed);
    if (!mounted) return;
    if (renamed != null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _pending = false;
        _error =
            widget.session.error ??
            'Could not rename "${widget.entry.name}". Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final trimmed = _controller.text.trim();
    final canSubmit = !_pending && trimmed.isNotEmpty && trimmed != entry.name;
    return PopScope(
      canPop: !_pending,
      child: StudioDialog(
        scrollable: true,
        title: Text(entry.directory ? 'Rename folder' : 'Rename file'),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              viewportSelection(
                TextField(
                  key: const ValueKey('server-files-rename-input'),
                  controller: _controller,
                  enabled: !_pending,
                  autofocus: true,
                  onChanged: (_) => setState(() => _error = null),
                  onSubmitted: (_) => unawaited(_submit()),
                  decoration: InputDecoration(
                    labelText: entry.directory ? 'Folder name' : 'File name',
                  ),
                  selectionWidthStyle: .tight,
                ),
              ),
              if (_error case final error?) ...[
                const SizedBox(height: WingSpacing.sm),
                StudioError(error),
              ],
            ],
          ),
        ),
        actions: [
          StudioFormActions(
            cancelKey: const ValueKey('server-files-rename-cancel'),
            confirmKey: const ValueKey('server-files-rename-confirm'),
            cancelLabel: 'Cancel',
            confirmLabel: entry.directory ? 'Rename folder' : 'Rename file',
            busy: _pending,
            progressLabel: entry.directory
                ? 'Renaming folder'
                : 'Renaming file',
            onCancel: _pending ? null : () => Navigator.of(context).pop(),
            onConfirm: canSubmit ? () => unawaited(_submit()) : null,
          ),
        ],
      ),
    );
  }
}

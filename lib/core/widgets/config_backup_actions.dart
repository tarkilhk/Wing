import 'package:flutter/material.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/studio_operation_banner.dart';

final class _ScaffoldBackupOperation {
  StudioOperationController? _controller;
  int _attachments = 0;
  int _bannerHosts = 0;

  StudioOperationController attach({required bool bannerHost}) {
    _attachments++;
    if (bannerHost) _bannerHosts++;
    final existing = _controller;
    if (existing != null) return existing;
    final created = StudioOperationController();
    _controller = created;
    ConfigBackupOperationBinding._byController[created] = this;
    return created;
  }

  void detach({required bool bannerHost}) {
    if (bannerHost && _bannerHosts > 0) _bannerHosts--;
    if (_attachments > 0) _attachments--;
    if (_attachments == 0) {
      _controller?.dispose();
      _controller = null;
    }
  }
}

/// Coordinates the per-[Scaffold] [StudioOperationController] shared between
/// [ConfigBackupActions] in the app bar and [AppSettingsContent] in the body
/// across both connected and disconnected Settings routes.
abstract final class ConfigBackupOperationBinding {
  static final Expando<_ScaffoldBackupOperation> _byScaffold =
      Expando<_ScaffoldBackupOperation>('configBackupOperationByScaffold');
  static final Expando<_ScaffoldBackupOperation> _byController =
      Expando<_ScaffoldBackupOperation>('configBackupOperationByController');

  static StudioOperationController _attach(
    ScaffoldState scaffold, {
    required bool bannerHost,
  }) {
    final entry = _byScaffold[scaffold] ??= _ScaffoldBackupOperation();
    return entry.attach(bannerHost: bannerHost);
  }

  static void _detach(ScaffoldState scaffold, {required bool bannerHost}) {
    _byScaffold[scaffold]?.detach(bannerHost: bannerHost);
  }

  /// Whether at least one [StudioOperationBanner] host is currently attached to
  /// [controller].
  static bool hasBannerHost(StudioOperationController controller) =>
      (_byController[controller]?._bannerHosts ?? 0) > 0;
}

/// Ref-counted attachment linking a widget inside a [Scaffold] to that
/// scaffold's backup/restore [StudioOperationController].
final class ConfigBackupOperationHandle {
  ConfigBackupOperationHandle({required this.bannerHost});

  final bool bannerHost;
  ScaffoldState? _scaffold;
  StudioOperationController? _controller;

  StudioOperationController? sync(
    BuildContext context, {
    StudioOperationController? explicit,
  }) {
    if (explicit != null) {
      detach();
      return explicit;
    }
    final scaffold = Scaffold.maybeOf(context);
    if (identical(scaffold, _scaffold)) {
      return _controller;
    }
    detach();
    if (scaffold == null) return null;
    _scaffold = scaffold;
    _controller = ConfigBackupOperationBinding._attach(
      scaffold,
      bannerHost: bannerHost,
    );
    return _controller;
  }

  void detach() {
    final scaffold = _scaffold;
    if (scaffold != null) {
      ConfigBackupOperationBinding._detach(scaffold, bannerHost: bannerHost);
      _scaffold = null;
      _controller = null;
    }
  }
}

/// App-wide configuration actions, shared by both settings navigation paths.
class ConfigBackupActions extends StatefulWidget
    implements PreferredSizeWidget {
  const ConfigBackupActions({
    super.key,
    this.onBackup,
    this.onRestore,
    this.onBackupWithOperation,
    this.onRestoreWithOperation,
    this.operationController,
  }) : assert(onBackup != null || onBackupWithOperation != null),
       assert(onRestore != null || onRestoreWithOperation != null);

  final Future<void> Function()? onBackup;
  final Future<void> Function()? onRestore;
  final Future<void> Function(StudioOperationController? operation)?
  onBackupWithOperation;
  final Future<void> Function(StudioOperationController? operation)?
  onRestoreWithOperation;
  final StudioOperationController? operationController;

  // Both settings routes pass this pair as one app-bar action. Publish its
  // full width so the shared header measures the space left for its title.
  @override
  Size get preferredSize => const Size(96, 48);

  @override
  State<ConfigBackupActions> createState() => _ConfigBackupActionsState();
}

class _ConfigBackupActionsState extends State<ConfigBackupActions> {
  final _operationHandle = ConfigBackupOperationHandle(bannerHost: false);
  StudioOperationController? _operation;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _operation = _operationHandle.sync(
      context,
      explicit: widget.operationController,
    );
  }

  @override
  void didUpdateWidget(ConfigBackupActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.operationController != widget.operationController) {
      _operation = _operationHandle.sync(
        context,
        explicit: widget.operationController,
      );
    }
  }

  @override
  void dispose() {
    _operationHandle.detach();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _headerLoadingLabel(StudioOperationStatus? status) {
    final raw = (status?.semanticsLabel ?? status?.title ?? '').trim();
    if (raw.isEmpty) return 'Working';
    if (raw.endsWith('…')) return raw.substring(0, raw.length - 1).trim();
    if (raw.endsWith('...')) return raw.substring(0, raw.length - 3).trim();
    return raw;
  }

  Widget _buildButtons(
    StudioOperationController? controller, {
    required bool running,
  }) => SizedBox.fromSize(
    size: widget.preferredSize,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        StudioButtonPress(
          child: IconButton(
            key: const Key('settings_backup_config'),
            tooltip: 'Backup configuration',
            onPressed: _busy || running
                ? null
                : () => _run(
                    () =>
                        widget.onBackupWithOperation?.call(controller) ??
                        widget.onBackup!(),
                  ),
            icon: const Icon(Icons.upload_file),
          ),
        ),
        StudioButtonPress(
          child: IconButton(
            key: const Key('settings_restore_config'),
            tooltip: 'Restore configuration',
            onPressed: _busy || running
                ? null
                : () => _run(
                    () =>
                        widget.onRestoreWithOperation?.call(controller) ??
                        widget.onRestore!(),
                  ),
            icon: const Icon(Icons.settings_backup_restore),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final controller = _operation;
    if (controller == null) {
      return _buildButtons(null, running: false);
    }
    final hasScaffold = Scaffold.maybeOf(context) != null;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final running = controller.isRunning;
        final buttons = _buildButtons(controller, running: running);
        if (!hasScaffold) return buttons;
        return StudioPageLoading(
          active: running,
          label: _headerLoadingLabel(controller.status),
          child: buttons,
        );
      },
    );
  }
}

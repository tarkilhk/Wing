import 'selection_viewport.dart';
import 'studio_action_label.dart';
import 'studio_form_actions.dart';
import '../theme/wing_theme.dart';
import 'studio_error.dart';
import 'studio_loading.dart';
import 'studio_operation_banner.dart';
import 'package:flutter/material.dart';

import '../models/backend_update.dart';
import '../screens/backend_update_changes_screen.dart';
import '../services/backend_update_channels.dart';
import '../services/backend_update_controller.dart';

/// Backend identity and host-wide update controls for one captured connection.
class BackendVersionCard extends StatefulWidget {
  final String? connectionLabel;
  final BackendUpdateController updateController;

  const BackendVersionCard({
    super.key,
    this.connectionLabel,
    required this.updateController,
  });

  @override
  State<BackendVersionCard> createState() => _BackendVersionCardState();
}

class _BackendVersionCardState extends State<BackendVersionCard>
    with SingleTickerProviderStateMixin {
  final _logScroll = ScrollController();
  final StudioOperationController _operation = StudioOperationController();
  late final _refreshRotation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  late BackendUpdateController _controller;
  late BackendUpdatePhase _lastPhase;
  String? _lastRunningTitle;
  String? _lastRunningDetail;
  String? _lastRunningSemanticsLabel;
  bool _lastRunningSingleLineTitle = false;

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _operation.dispose();
    _logScroll.dispose();
    _refreshRotation.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _controller = widget.updateController;
    _lastPhase = _controller.phase;
    _controller.addListener(_onControllerChanged);
    _syncOperation(allowSuccessTransition: false);
    _checkOnOpen();
  }

  @override
  void didUpdateWidget(covariant BackendVersionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final suppliedControllerChanged = !identical(
      oldWidget.updateController,
      widget.updateController,
    );
    if (!suppliedControllerChanged) return;
    _controller.removeListener(_onControllerChanged);
    _controller = widget.updateController;
    _lastPhase = _controller.phase;
    _lastRunningTitle = null;
    _lastRunningDetail = null;
    _lastRunningSemanticsLabel = null;
    _lastRunningSingleLineTitle = false;
    _operation.clear();
    _controller.addListener(_onControllerChanged);
    _syncOperation(allowSuccessTransition: false);
    _checkOnOpen();
  }

  void _onControllerChanged() {
    _syncOperation(allowSuccessTransition: true);
  }

  void _syncOperation({required bool allowSuccessTransition}) {
    final controller = _controller;
    final phase = controller.phase;
    final status = controller.status;
    final isRunning =
        !controller.cloudManaged &&
        (controller.cancellationPending ||
            controller.waitingForIdle ||
            controller.starting ||
            phase == BackendUpdatePhase.starting ||
            phase == BackendUpdatePhase.running);

    if (isRunning) {
      final String title;
      String? detail;
      String? semanticsLabel;
      var singleLineTitle = false;
      if (controller.cancellationPending) {
        title = 'Cancelling backend update…';
      } else if (controller.waitingForIdle) {
        title = 'Waiting for active work to finish';
        final activeWork = status?.activeWork ?? const <String>[];
        if (activeWork.isNotEmpty) {
          detail = activeWork.join(' · ');
        } else if (status?.waitRemainingSeconds case final seconds?) {
          detail = 'Wait limit remaining: ${_waitLimit(seconds)}';
        }
      } else if (controller.starting || phase == BackendUpdatePhase.starting) {
        title = 'Starting update…';
      } else if (controller.latestLogLine case final latestLine?) {
        title = latestLine;
        semanticsLabel = 'Update ongoing: $latestLine';
        singleLineTitle = true;
      } else {
        final rawMessage = controller.message?.trim();
        title = rawMessage != null && rawMessage.isNotEmpty
            ? rawMessage
            : 'Update ongoing';
      }
      if (!_operation.isRunning ||
          _lastRunningTitle != title ||
          _lastRunningDetail != detail ||
          _lastRunningSemanticsLabel != semanticsLabel ||
          _lastRunningSingleLineTitle != singleLineTitle) {
        _lastRunningTitle = title;
        _lastRunningDetail = detail;
        _lastRunningSemanticsLabel = semanticsLabel;
        _lastRunningSingleLineTitle = singleLineTitle;
        _operation.start(
          title: title,
          detail: detail,
          semanticsLabel: semanticsLabel,
          singleLineTitle: singleLineTitle,
          trackElapsed: false,
        );
      }
    } else if (phase == BackendUpdatePhase.succeeded &&
        !controller.cloudManaged) {
      _lastRunningTitle = null;
      _lastRunningDetail = null;
      _lastRunningSemanticsLabel = null;
      _lastRunningSingleLineTitle = false;
      if (allowSuccessTransition &&
          _lastPhase != BackendUpdatePhase.succeeded) {
        final rawMessage = controller.message?.trim();
        final detail =
            rawMessage != null &&
                rawMessage.isNotEmpty &&
                rawMessage != 'Backend update succeeded'
            ? rawMessage
            : null;
        _operation.succeed(title: 'Backend update succeeded', detail: detail);
      }
    } else {
      _lastRunningTitle = null;
      _lastRunningDetail = null;
      _lastRunningSemanticsLabel = null;
      _lastRunningSingleLineTitle = false;
      _operation.clear();
    }
    _lastPhase = phase;
  }

  void _checkOnOpen() {
    final controller = _controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          identical(controller, _controller) &&
          controller.phase == BackendUpdatePhase.idle) {
        controller.checkForUpdate();
      }
    });
  }

  Future<void> _confirmAndStart() async {
    final controller = _controller;
    final approvedChannel = controller.channel;
    if (!controller.canStart) {
      return;
    }
    final label = widget.connectionLabel?.trim();
    final host = label == null || label.isEmpty ? 'this server' : label;
    final rollbackLabel =
        approvedChannel?.targetVersion ??
        controller.check?.rollbackTo ??
        approvedChannel?.name;
    final isRollback =
        controller.check?.rollbackTo != null ||
        approvedChannel?.rollback == true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StudioDialog(
        insetPadding: const EdgeInsets.all(WingSpacing.md),

        scrollable: true,
        title: Text('Update backend on $host?'),
        content: Text(
          '${isRollback && rollbackLabel != null ? 'This moves the server back to release $rollbackLabel. ' : ''}'
          '${approvedChannel != null ? 'Update the whole server using ${approvedChannel.name}. ' : 'Update the whole server. '}'
          'All profiles may disconnect while Hermes restarts.',
        ),
        actions: [
          StudioFormActions(
            onCancel: () => Navigator.pop(context, false),
            onConfirm: () => Navigator.pop(context, true),
            confirmLabel: 'Update backend',
            confirmIcon: Icons.system_update_alt,
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !identical(controller, _controller)) {
      return;
    }
    await controller.startUpdate(
      approvedChannel: approvedChannel,
      canDispatch: () => mounted && identical(controller, _controller),
    );
  }

  Future<void> _editChannel() async {
    final controller = _controller;
    final channel = controller.channel;
    if (!controller.canOpenChannelEditor) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _BackendChannelDialog(
        controller: controller,
        initial: channel,
        host: widget.connectionLabel ?? 'this server',
        isCurrent: () => mounted && identical(controller, _controller),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final controller = _controller;
      final check = controller.check;
      final channel = controller.channel;
      final status = controller.status;
      final tokens = WingTokens.of(context);
      final logStyle = tokens.typography.mono;
      final logLineHeight =
          MediaQuery.textScalerOf(context).scale(logStyle.fontSize!) *
          logStyle.height!;
      final initialCheck =
          !controller.cloudManaged &&
          check == null &&
          controller.phase == BackendUpdatePhase.idle;
      final checking =
          controller.checking ||
          initialCheck ||
          (controller.channelSaving && check == null);
      final current =
          controller.phase == BackendUpdatePhase.ready &&
          check?.updateAvailable == false &&
          check?.behind == 0;
      final checkMessage =
          controller.phase == BackendUpdatePhase.unknown &&
              !controller.requestOutstanding &&
              status == null
          ? controller.message
          : null;
      final hideAvailability =
          checking &&
          (check == null ||
              (check.updateAvailable != true &&
                  !(check.updateAvailable == false && check.behind == 0)));
      final showAvailability =
          !controller.requestOutstanding &&
          (check != null ||
              !const {
                BackendUpdatePhase.succeeded,
                BackendUpdatePhase.partial,
                BackendUpdatePhase.failed,
                BackendUpdatePhase.refused,
                BackendUpdatePhase.cancelled,
              }.contains(controller.phase));
      final connectionLabel = widget.connectionLabel ?? 'Hermes backend';
      final busy =
          checking ||
          controller.trackingLoading ||
          controller.versionLoading ||
          controller.channelSaving ||
          controller.starting ||
          controller.statusLoading;
      final animateRefresh =
          busy &&
          !MediaQuery.disableAnimationsOf(context) &&
          (ModalRoute.isCurrentOf(context) ?? true) &&
          TickerMode.valuesOf(context).enabled;
      if (animateRefresh) {
        if (!_refreshRotation.isAnimating) _refreshRotation.repeat();
      } else {
        _refreshRotation.stop();
        _refreshRotation.value = 0;
      }
      final showUpdate =
          controller.requestOutstanding ||
          (controller.updateAttempt > 0 &&
              controller.phase != BackendUpdatePhase.refused) ||
          status != null ||
          controller.statusLoading;
      final updateHandledByBanner =
          controller.cancellationPending ||
          controller.waitingForIdle ||
          controller.starting ||
          controller.phase == BackendUpdatePhase.starting ||
          controller.phase == BackendUpdatePhase.running ||
          controller.phase == BackendUpdatePhase.succeeded;
      final lines = status?.lines ?? const <String>[];
      return StudioPageLoading(
        active: busy || controller.requestOutstanding,
        label: controller.channelSaving
            ? 'Saving update channel'
            : controller.cancellationPending
            ? 'Cancelling backend update'
            : controller.starting
            ? 'Starting backend update'
            : controller.statusLoading
            ? 'Checking update progress'
            : controller.requestOutstanding
            ? 'Following backend update'
            : controller.versionLoading && !checking
            ? 'Loading server version'
            : 'Checking for updates',
        child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              WingSpacing.md,
              WingSpacing.md,
              WingSpacing.md,
              WingSpacing.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(
                        Icons.cloud_outlined,
                        size: 24,
                        color: tokens.muted,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Server version',
                            style: tokens.typography.label.copyWith(
                              color: tokens.muted,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            controller.installedVersion ??
                                (controller.versionLoading || initialCheck
                                    ? '—'
                                    : 'Version unavailable'),
                            style: tokens.typography.title,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: WingSpacing.sm),
                if (controller.versionStale) ...[
                  const StudioError(
                    'Could not refresh server version.',
                    detail: 'Showing the last known version.',
                  ),
                  const SizedBox(height: WingSpacing.sm),
                ],
                if (controller.cloudManaged)
                  Text(
                    'Updates are managed by Hermes Cloud.',
                    style: tokens.typography.body,
                  ),
                if (!controller.cloudManaged) ...[
                  if (check?.installMethod case final method?)
                    Text(
                      'Install method: $method',
                      style: tokens.typography.label.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                  if (channel != null || check?.canApply != false)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            channel?.label ?? 'Channel unavailable',
                            style: tokens.typography.label.copyWith(
                              color: tokens.muted,
                            ),
                          ),
                        ),
                        if (check?.channelSelectable != false &&
                            channel?.canSelect != false)
                          StudioButtonPress(
                            child: IconButton(
                              tooltip: 'Change update channel',
                              onPressed: controller.canOpenChannelEditor
                                  ? _editChannel
                                  : null,
                              icon: const Icon(Icons.tune, size: 18),
                            ),
                          ),
                      ],
                    ),
                  if ((check?.sourceVersion ?? channel?.targetVersion)
                      case final version?)
                    Text(
                      'Release: $version',
                      style: tokens.typography.label.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                  const Divider(height: WingSpacing.lg),
                  if (checkMessage != null)
                    StudioError(checkMessage)
                  else if (showAvailability)
                    Visibility(
                      visible: !hideAvailability,
                      maintainSize: true,
                      maintainState: true,
                      maintainAnimation: true,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Icon(
                              current
                                  ? Icons.check_circle_outline
                                  : check?.updateAvailable == true
                                  ? Icons.system_update_alt
                                  : Icons.help_outline,
                              size: 20,
                              color: current
                                  ? tokens.success
                                  : check?.updateAvailable == true
                                  ? tokens.accent
                                  : tokens.muted,
                            ),
                          ),
                          const SizedBox(width: WingSpacing.md),
                          Expanded(
                            child: Text(
                              _checkStatus(check, channel, controller.phase),
                              style: tokens.typography.body,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (showAvailability &&
                      !hideAvailability &&
                      checkMessage == null &&
                      channel?.name == 'main' &&
                      check?.updateAvailable == true &&
                      check?.behind == null &&
                      check?.commits.isEmpty == true) ...[
                    const SizedBox(height: WingSpacing.sm),
                    Text(
                      BackendUpdateChangesScreen.comparisonUnavailableMessage,
                      style: tokens.typography.label.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                  ],
                  if (check?.canApply == false)
                    const Text('Updates must be applied from the server host.'),
                  StudioOperationBanner.controlled(
                    controller: _operation,
                    padding: const EdgeInsets.symmetric(
                      vertical: WingSpacing.xs,
                    ),
                    bannerKey: const ValueKey(
                      'backend-update-operation-banner',
                    ),
                    pulseBoxKey: const ValueKey('backend-update-pulse-box'),
                    settledBoxKey: const ValueKey(
                      'backend-update-settled-box',
                    ),
                    successIndicatorKey: const ValueKey(
                      'backend-update-success-icon',
                    ),
                    dismissKey: const ValueKey(
                      'backend-update-status-dismiss',
                    ),
                    dismissTooltip: 'Dismiss update status',
                  ),
                  if (!controller.cancellationPending &&
                      controller.waitingForIdle &&
                      status?.activeWork.isNotEmpty == true &&
                      status?.waitRemainingSeconds != null) ...[
                    const SizedBox(height: WingSpacing.xs),
                    Text(
                      'Wait limit remaining: ${_waitLimit(status!.waitRemainingSeconds!)}',
                      style: tokens.typography.label.copyWith(
                        color: tokens.muted,
                      ),
                    ),
                  ],
                  if (!updateHandledByBanner &&
                      controller.phase != BackendUpdatePhase.idle &&
                      controller.phase != BackendUpdatePhase.ready &&
                      controller.message == null)
                    Text(_phaseLabel(controller.phase)),
                  if (!updateHandledByBanner &&
                      controller.message != null &&
                      controller.message != checkMessage &&
                      controller.phase != BackendUpdatePhase.refused)
                    const {
                          BackendUpdatePhase.failed,
                          BackendUpdatePhase.partial,
                        }.contains(controller.phase)
                        ? StudioError(controller.message!)
                        : Text(controller.message!),
                  if (controller.cancelError case final message?)
                    StudioError(message),
                  if (showUpdate)
                    ExpansionTile(
                      key: ValueKey((controller, controller.updateAttempt)),
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: const EdgeInsets.only(bottom: 8),
                      shape: const Border(),
                      collapsedShape: const Border(),
                      title: const Text('Update logs'),
                      subtitle: Text(
                        lines.isEmpty
                            ? controller.starting ||
                                      controller.phase ==
                                          BackendUpdatePhase.running
                                  ? 'Waiting for update output'
                                  : 'No update output received'
                            : '${lines.length} lines',
                      ),
                      children: [
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(8),
                          color: Theme.of(
                            context,
                          ).colorScheme.surfaceContainerHighest,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: 16 * logLineHeight,
                            ),
                            child: Scrollbar(
                              controller: _logScroll,
                              thumbVisibility: true,
                              child: SingleChildScrollView(
                                key: const ValueKey(
                                  'backend-update-log-scroll',
                                ),
                                controller: _logScroll,
                                primary: false,
                                child: viewportSelection(
                                  SelectableText(
                                    lines.isEmpty
                                        ? 'No update output received.'
                                        : lines.reversed.join('\n'),
                                    style: logStyle,
                                    selectionWidthStyle: .tight,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: StudioTransientErrorAnchor(
                    errorKey: controller.phase == BackendUpdatePhase.refused
                        ? (controller, controller.updateAttempt)
                        : null,
                    message: controller.phase == BackendUpdatePhase.refused
                        ? controller.message
                        : null,
                    severity: StudioErrorSeverity.error,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        if (check?.updateAvailable == true)
                          StudioButtonPress(
                            child: IconButton(
                              tooltip: 'Changes in this update',
                              onPressed:
                                  controller.checking || controller.starting
                                  ? null
                                  : () => Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) =>
                                            BackendUpdateChangesScreen(
                                              check: check!,
                                              connectionLabel: connectionLabel,
                                            ),
                                      ),
                                    ),
                              icon: const Icon(Icons.notes_outlined, size: 18),
                            ),
                          ),
                        if (check?.canStart == true && channel?.error == null)
                          StudioButtonPress(
                            child: IconButton.filled(
                              tooltip: 'Update backend',
                              onPressed: controller.canStart
                                  ? _confirmAndStart
                                  : null,
                              icon: const Icon(
                                Icons.system_update_alt,
                                size: 18,
                              ),
                            ),
                          ),
                        if (controller.showCancel)
                          StudioButtonPress(
                            child: IconButton(
                              tooltip: 'Cancel backend update',
                              onPressed: controller.canCancel
                                  ? controller.cancelUpdate
                                  : null,
                              icon: const Icon(Icons.close_rounded, size: 18),
                            ),
                          ),
                        StudioCheckAction(
                          key: const ValueKey('backend-version-check'),
                          busy: busy,
                          onCheck: () async {
                            final checkingProgress =
                                controller.requestOutstanding ||
                                controller.trackingLoading;
                            if (checkingProgress) {
                              await controller.refreshStatus();
                              return controller.phase !=
                                      BackendUpdatePhase.unknown &&
                                  controller.message == null;
                            }
                            await controller.checkForUpdate();
                            if (controller.cloudManaged) {
                              return !controller.versionStale &&
                                  controller.installedVersion != null;
                            }
                            return controller.check != null &&
                                !controller.check!.failed &&
                                controller.phase != BackendUpdatePhase.unknown;
                          },
                          builder:
                              (
                                context, {
                                required busy,
                                required confirmed,
                                required onPressed,
                              }) => StudioButtonPress(
                                child: IconButton(
                                  tooltip:
                                      controller.requestOutstanding ||
                                          controller.trackingLoading
                                      ? 'Check update progress'
                                      : controller.cloudManaged
                                      ? 'Refresh server version'
                                      : 'Check for updates',
                                  onPressed: onPressed,
                                  icon: StudioCheckIcon(
                                    icon: Icons.sync,
                                    size: 18,
                                    busy: busy,
                                    confirmed: confirmed,
                                    busyWidget: RotationTransition(
                                      turns: _refreshRotation,
                                      child: const Icon(Icons.sync, size: 18),
                                    ),
                                  ),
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
    },
  );
}

String _checkStatus(
  BackendUpdateCheck? check,
  BackendUpdateChannel? channel,
  BackendUpdatePhase phase,
) {
  if (check == null) {
    return phase == BackendUpdatePhase.unknown
        ? 'Could not check for updates.'
        : 'Update availability unknown.';
  }
  if (check.failed) return 'Could not check for updates.';
  if (check.aheadOfRelease || channel?.aheadOfRelease == true) {
    return channel?.name == 'canary'
        ? 'Newer than the canary release'
        : 'Newer than the stable release';
  }
  if (check.rollbackTo != null || channel?.rollback == true) {
    return 'Switch to an older release';
  }
  if (check.updateAvailable == true) {
    final behind = check.behind;
    return behind != null && behind > 0
        ? channel != null && channel.name != 'main'
              ? 'Release update available · $behind commit${behind == 1 ? '' : 's'}'
              : 'Update available · $behind commit${behind == 1 ? '' : 's'} behind${channel?.branch == null ? '' : ' ${channel!.branch}'}'
        : channel != null && channel.name != 'main'
        ? 'Release update available'
        : check.commits.isEmpty
        ? 'Update available · comparison unavailable'
        : 'Update available · commit count unavailable';
  }
  return check.updateAvailable == false && check.behind == 0
      ? channel == null
            ? 'Up to date'
            : 'Up to date on ${channel.name}'
      : 'Update availability unknown.';
}

String _phaseLabel(BackendUpdatePhase phase) => switch (phase) {
  BackendUpdatePhase.idle => 'Update availability unknown.',
  BackendUpdatePhase.ready => 'Update check complete',
  BackendUpdatePhase.starting => 'Starting update…',
  BackendUpdatePhase.running => 'Update ongoing',
  BackendUpdatePhase.succeeded => 'Backend update succeeded',
  BackendUpdatePhase.partial => 'Backend update partially completed',
  BackendUpdatePhase.refused => 'Backend update refused',
  BackendUpdatePhase.failed => 'Backend update failed',
  BackendUpdatePhase.cancelled => 'Backend update cancelled',
  BackendUpdatePhase.unknown => 'Backend update state unknown',
};

String _waitLimit(int seconds) {
  final minutes = seconds ~/ 60;
  final remainder = seconds % 60;
  return minutes == 0 ? '${remainder}s' : '${minutes}m ${remainder}s';
}

class _BackendChannelDialog extends StatefulWidget {
  const _BackendChannelDialog({
    required this.controller,
    required this.initial,
    required this.host,
    required this.isCurrent,
  });
  final BackendUpdateController controller;
  final BackendUpdateChannel? initial;
  final String host;
  final bool Function() isCurrent;
  @override
  State<_BackendChannelDialog> createState() => _BackendChannelDialogState();
}

class _BackendChannelDialogState extends State<_BackendChannelDialog> {
  late BackendUpdateChannel? _initial = widget.initial;
  late String? _choice = widget.initial?.name;
  bool _pending = false;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_initial == null || widget.controller.checking) {
      _loading = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _readChannel();
      });
    }
  }

  Future<void> _reload() async {
    if (_loading || _pending || !widget.isCurrent()) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    await _readChannel();
  }

  Future<void> _readChannel() async {
    await widget.controller.checkForUpdate();
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (!widget.isCurrent()) {
        _error = 'This server is no longer selected. Close this editor.';
      } else if (widget.controller.canSelectChannel) {
        _initial = widget.controller.channel;
        if (!{
          ...backendUpdateSelectableChannels,
          _initial!.name,
        }.contains(_choice)) {
          _choice = _initial!.name;
        }
      } else {
        _error =
            widget.controller.check?.channelSelectable == false
            ? 'Update channel is managed and cannot be changed.'
            : 'The current channel is unavailable. Check again to enable saving.';
      }
    });
  }

  Future<void> _save() async {
    final initial = _initial;
    final choice = _choice;
    if (_pending ||
        _loading ||
        initial == null ||
        choice == null ||
        !widget.isCurrent()) {
      return;
    }
    setState(() {
      _pending = true;
      _error = null;
    });
    final owner = widget.controller;
    if (owner.channel == null) await owner.checkForUpdate();
    if (!mounted) return;
    if (!widget.isCurrent()) {
      setState(() {
        _pending = false;
        _error = 'This server is no longer selected. Close this editor.';
      });
      return;
    }
    final track = owner.channel;
    final sameInstall =
        track != null &&
        track.installId == initial.installId &&
        track.installPath == initial.installPath &&
        track.home == initial.home;
    final saved =
        sameInstall &&
        (choice == track.name ||
            await owner.selectChannel(
              choice,
              track,
              canDispatch: () => mounted && widget.isCurrent(),
            ));
    if (!mounted) return;
    if (saved && widget.isCurrent()) {
      Navigator.pop(context);
    } else {
      setState(() {
        _pending = false;
        _error = owner.message ?? 'The channel could not be saved. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_pending,
    child: StudioDialog(
      insetPadding: const EdgeInsets.all(WingSpacing.md),

      scrollable: true,
      title: const Text('Update channel'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.host),
          const SizedBox(height: 16),
          StudioButtonPress(
            child: DropdownButtonFormField<String>(
              key: ValueKey(_initial?.name),
              initialValue: _choice,
              hint: const Text('Unavailable'),
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Channel'),
              items: [
                const DropdownMenuItem(
                  value: 'stable',
                  child: Text('Stable'),
                ),
                const DropdownMenuItem(
                  value: 'canary',
                  child: Text('Canary'),
                ),
                const DropdownMenuItem(
                  value: 'main',
                  child: Text('Main (Every commit)'),
                ),
                if (_initial != null &&
                    !backendUpdateSelectableChannels.contains(_initial!.name))
                  DropdownMenuItem(
                    value: _initial!.name,
                    child: Text(_initial!.name),
                  ),
              ],
              onChanged: _pending || _loading || _initial == null
                  ? null
                  : (value) => setState(() => _choice = value!),
            ),
          ),
          const SizedBox(height: 12),
          if (_choice != null)
            Text(switch (_choice) {
              'main' => 'Follow every commit on main.',
              'canary' => 'Follow canary prerelease builds.',
              'stable' => 'Follow published stable releases.',
              _ => 'Keep the configured preview channel.',
            }),
          const Text('Changes the whole server without installing an update.'),
          if (_error != null) StudioError(_error!),
        ],
      ),
      actions: [
        Row(
          children: [
            StudioButtonPress(
              child: IconButton(
                tooltip: 'Check update channel',
                onPressed: _loading || _pending ? null : _reload,
                icon: _loading
                    ? SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(
                          value: MediaQuery.disableAnimationsOf(context)
                              ? 0.75
                              : null,
                          strokeWidth: 2,
                          semanticsLabel: 'Checking update channel',
                        ),
                      )
                    : const Icon(Icons.sync),
              ),
            ),
            Expanded(
              child: StudioFormActions(
                onCancel: () => Navigator.pop(context),
                onConfirm:
                    _loading || _initial == null || _choice == _initial?.name
                    ? null
                    : _save,
                confirmLabel: 'Save update channel',
                busy: _pending,
                progressLabel: 'Saving update channel',
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

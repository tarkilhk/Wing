import 'dart:async';
import 'package:flutter/material.dart';
import '../models/hermes_profile.dart';
import '../models/wing_plugin.dart';
import '../services/wing_plugin_session.dart';
import '../theme/profile_colors.dart';
import '../theme/wing_theme.dart';
import 'compact_switch.dart';
import 'gateway_restart_status_panel.dart';
import 'server_connection_label.dart';
import 'studio_error.dart';
import 'studio_form_actions.dart';
import 'studio_loading.dart';
import 'studio_operation_banner.dart';
import 'web_link_scope.dart';
import 'wing_app_bar.dart';

/// Route-owned host for [WingPluginPage] when opened outside [WingPluginSettingsCard].
class WingPluginManagerPage extends StatefulWidget {
  const WingPluginManagerPage({
    super.key,
    required this.createSession,
    this.openCardsChat,
  });

  final WingPluginSession Function() createSession;
  final ValueChanged<WingCardsChatRequest>? openCardsChat;

  @override
  State<WingPluginManagerPage> createState() => _WingPluginManagerPageState();
}

class _WingPluginManagerPageState extends State<WingPluginManagerPage> {
  late final WingPluginSession _session = widget.createSession();

  @override
  void initState() {
    super.initState();
    unawaited(_session.refresh(explicit: false));
  }

  void _openCardsChat(WingCardsChatRequest request) {
    final open = widget.openCardsChat;
    if (open == null) return;
    if (mounted) Navigator.of(context).maybePop();
    open(request);
  }

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WingPluginPage(
    session: _session,
    askForCards: widget.openCardsChat == null
        ? null
        : (profile) => _openCardsChat((
            owner: _session.server.profile(profile.name).scope,
            prompt: WingCardsSetup.permissionRequest(profile.name),
          )),
    askForAllCards: widget.openCardsChat == null
        ? null
        : () {
            final request = _session.allCardsRequest;
            if (request != null) _openCardsChat(request);
          },
  );
}

enum _PluginOverflowAction { restartGateway, openGitHub }

enum _WingPluginActiveOp { updating, enabling, restarting }

/// Unified single-screen Wing plugin manager.
/// Bulk updates strictly target enabled profiles; inactive profiles stay
/// separate with individual install/enable controls.
class WingPluginPage extends StatefulWidget {
  const WingPluginPage({
    super.key,
    required this.session,
    required this.askForCards,
    required this.askForAllCards,
  });

  final WingPluginSession session;
  final ValueChanged<HermesProfile>? askForCards;
  final VoidCallback? askForAllCards;

  @override
  State<WingPluginPage> createState() => _WingPluginPageState();
}

class _WingPluginPageState extends State<WingPluginPage> {
  WingPluginSession get session => widget.session;
  final StudioOperationController _operation = StudioOperationController();
  bool _openingGitHub = false, _githubFailed = false;
  bool _wasUpdating = false;
  bool _restartDialogOpen = false;
  bool _reviewDialogOpen = false;
  WingPluginReview? _lastReview;
  String? _expandedProfile;
  _WingPluginActiveOp? _activeOp;
  String? _enablingProfileName;
  String? _enablingProfileLabel;
  String? _lastRunningTitle;
  String? _lastRunningDetail;

  @override
  void initState() {
    super.initState();
    _wasUpdating = session.updating;
    _lastReview = session.review;
    session.addListener(_operationChanged);
    _syncOperationFromSession();
    if (session.review != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          unawaited(_presentReview());
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant WingPluginPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.session, widget.session)) return;
    oldWidget.session.removeListener(_operationChanged);
    _wasUpdating = session.updating;
    _lastReview = session.review;
    _activeOp = null;
    _enablingProfileName = null;
    _enablingProfileLabel = null;
    _lastRunningTitle = null;
    _lastRunningDetail = null;
    _operation.clear();
    session.addListener(_operationChanged);
    _syncOperationFromSession();
  }

  void _startRunningOperation({required String title, String? detail}) {
    if (_operation.isRunning &&
        _lastRunningTitle == title &&
        _lastRunningDetail == detail) {
      return;
    }
    _lastRunningTitle = title;
    _lastRunningDetail = detail;
    _operation.start(title: title, detail: detail);
  }

  void _syncOperationFromSession() {
    final isUpdating = session.updating;
    final isEnabling =
        session.busy &&
        !session.updating &&
        session.operationProfileLabel != null;
    final isRestarting =
        session.busy && session.progressLabel == 'Restarting Hermes gateway';

    if (isUpdating) {
      _activeOp = _WingPluginActiveOp.updating;
      _enablingProfileName = null;
      _enablingProfileLabel = null;
      final version = session.release?.version.value;
      final activeProfile = session.activeProfile;
      final detail = activeProfile != null
          ? version != null
                ? 'Applying v$version in $activeProfile…'
                : 'Applying in $activeProfile…'
          : version != null
          ? 'Preparing v$version update…'
          : 'Preparing update…';
      _startRunningOperation(title: 'Updating Wing…', detail: detail);
      return;
    }

    if (isEnabling) {
      _activeOp = _WingPluginActiveOp.enabling;
      _enablingProfileName = session.activeProfileName;
      _enablingProfileLabel = session.operationProfileLabel;
      final label = _enablingProfileLabel ?? 'profile';
      _startRunningOperation(title: 'Enabling Wing in $label…');
      return;
    }

    if (isRestarting) {
      _activeOp = _WingPluginActiveOp.restarting;
      _enablingProfileName = null;
      _enablingProfileLabel = null;
      _startRunningOperation(title: 'Restarting Hermes gateway…');
      return;
    }

    if (session.review case final review?) {
      _activeOp = null;
      _enablingProfileName = null;
      _enablingProfileLabel = null;
      _lastRunningTitle = null;
      _lastRunningDetail = null;
      _operation.pause(
        title: 'Waiting for review',
        detail: review.requiresScanForce
            ? 'Review security scan findings for v${review.release.version.value}.'
            : 'Review v${review.release.version.value} changes to continue.',
      );
      return;
    }

    final finished = _activeOp;
    final enabledName = _enablingProfileName;
    final enabledLabel = _enablingProfileLabel;
    _activeOp = null;
    _enablingProfileName = null;
    _enablingProfileLabel = null;
    _lastRunningTitle = null;
    _lastRunningDetail = null;

    switch (finished) {
      case _WingPluginActiveOp.updating:
        final clean =
            session.error == null &&
            !session.overview.needsAttention &&
            session.profiles.every((row) => row.error == null);
        if (clean) {
          final version = session.release?.version.value;
          _operation.succeed(
            title: 'Wing updated',
            detail: session.restartRequired
                ? 'Restart the Hermes gateway to activate.'
                : version != null
                ? 'Now on v$version.'
                : null,
          );
        } else {
          _operation.clear();
        }
      case _WingPluginActiveOp.enabling:
        final row = enabledName == null
            ? null
            : session.profiles
                  .where((item) => item.profile.name == enabledName)
                  .firstOrNull;
        final succeeded =
            session.error == null &&
            row != null &&
            row.error == null &&
            row.plugin?.enabled == true;
        if (succeeded) {
          final label = enabledLabel ?? row.profile.label;
          _operation.succeed(
            title: 'Enabled Wing in $label',
            detail: row.restartRequired
                ? 'Restart the Hermes gateway to activate.'
                : null,
          );
        } else {
          _operation.clear();
        }
      case _WingPluginActiveOp.restarting:
        final waiting = session.restartObservation?.isWaiting == true;
        final succeeded =
            session.error == null && !waiting && !session.restartRequired;
        if (succeeded) {
          _operation.succeed(title: 'Gateway restarted');
        } else {
          _operation.clear();
        }
      case null:
        if (_operation.isPending ||
            (_operation.isSucceeded && session.error != null)) {
          _operation.clear();
        }
    }
  }

  void _operationChanged() {
    _syncOperationFromSession();

    final finishedUpdate = _wasUpdating && !session.updating;
    _wasUpdating = session.updating;

    final currentReview = session.review;
    final openedReview =
        currentReview != null && !identical(currentReview, _lastReview);
    _lastReview = currentReview;

    if (openedReview) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          unawaited(_presentReview());
        }
      });
    } else if (finishedUpdate &&
        session.restartRequired &&
        session.canRestart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          unawaited(_restartGateway());
        }
      });
    }
  }

  @override
  void dispose() {
    session.removeListener(_operationChanged);
    _operation.dispose();
    super.dispose();
  }

  Future<void> _openGitHub() async {
    if (_openingGitHub) return;
    setState(() {
      _openingGitHub = true;
      _githubFailed = false;
    });
    final opened = await WebLinkScope.open(
      context,
      Uri.parse(WingPluginRelease.repository),
    );
    if (!mounted) return;
    setState(() {
      _openingGitHub = false;
      _githubFailed = !opened;
    });
  }

  Future<void> _presentReview() async {
    final review = session.review;
    if (review == null || _reviewDialogOpen) return;
    _reviewDialogOpen = true;
    final tokens = WingTokens.of(context);
    final version = review.release.version.value;
    final isSingle = review.profileName != null;
    final targetsText = review.targetLabels.join(', ');
    final title = review.requiresScanForce
        ? 'Security scan caution'
        : review.isInstall
        ? 'Install Wing v$version?'
        : 'Review v$version update';
    final confirmLabel = review.requiresScanForce
        ? 'Apply update anyway'
        : isSingle
        ? 'Approve and update ${review.targetLabels.first}'
        : 'Approve and update ${review.targetLabels.length} enabled profiles';

    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => StudioDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              isSingle
                  ? '${review.isInstall ? 'Install' : 'Update'} Wing in $targetsText to v$version.'
                  : 'Update Wing to v$version in ${review.targetLabels.length} enabled ${review.targetLabels.length == 1 ? 'profile' : 'profiles'} ($targetsText). Disabled and uninstalled profiles stay untouched.',
            ),
            if (review.requiresCapabilityConsent) ...[
              const SizedBox(height: WingSpacing.md),
              _DialogDetailBox(
                title: 'New capabilities or hooks in v$version',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final line in review.capabilityDeltaLines)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          line,
                          style: tokens.typography.mono.copyWith(
                            color: tokens.accent,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (review.requiresPinReplacement) ...[
              const SizedBox(height: WingSpacing.md),
              _DialogDetailBox(
                title: 'Pinned copies (${review.pinnedLabels.join(', ')})',
                child: Text(
                  'Moves pinned copies to commit ${review.release.shortSha} from the official GitHub release. Hermes requires a forced reinstall for pinned copies; caution-level scan notices are accepted while dangerous code stays blocked.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
            if (review.scanFindings.isNotEmpty) ...[
              const SizedBox(height: WingSpacing.md),
              _DialogDetailBox(
                title: 'Security scan (${review.scanVerdict ?? 'caution'})',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final finding in review.scanFindings)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${finding.severity.toUpperCase()} · ${finding.category} (${finding.file}:${finding.line})',
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                            if (finding.description.isNotEmpty)
                              Text(
                                finding.description,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
        actions: [
          StudioFormActions(
            onCancel: () => Navigator.of(context).pop(false),
            onConfirm: () => Navigator.of(context).pop(true),
            cancelLabel: 'Cancel',
            confirmLabel: confirmLabel,
            confirmIcon: review.requiresScanForce
                ? Icons.warning_amber_outlined
                : Icons.check,
            destructive: review.requiresScanForce,
          ),
        ],
      ),
    );
    _reviewDialogOpen = false;
    if (!mounted) return;
    if (approved == true) {
      await session.confirmReview();
    } else if (identical(session.review, review)) {
      session.cancelReview();
    }
  }

  Future<void> _restartGateway() async {
    if (!session.canRestart || _restartDialogOpen) return;
    _restartDialogOpen = true;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => StudioDialog(
        title: const Text('Restart Hermes gateway?'),
        content: Text(
          'Restart ${session.server.connectionLabel} to activate the updated Wing plugin. '
          'This interrupts active work and briefly disconnects connected clients.',
        ),
        actions: [
          StudioFormActions(
            onCancel: () => Navigator.of(context).pop(false),
            onConfirm: () => Navigator.of(context).pop(true),
            confirmLabel: 'Restart gateway',
          ),
        ],
      ),
    );
    _restartDialogOpen = false;
    if (mounted && approved == true) await session.restartGateway();
  }

  Future<void> _confirmCardsChat({
    HermesProfile? singleProfile,
    List<String>? batchLabels,
  }) async {
    final targetChat = singleProfile?.label ?? 'default';
    final scopeLabels = singleProfile != null
        ? singleProfile.label
        : (batchLabels ?? const <String>[]).join(', ');
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => StudioDialog(
        title: const Text('Allow cards in chat'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Interactive forms and email drafts need the conversation.cards permission. Hermes only grants it from its local terminal.',
            ),
            const SizedBox(height: WingSpacing.md),
            _DialogDetailBox(
              title: 'What happens next',
              child: Text(
                'Wing opens a new $targetChat chat with a ready-to-send request asking Hermes to grant card permission in $scopeLabels. Review it and tap Send.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
        actions: [
          StudioFormActions(
            onCancel: () => Navigator.of(context).pop(false),
            onConfirm: () => Navigator.of(context).pop(true),
            cancelLabel: 'Cancel',
            confirmLabel: 'Open prepared request in $targetChat chat',
            confirmIcon: Icons.chat_bubble_outline,
          ),
        ],
      ),
    );
    if (!mounted || approved != true) return;
    if (singleProfile != null) {
      widget.askForCards?.call(singleProfile);
    } else {
      widget.askForAllCards?.call();
    }
  }

  Widget _buildContextRow(BuildContext context) {
    final connectionStatus = ServerConnectionScope.of(context);
    if (connectionStatus != null) {
      return ServerConnectionLabel(
        label: session.server.connectionLabel,
        includeProfiles: false,
        status: connectionStatus,
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.dns_outlined,
          size: 16,
          color: WingTokens.of(context).muted,
        ),
        const SizedBox(width: WingSpacing.sm),
        Flexible(
          child: Text(
            session.server.connectionLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }

  Widget? _buildReleasePill(BuildContext context) {
    final release = session.release;
    if (release == null) return null;
    final tokens = WingTokens.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(right: WingSpacing.xs),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.35,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.raised,
              borderRadius: WingRadius.control,
              border: Border.all(color: tokens.border.withValues(alpha: .7)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              child: Text(
                'v${release.version.value}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontSize: 11,
                  color: tokens.muted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatusBanner(BuildContext context) {
    final tokens = WingTokens.of(context);
    final overview = session.overview;
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;

    if (session.initialSkeleton) {
      return Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              _BadgeCircle(
                color: tokens.accent.withValues(alpha: .15),
                child: Icon(
                  Icons.extension_outlined,
                  size: 20,
                  color: tokens.accent.withValues(alpha: .5),
                ),
              ),
              const SizedBox(width: WingSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    StudioSkeletonBar(widthFactor: .52, height: 15),
                    const SizedBox(height: 8),
                    StudioSkeletonBar(widthFactor: .78, height: 12),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (overview.needsAttention) {
      final canRetryBulk = session.canApply;
      final action = canRetryBulk
          ? StudioButtonPress(
              child: IconButton(
                key: const ValueKey('wing-plugin-bulk-update'),
                tooltip: overview.enabledConsentCount > 0
                    ? 'Review and update enabled profiles'
                    : 'Retry failed enabled profiles',
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(48),
                  fixedSize: const Size.square(48),
                  backgroundColor: tokens.danger.withValues(alpha: .18),
                  foregroundColor: tokens.danger,
                  shape: const RoundedRectangleBorder(
                    borderRadius: WingRadius.control,
                  ),
                ),
                onPressed: () => unawaited(session.requestApply()),
                icon: const Icon(Icons.system_update_alt),
              ),
            )
          : null;
      return StudioError(
        overview.title,
        detail: overview.detail,
        icon: Icons.error_outline,
        stacked: largeText,
        action: action,
      );
    }

    final targets = session.bulkUpdateTargets;
    final hasUpdate = session.canApply && targets.isNotEmpty;
    final upToDate = overview.isUpToDate;

    final badgeColor = upToDate
        ? tokens.success.withValues(alpha: .14)
        : tokens.accent.withValues(alpha: .15);
    final badgeIcon = upToDate ? Icons.check : Icons.extension_outlined;
    final badgeIconColor = upToDate ? tokens.success : tokens.accent;

    final action = hasUpdate
        ? StudioButtonPress(
            child: IconButton.filled(
              key: const ValueKey('wing-plugin-bulk-update'),
              tooltip:
                  'Update ${targets.length} enabled ${targets.length == 1 ? 'profile' : 'profiles'} to v${session.release!.version.value}',
              style: IconButton.styleFrom(
                minimumSize: const Size.square(48),
                fixedSize: const Size.square(48),
                shape: const RoundedRectangleBorder(
                  borderRadius: WingRadius.control,
                ),
              ),
              onPressed: () => unawaited(session.requestApply()),
              icon: const Icon(Icons.system_update_alt),
            ),
          )
        : null;

    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          overview.title,
          style: tokens.typography.section.copyWith(fontSize: 15),
        ),
        const SizedBox(height: 3),
        Text(overview.detail, style: Theme.of(context).textTheme.bodySmall),
      ],
    );

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: largeText && action != null
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _BadgeCircle(
                        color: badgeColor,
                        child: Icon(badgeIcon, size: 20, color: badgeIconColor),
                      ),
                      const SizedBox(width: WingSpacing.md),
                      Expanded(child: copy),
                    ],
                  ),
                  const SizedBox(height: WingSpacing.sm),
                  Align(alignment: Alignment.centerRight, child: action),
                ],
              )
            : Row(
                children: [
                  _BadgeCircle(
                    color: badgeColor,
                    child: Icon(badgeIcon, size: 20, color: badgeIconColor),
                  ),
                  const SizedBox(width: WingSpacing.md),
                  Expanded(child: copy),
                  if (action != null) ...[
                    const SizedBox(width: WingSpacing.sm),
                    action,
                  ],
                ],
              ),
      ),
    );
  }

  Widget _buildRestartBanner(BuildContext context) {
    final tokens = WingTokens.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    return StudioError(
      'Gateway restart required',
      detail:
          'Restart ${session.server.connectionLabel} to activate the updated Wing plugin.',
      icon: Icons.restart_alt,
      severity: StudioErrorSeverity.noResult,
      stacked: largeText,
      action: StudioButtonPress(
        child: IconButton(
          key: const ValueKey('wing-plugin-restart-required-button'),
          tooltip: 'Restart Hermes gateway',
          style: IconButton.styleFrom(
            minimumSize: const Size.square(48),
            fixedSize: const Size.square(48),
            backgroundColor: tokens.warning.withValues(alpha: .18),
            foregroundColor: tokens.warning,
            shape: const RoundedRectangleBorder(
              borderRadius: WingRadius.control,
            ),
          ),
          onPressed: session.canRestart ? _restartGateway : null,
          icon: const Icon(Icons.restart_alt),
        ),
      ),
    );
  }

  Widget _buildBatchCardsBanner(BuildContext context) {
    final missing = session.enabledMissingCards;
    final tokens = WingTokens.of(context);
    final largeText = MediaQuery.textScalerOf(context).scale(16) >= 24;
    final labels = [for (final row in missing) row.profile.label];
    return StudioError(
      'Allow chat cards (${missing.length} enabled)',
      detail:
          'Forms and email drafts need terminal consent in ${labels.join(', ')}. Ask default to set up all ${missing.length}.',
      icon: Icons.shield_outlined,
      severity: StudioErrorSeverity.noResult,
      stacked: largeText,
      action: StudioButtonPress(
        child: IconButton(
          key: const ValueKey('wing-plugin-batch-cards-button'),
          tooltip: 'Ask default to allow cards in missing enabled profiles',
          style: IconButton.styleFrom(
            minimumSize: const Size.square(48),
            fixedSize: const Size.square(48),
            backgroundColor: tokens.warning.withValues(alpha: .18),
            foregroundColor: tokens.warning,
            shape: const RoundedRectangleBorder(
              borderRadius: WingRadius.control,
            ),
          ),
          onPressed: widget.askForAllCards == null
              ? null
              : () => unawaited(_confirmCardsChat(batchLabels: labels)),
          icon: const Icon(Icons.chat_bubble_outline),
        ),
      ),
    );
  }

  int _enabledSortKey(WingPluginProfile row) {
    if (row.error != null) return 0;
    if (session.activeProfileName == row.profile.name && session.updating) {
      return 1;
    }
    if (session.release != null &&
        row.plugin != null &&
        session.release!.needsUpdate(row.plugin!)) {
      return 2;
    }
    if (row.needsCardsPermission) return 3;
    return 4;
  }

  int _inactiveSortKey(WingPluginProfile row) {
    if (row.error != null) return 0;
    if (row.plugin != null && !row.plugin!.enabled) return 1;
    return 2;
  }

  Widget _buildProfileSquare(BuildContext context, HermesProfile profile) {
    final tokens = WingTokens.of(context);
    final color = profileChoiceColor(profile.name, null) ?? tokens.muted;
    final bg = profile.isDefault
        ? tokens.muted.withValues(alpha: .16)
        : color.withValues(alpha: .18);
    final fg = profile.isDefault ? tokens.onSurface : color;
    final initial = profile.label.trim().isNotEmpty
        ? profile.label.trim().substring(0, 1).toUpperCase()
        : '?';
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: const BorderRadius.all(Radius.circular(4)),
        ),
        child: SizedBox.square(
          dimension: 24,
          child: Center(
            child: profile.isDefault
                ? Icon(Icons.home_outlined, size: 14, color: fg)
                : Text(
                    initial,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: fg,
                      height: 1,
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildProfileRow(BuildContext context, WingPluginProfile row) {
    final tokens = WingTokens.of(context);
    final release = session.release;
    final isExpanded = _expandedProfile == row.profile.name;
    final isUpdatingThis =
        session.updating && session.activeProfileName == row.profile.name;
    final needsUpdate =
        row.isEnabled && release != null && release.needsUpdate(row.plugin!);
    final isReady =
        row.isEnabled &&
        row.error == null &&
        release != null &&
        !needsUpdate &&
        !row.needsCardsPermission;

    final String statusText;
    Color statusColor = tokens.muted;
    Widget? trailing;

    final btnShape = const RoundedRectangleBorder(
      borderRadius: WingRadius.control,
    );

    if (isUpdatingThis) {
      statusText = release != null
          ? 'Updating to v${release.version.value}…'
          : 'Updating…';
      statusColor = tokens.accent;
      trailing = SizedBox.square(
        dimension: 48,
        child: Center(
          child: SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              value: MediaQuery.disableAnimationsOf(context) ? 0.75 : null,
            ),
          ),
        ),
      );
    } else if (row.error != null) {
      final ver = row.plugin?.version;
      final prefix = ver != null && ver.isNotEmpty ? '$ver · ' : '';
      statusText = row.consentRequired
          ? '${prefix}New capabilities need approval'
          : row.scanBlocked
          ? '${prefix}Security scan (${row.scanVerdict ?? 'blocked'})'
          : '$prefix${row.error!}';
      statusColor = tokens.danger;
      final canRetryMutation =
          row.observed &&
          row.isRetryableFailure &&
          (row.plugin?.enabled == false
              ? session.canEnable(row.profile.name)
              : session.canApplyTo(row.profile.name));
      final canRetryRead =
          !canRetryMutation && session.canRetryProfile(row.profile.name);
      trailing = canRetryRead
          ? StudioButtonPress(
              child: IconButton(
                key: ValueKey('wing-plugin-row-retry-${row.profile.name}'),
                tooltip: 'Retry checking ${row.profile.label}',
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(48),
                  fixedSize: const Size.square(48),
                  backgroundColor: tokens.danger.withValues(alpha: .18),
                  foregroundColor: tokens.danger,
                  shape: btnShape,
                ),
                onPressed: () => unawaited(
                  session.retryProfile(row.profile.name),
                ),
                icon: const Icon(Icons.refresh),
              ),
            )
          : canRetryMutation
          ? StudioButtonPress(
              child: IconButton(
                key: ValueKey('wing-plugin-row-action-${row.profile.name}'),
                tooltip: row.consentRequired
                    ? 'Review and update ${row.profile.label}'
                    : 'Retry ${row.profile.label}',
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(48),
                  fixedSize: const Size.square(48),
                  backgroundColor: tokens.danger.withValues(alpha: .18),
                  foregroundColor: tokens.danger,
                  shape: btnShape,
                ),
                onPressed: () => unawaited(
                  row.plugin?.enabled == false
                      ? session.enable(row.profile.name)
                      : session.requestApply(profileName: row.profile.name),
                ),
                icon: const Icon(Icons.system_update_alt),
              ),
            )
          : SizedBox.square(
              dimension: 48,
              child: Icon(Icons.error_outline, size: 20, color: tokens.danger),
            );
    } else if (!row.observed) {
      statusText = session.busy ? 'Checking…' : 'Version unavailable';
    } else if (row.plugin == null) {
      statusText = 'Not installed';
      trailing = StudioButtonPress(
        child: IconButton(
          key: ValueKey('wing-plugin-row-action-${row.profile.name}'),
          tooltip: 'Install Wing in ${row.profile.label}',
          style: IconButton.styleFrom(
            minimumSize: const Size.square(48),
            fixedSize: const Size.square(48),
            foregroundColor: tokens.muted,
            side: BorderSide(color: tokens.border),
            shape: btnShape,
          ),
          onPressed: session.canApplyTo(row.profile.name)
              ? () => unawaited(
                  session.requestApply(profileName: row.profile.name),
                )
              : null,
          icon: const Icon(Icons.system_update_alt),
        ),
      );
    } else if (!row.plugin!.enabled) {
      statusText =
          '${row.plugin!.version.isEmpty ? 'Unknown' : row.plugin!.version} · Disabled';
      trailing = StudioButtonPress(
        child: IconButton(
          key: ValueKey('wing-plugin-row-action-${row.profile.name}'),
          tooltip: 'Enable Wing in ${row.profile.label}',
          style: IconButton.styleFrom(
            minimumSize: const Size.square(48),
            fixedSize: const Size.square(48),
            foregroundColor: tokens.muted,
            side: BorderSide(color: tokens.border),
            shape: btnShape,
          ),
          onPressed: session.canEnable(row.profile.name)
              ? () => unawaited(session.enable(row.profile.name))
              : null,
          icon: const Icon(Icons.power_settings_new),
        ),
      );
    } else if (needsUpdate) {
      final ver = row.plugin!.version.isEmpty ? 'Unknown' : row.plugin!.version;
      statusText = '$ver → ${release.version.value}';
      trailing = StudioButtonPress(
        child: IconButton(
          key: ValueKey('wing-plugin-row-action-${row.profile.name}'),
          tooltip:
              'Update Wing in ${row.profile.label} to v${release.version.value}',
          style: IconButton.styleFrom(
            minimumSize: const Size.square(48),
            fixedSize: const Size.square(48),
            backgroundColor: tokens.accent.withValues(alpha: .15),
            foregroundColor: tokens.accent,
            shape: btnShape,
          ),
          onPressed: session.canApplyTo(row.profile.name)
              ? () => unawaited(
                  session.requestApply(profileName: row.profile.name),
                )
              : null,
          icon: const Icon(Icons.system_update_alt),
        ),
      );
    } else if (row.needsCardsPermission) {
      final ver = row.plugin!.version.isEmpty ? 'Unknown' : row.plugin!.version;
      statusText = '$ver · Needs card permission';
      statusColor = tokens.warning;
      trailing = StudioButtonPress(
        child: IconButton(
          key: ValueKey('wing-plugin-row-cards-${row.profile.name}'),
          tooltip: 'Ask Hermes to allow cards in ${row.profile.label}',
          style: IconButton.styleFrom(
            minimumSize: const Size.square(48),
            fixedSize: const Size.square(48),
            backgroundColor: tokens.warning.withValues(alpha: .18),
            foregroundColor: tokens.warning,
            shape: btnShape,
          ),
          onPressed: widget.askForCards == null || session.busy
              ? null
              : () => unawaited(_confirmCardsChat(singleProfile: row.profile)),
          icon: const Icon(Icons.chat_bubble_outline),
        ),
      );
    } else {
      final ver = row.plugin!.version.isEmpty ? 'Unknown' : row.plugin!.version;
      statusText = release == null ? ver : '$ver · Ready';
      trailing = isReady
          ? SizedBox.square(
              dimension: 48,
              child: Tooltip(
                message: 'Up to date and ready',
                child: Icon(Icons.check, size: 20, color: tokens.success),
              ),
            )
          : null;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StudioButtonPress(
          child: InkWell(
            key: ValueKey('wing-plugin-profile-row-${row.profile.name}'),
            onTap: () => setState(() {
              _expandedProfile = isExpanded ? null : row.profile.name;
            }),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
              child: Row(
                children: [
                  _buildProfileSquare(context, row.profile),
                  const SizedBox(width: WingSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              row.profile.label,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            if (row.isPinned)
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: tokens.muted.withValues(alpha: .15),
                                  borderRadius: const BorderRadius.all(
                                    Radius.circular(4),
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 1,
                                  ),
                                  child: Text(
                                    'pinned',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(fontSize: 10.5),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          statusText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(
                            context,
                          ).textTheme.bodySmall?.copyWith(color: statusColor),
                        ),
                      ],
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: WingSpacing.sm),
                    trailing,
                  ],
                ],
              ),
            ),
          ),
        ),
        if (isExpanded) _buildExpandedDetails(context, row),
      ],
    );
  }

  Widget _buildExpandedDetails(BuildContext context, WingPluginProfile row) {
    final tokens = WingTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.muted.withValues(alpha: .04),
        border: Border(
          top: BorderSide(color: tokens.border.withValues(alpha: .45)),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(50, 10, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (row.error case final error?) ...[
              StudioError(
                error,
                detail: row.capabilityDeltaLines.isNotEmpty
                    ? row.capabilityDeltaLines.join('\n')
                    : null,
              ),
              const SizedBox(height: WingSpacing.sm),
            ],
            if (row.result case final result?) ...[
              Text(result, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: WingSpacing.sm),
            ],
            if (row.profile.label != row.profile.name) ...[
              _KeyValueLine(
                label: 'Profile ID',
                value: row.profile.name,
                mono: true,
              ),
              const SizedBox(height: 4),
            ],
            if (row.shortSha case final sha?) ...[
              _KeyValueLine(label: 'Installed commit', value: sha, mono: true),
              const SizedBox(height: 4),
            ],
            if (!row.observed)
              Text(
                row.error != null
                    ? 'Wing status could not be checked for this profile yet. Retry this profile or refresh.'
                    : 'Checking installed Wing plugin status…',
                style: Theme.of(context).textTheme.bodySmall,
              )
            else if (!row.isEnabled)
              Text(
                row.plugin == null
                    ? 'Wing is not installed here. Bulk updates skip uninstalled profiles.'
                    : 'Wing is disabled here. Bulk updates skip disabled profiles.',
                style: Theme.of(context).textTheme.bodySmall,
              )
            else
              _buildExpandedCardsSection(context, row),
          ],
        ),
      ),
    );
  }

  Widget _buildExpandedCardsSection(
    BuildContext context,
    WingPluginProfile row,
  ) {
    final tokens = WingTokens.of(context);
    final setup = row.cards;
    final tool = setup?.tool;
    final checking = session.cardsLoading && row.cardsGranted == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 16),
        Text(
          'CHAT CARDS (FORMS & EMAIL DRAFTS)',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            letterSpacing: 0.4,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: WingSpacing.sm),
        if (row.cardsError case final cardsError?) ...[
          StudioError(cardsError),
          const SizedBox(height: WingSpacing.sm),
        ],
        if (checking)
          const StudioSkeletonBar(widthFactor: .65, height: 12)
        else ...[
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Allow posting cards',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      row.cardsGranted == true
                          ? 'Hermes granted conversation.cards'
                          : 'Hermes requires terminal approval in chat',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: WingSpacing.sm),
              if (row.cardsGranted == true)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.check, size: 15, color: tokens.success),
                    const SizedBox(width: 4),
                    Text(
                      'Allowed',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: tokens.success,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                )
              else
                StudioButtonPress(
                  child: IconButton(
                    tooltip: 'Ask Hermes to allow cards in ${row.profile.label}',
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(48),
                      fixedSize: const Size.square(48),
                      backgroundColor: tokens.warning.withValues(alpha: .18),
                      foregroundColor: tokens.warning,
                      shape: const RoundedRectangleBorder(
                        borderRadius: WingRadius.control,
                      ),
                    ),
                    onPressed: widget.askForCards == null || session.busy
                        ? null
                        : () => unawaited(
                            _confirmCardsChat(singleProfile: row.profile),
                          ),
                    icon: const Icon(Icons.chat_bubble_outline),
                  ),
                ),
            ],
          ),
          if (WingCardsSetup.supported(row.plugin)) ...[
            const SizedBox(height: WingSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Interactive forms toolset',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        tool == null
                            ? 'Hermes has not listed wing_a2ui yet. Restart Hermes if needed, then refresh.'
                            : WingCardsSetup.toolset,
                        style: tool == null
                            ? Theme.of(context).textTheme.bodySmall
                            : tokens.typography.mono.copyWith(
                                fontSize: 12,
                                color: tokens.muted,
                              ),
                      ),
                    ],
                  ),
                ),
                if (tool != null)
                  CompactSwitch(
                    key: ValueKey('wing-plugin-answers-${row.profile.name}'),
                    value: tool.enabled,
                    semanticLabel:
                        'Interactive forms toolset in ${row.profile.label}',
                    onChanged: session.canToggleCardsToolset(row)
                        ? (value) => unawaited(
                            session.toggleCardsToolset(row, value),
                          )
                        : null,
                  ),
              ],
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildSkeletonProfiles(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const _SectionHeader(title: 'Enabled profiles', trailing: 'Checking…'),
      const SizedBox(height: WingSpacing.sm),
      Card(
        margin: EdgeInsets.zero,
        child: Column(
          children: [
            for (var i = 0; i < 4; i++) ...[
              if (i > 0) const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                child: Row(
                  children: [
                    StudioSkeletonBar(width: 24, height: 24, radius: 4),
                    const SizedBox(width: WingSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: const [
                          StudioSkeletonBar(widthFactor: .36, height: 13),
                          SizedBox(height: 6),
                          StudioSkeletonBar(widthFactor: .58, height: 11),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    ],
  );

  List<Widget> _buildBodyChildren(BuildContext context) {
    final tokens = WingTokens.of(context);
    final enabled = session.enabledProfiles.toList()
      ..sort((a, b) {
        final cmp = _enabledSortKey(a).compareTo(_enabledSortKey(b));
        return cmp != 0
            ? cmp
            : HermesProfile.compareForDisplay(a.profile, b.profile);
      });
    final failedReads = session.failedReadProfiles.toList()
      ..sort(
        (a, b) => HermesProfile.compareForDisplay(a.profile, b.profile),
      );
    final inactive = session.inactiveProfiles.toList()
      ..sort((a, b) {
        final cmp = _inactiveSortKey(a).compareTo(_inactiveSortKey(b));
        return cmp != 0
            ? cmp
            : HermesProfile.compareForDisplay(a.profile, b.profile);
      });
    final pending = session.pendingProfiles.toList()
      ..sort(
        (a, b) => HermesProfile.compareForDisplay(a.profile, b.profile),
      );

    final release = session.release;
    final onLatest = release == null
        ? 0
        : enabled
              .where(
                (row) =>
                    row.error == null &&
                    row.plugin != null &&
                    !release.needsUpdate(row.plugin!),
              )
              .length;

    final topNotices = <Widget>[
      if (!session.updating) _buildStatusBanner(context),
      if (_githubFailed)
        const StudioError('Could not open GitHub. Please try again.'),
      if (session.error case final error?) StudioError(error),
      if (session.releaseError case final releaseError?)
        StudioError(releaseError),
      if (session.restartObservation case final restart?
          when restart.isWaiting)
        GatewayRestartStatusPanel(
          observation: restart,
          checking: session.checkingRestartStatus,
          onCheckStatus: session.checkRestartStatus,
          checkSucceeded: () => session.error == null,
          onDismiss: session.dismissRestartObservation,
        )
      else if (session.restartRequired)
        _buildRestartBanner(context),
      if (session.enabledMissingCards.length >= 2 &&
          session.allCardsRequest != null)
        _buildBatchCardsBanner(context),
    ];

    return [
      for (var i = 0; i < topNotices.length; i++) ...[
        if (i > 0) const SizedBox(height: WingSpacing.md),
        topNotices[i],
      ],
      if (topNotices.isNotEmpty) const SizedBox(height: WingSpacing.lg),
      if (session.initialSkeleton)
        _buildSkeletonProfiles(context)
      else ...[
        if (enabled.isNotEmpty) ...[
          _SectionHeader(
            title: 'Enabled (${enabled.length})',
            trailing: release != null
                ? '$onLatest on v${release.version.value}'
                : null,
          ),
          const SizedBox(height: WingSpacing.sm),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                for (var i = 0; i < enabled.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  _buildProfileRow(context, enabled[i]),
                ],
              ],
            ),
          ),
        ],
        if (failedReads.isNotEmpty) ...[
          if (enabled.isNotEmpty) const SizedBox(height: WingSpacing.lg),
          _SectionHeader(
            title: 'Could not check (${failedReads.length})',
          ),
          const SizedBox(height: WingSpacing.sm),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: WingRadius.card,
              border: Border.all(color: tokens.danger.withValues(alpha: .45)),
            ),
            child: ClipRRect(
              borderRadius: WingRadius.card,
              child: Column(
                children: [
                  for (var i = 0; i < failedReads.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _buildProfileRow(context, failedReads[i]),
                  ],
                ],
              ),
            ),
          ),
        ],
        if (inactive.isNotEmpty) ...[
          if (enabled.isNotEmpty || failedReads.isNotEmpty)
            const SizedBox(height: WingSpacing.lg),
          _SectionHeader(
            title: 'Not enabled (${inactive.length})',
            trailing: enabled.isNotEmpty ? 'Skipped by bulk update' : null,
          ),
          const SizedBox(height: WingSpacing.sm),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: WingRadius.card,
              border: Border.all(color: tokens.border.withValues(alpha: .7)),
            ),
            child: ClipRRect(
              borderRadius: WingRadius.card,
              child: Column(
                children: [
                  for (var i = 0; i < inactive.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _buildProfileRow(context, inactive[i]),
                  ],
                ],
              ),
            ),
          ),
        ],
        if (pending.isNotEmpty) ...[
          if (enabled.isNotEmpty ||
              failedReads.isNotEmpty ||
              inactive.isNotEmpty)
            const SizedBox(height: WingSpacing.lg),
          _SectionHeader(
            title: session.busy
                ? 'Checking (${pending.length})'
                : 'Not checked (${pending.length})',
          ),
          const SizedBox(height: WingSpacing.sm),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: WingRadius.card,
              border: Border.all(color: tokens.border.withValues(alpha: .55)),
            ),
            child: ClipRRect(
              borderRadius: WingRadius.card,
              child: Column(
                children: [
                  for (var i = 0; i < pending.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _buildProfileRow(context, pending[i]),
                  ],
                ],
              ),
            ),
          ),
        ],
        if (enabled.isEmpty &&
            failedReads.isEmpty &&
            inactive.isEmpty &&
            pending.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: WingSpacing.sm),
            child: Text(
              'Profile inventory is not available yet.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) => Scaffold(
      appBar: WingAppBar(
        context: context,
        title: const Text('Wing plugin'),
        contextRow: _buildContextRow(context),
        contextActions: [?_buildReleasePill(context)],
        actions: [
          StudioButtonPress(
            child: IconButton(
              key: const ValueKey('wing-plugin-refresh-button'),
              tooltip: 'Refresh Wing plugin versions',
              onPressed: session.busy || session.updating
                  ? null
                  : () => unawaited(session.refresh(explicit: true)),
              icon: const Icon(Icons.refresh),
            ),
          ),
          StudioButtonPress(
            child: PopupMenuButton<_PluginOverflowAction>(
              key: const ValueKey('wing-plugin-overflow-button'),
              tooltip: 'More plugin options',
              icon: const Icon(Icons.more_vert),
              onSelected: (action) {
                switch (action) {
                  case _PluginOverflowAction.restartGateway:
                    unawaited(_restartGateway());
                  case _PluginOverflowAction.openGitHub:
                    unawaited(_openGitHub());
                }
              },
              itemBuilder: (context) => [
                if (session.profiles.any((row) => row.plugin != null))
                  StudioPopupMenuItem<_PluginOverflowAction>(
                    value: _PluginOverflowAction.restartGateway,
                    enabled: session.canRestart,
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.restart_alt, size: 20),
                        SizedBox(width: WingSpacing.md),
                        Flexible(child: Text('Restart Hermes gateway')),
                      ],
                    ),
                  ),
                StudioPopupMenuItem<_PluginOverflowAction>(
                  value: _PluginOverflowAction.openGitHub,
                  enabled: !_openingGitHub,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.open_in_new, size: 20),
                      SizedBox(width: WingSpacing.md),
                      Flexible(child: Text('View plugin on GitHub')),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      body: StudioPageLoading(
        active: session.loadingAny || _openingGitHub,
        label: _openingGitHub ? 'Opening GitHub' : session.progressLabel,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StudioOperationBanner.controlled(
              controller: _operation,
              bannerKey: const ValueKey('wing-plugin-operation-banner'),
              pulseBoxKey: const ValueKey('wing-plugin-operation-pulse-box'),
              settledBoxKey: const ValueKey(
                'wing-plugin-operation-settled-box',
              ),
              successIndicatorKey: const ValueKey(
                'wing-plugin-operation-success-icon',
              ),
              dismissKey: const ValueKey('wing-plugin-operation-dismiss'),
              dismissTooltip: 'Dismiss status',
            ),
            Expanded(
              child: StudioRefresh(
                available: !session.initialSkeleton,
                label: 'Checking Wing plugin versions',
                onRefresh: () async {
                  await session.refresh(explicit: true);
                },
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _buildBodyChildren(context),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _BadgeCircle extends StatelessWidget {
  const _BadgeCircle({required this.color, required this.child});
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: DecoratedBox(
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      child: SizedBox.square(dimension: 38, child: Center(child: child)),
    ),
  );
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.trailing});
  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 2,
        children: [
          Text(
            title.toUpperCase(),
            style: style?.copyWith(
              letterSpacing: 0.4,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (trailing case final trailing?) Text(trailing, style: style),
        ],
      ),
    );
  }
}

class _KeyValueLine extends StatelessWidget {
  const _KeyValueLine({
    required this.label,
    required this.value,
    this.mono = false,
  });
  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
        const SizedBox(width: WingSpacing.sm),
        Text(
          value,
          style: mono
              ? tokens.typography.mono.copyWith(
                  fontSize: 12,
                  color: tokens.onSurface,
                )
              : Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _DialogDetailBox extends StatelessWidget {
  const _DialogDetailBox({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: WingRadius.control,
        border: Border.all(color: tokens.border.withValues(alpha: .7)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(WingSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: tokens.onSurface,
              ),
            ),
            const SizedBox(height: WingSpacing.xs),
            child,
          ],
        ),
      ),
    );
  }
}

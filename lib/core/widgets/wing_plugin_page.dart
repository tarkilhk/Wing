import 'dart:async';
import 'package:flutter/material.dart';
import '../models/wing_plugin.dart';
import 'gateway_restart_status_panel.dart';
import 'web_link_scope.dart';
import '../services/wing_plugin_session.dart';
import '../theme/wing_theme.dart';
import 'studio_error.dart';
import '../models/hermes_profile.dart';
import 'studio_form_actions.dart';
import 'studio_loading.dart';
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
  final _profileRoutes = <MaterialPageRoute<void>>[];

  @override
  void initState() {
    super.initState();
    unawaited(_session.refresh(explicit: false));
  }

  void _openCardsChat(WingCardsChatRequest request) {
    final open = widget.openCardsChat;
    if (open == null) return;
    for (final route in _profileRoutes.reversed.toList()) {
      if (route.isActive) route.navigator?.removeRoute(route);
    }
    if (mounted) Navigator.of(context).maybePop();
    open(request);
  }

  Future<void> _openProfiles() async {
    if (!mounted || _profileRoutes.isNotEmpty) return;
    final route = MaterialPageRoute<void>(
      builder: (_) => WingPluginPage(
        session: _session,
        profiles: true,
        openProfiles: () {},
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
      ),
    );
    _profileRoutes.add(route);
    try {
      await Navigator.of(context).push(route);
    } finally {
      _profileRoutes.remove(route);
    }
  }

  @override
  void dispose() {
    _session.dispose();
    final routes = _profileRoutes.reversed.toList();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final route in routes) {
        final navigator = route.navigator;
        if (route.isActive && navigator != null && navigator.mounted) {
          navigator.removeRoute(route);
        }
      }
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WingPluginPage(
    session: _session,
    profiles: false,
    openProfiles: () => unawaited(_openProfiles()),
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

/// A manager or profile inventory borrowing the settings card's captured owner.
class WingPluginPage extends StatefulWidget {
  const WingPluginPage({
    super.key,
    required this.session,
    required this.profiles,
    required this.openProfiles,
    required this.askForCards,
    required this.askForAllCards,
  });
  final WingPluginSession session;
  final bool profiles;
  final VoidCallback openProfiles;
  final ValueChanged<HermesProfile>? askForCards;
  final VoidCallback? askForAllCards;

  @override
  State<WingPluginPage> createState() => _WingPluginPageState();
}

class _WingPluginPageState extends State<WingPluginPage> {
  WingPluginSession get session => widget.session;
  bool get profiles => widget.profiles;
  bool _openingGitHub = false, _githubFailed = false;
  bool _wasUpdating = false, _restartDialogOpen = false;

  @override
  void initState() {
    super.initState();
    _wasUpdating = session.updating;
    session.addListener(_operationChanged);
  }

  void _operationChanged() {
    final finishedUpdate = _wasUpdating && !session.updating;
    _wasUpdating = session.updating;
    if (finishedUpdate && session.restartRequired && session.canRestart) {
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

  Widget _restartNotice(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Expanded(
          child: StudioError(
            'Gateway restart required',
            detail:
                'Restart the Hermes gateway to activate the updated Wing plugin.',
          ),
        ),
        const SizedBox(width: 8),
        StudioButtonPress(
          child: IconButton.filledTonal(
            tooltip: 'Restart Hermes gateway',
            onPressed: session.canRestart ? _restartGateway : null,
            icon: const Icon(Icons.restart_alt),
          ),
        ),
      ],
    ),
  );

  Widget _introduction(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'Add interactive cards, email drafts and live voice to your Hermes profiles.',
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: Text(
              'GitHub · tarkilhk/wing-hermes-plugin',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Semantics(
            link: true,
            child: StudioButtonPress(
              child: IconButton(
                tooltip: 'Open Wing plugin on GitHub',
                onPressed: _openingGitHub ? null : _openGitHub,
                icon: const Icon(Icons.open_in_new),
              ),
            ),
          ),
        ],
      ),
      if (_githubFailed)
        const StudioError('Could not open GitHub. Please try again.'),
      const SizedBox(height: 24),
    ],
  );

  void _apply(BuildContext context) {
    if (profiles) Navigator.of(context).pop();
    unawaited(session.requestApply());
  }

  Widget _version(BuildContext context, String label, String value) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: 16),
        Flexible(child: Text(value, textAlign: TextAlign.end)),
      ],
    ),
  );

  Widget _review(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: WingRadius.control,
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Replace the pinned version?',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              session.reviewProfileLabel != null
                  ? 'Replace the pinned Wing version in ${session.reviewProfileLabel} with ${session.reviewRelease!.version.value} from the official GitHub release.'
                  : 'Move pinned copies to Wing ${session.reviewRelease!.version.value} from the official GitHub release, then install or update Wing in the other profiles.',
            ),
            const SizedBox(height: 12),
            const Text(
              'Hermes requires a forced reinstall for pinned copies. This accepts caution-level scan warnings; dangerous code stays blocked.',
            ),
          ],
        ),
      ),
    ),
  );

  List<Widget> _details(BuildContext context) {
    final overview = session.overview;
    final review = session.reviewRelease;
    return [
      if (review == null) _introduction(context),
      Row(
        children: [
          const Icon(Icons.dns_outlined, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(session.server.connectionLabel)),
        ],
      ),
      const SizedBox(height: 24),
      if (review != null) _review(context),
      if (review == null) ...[
        if (overview.needsAttention)
          StudioError(
            overview.title,
            detail: overview.detail,
            icon: Icons.extension_outlined,
          )
        else ...[
          Text(overview.title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(overview.detail),
        ],
      ],
      if (overview.installedVersions case final versions?)
        _version(context, 'Installed version', versions),
      _version(
        context,
        'Latest GitHub release',
        session.release?.version.value ?? 'Unavailable',
      ),
      if (session.error case final error?)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: StudioError(error),
        ),
      if (session.releaseError case final error?)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: StudioError(error),
        ),
      if (session.restartRequired) _restartNotice(context),
      if (session.restartObservation case final restart? when restart.isWaiting)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: GatewayRestartStatusPanel(
            observation: restart,
            checking: session.checkingRestartStatus,
            onCheckStatus: session.checkRestartStatus,
            checkSucceeded: () => session.error == null,
            onDismiss: session.dismissRestartObservation,
          ),
        ),
      const Divider(height: 40),
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Interactive cards',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(session.cardsSummary),
              ],
            ),
          ),
          if (session.allCardsRequest != null)
            StudioButtonPress(
              child: IconButton.filledTonal(
                tooltip: 'Ask default to enable cards in missing profiles',
                onPressed: widget.askForAllCards,
                icon: const Icon(Icons.chat_bubble_outline),
              ),
            ),
          if (session.profiles.isNotEmpty &&
              session.cardsUncheckedCount == 0 &&
              session.cardsGrantedCount == session.profiles.length)
            Icon(
              Icons.check_circle_outline,
              color: Theme.of(context).colorScheme.primary,
            ),
        ],
      ),
      if (session.cardsUncheckedCount > 0 ||
          session.allCardsRequest != null) ...[
        const SizedBox(height: 8),
        Text(
          session.cardsDetail,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
      const SizedBox(height: 20),
      StudioButtonPress(
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.people_outline),
          title: const Text('Profiles'),
          subtitle: Text(
            session.profiles.isEmpty
                ? 'Inventory unavailable'
                : overview.summary == 'Not installed'
                ? '0 of ${session.profiles.length} installed'
                : overview.summary,
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: widget.openProfiles,
        ),
      ),
    ];
  }

  Widget _cards(
    BuildContext context,
    WingPluginProfile row,
    WingCardsSetup setup,
  ) {
    final tool = setup.tool;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Interactive cards'),
          subtitle: Text(
            tool == null
                ? 'Hermes has not listed the answers toolset. Restart Hermes if required, then refresh.'
                : !tool.enabled
                ? 'Answers toolset is off'
                : setup.granted
                ? 'Answers toolset on · Cards permission granted'
                : 'Answers toolset is on',
          ),
          trailing: tool?.enabled == false
              ? StudioButtonPress(
                  child: IconButton(
                    tooltip: 'Enable answers toolset in ${row.profile.label}',
                    onPressed: session.canEnableCards(row)
                        ? () => unawaited(session.enableCards(row))
                        : null,
                    icon: const Icon(Icons.power_settings_new),
                  ),
                )
              : null,
        ),
        if (!setup.granted)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Cards permission needed'),
            subtitle: const Text(
              'Ask Hermes to grant permission in a new chat. Review the request and tap Send.',
            ),
            trailing: StudioButtonPress(
              child: IconButton(
                tooltip: 'Ask Hermes to enable cards in ${row.profile.label}',
                icon: const Icon(Icons.chat_bubble_outline),
                onPressed:
                    widget.askForCards == null ||
                        session.busy ||
                        session.reviewRelease != null
                    ? null
                    : () => widget.askForCards!(row.profile),
              ),
            ),
          ),
      ],
    );
  }

  List<Widget> _profileRows(BuildContext context) => [
    if (session.reviewRelease != null && session.reviewProfileName != null)
      _review(context),
    if (session.error case final error?) StudioError(error),
    if (session.restartRequired) _restartNotice(context),
    if (session.restartObservation case final restart? when restart.isWaiting)
      Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 12),
        child: GatewayRestartStatusPanel(
          observation: restart,
          checking: session.checkingRestartStatus,
          onCheckStatus: session.checkRestartStatus,
          checkSucceeded: () => session.error == null,
          onDismiss: session.dismissRestartObservation,
        ),
      ),
    Text(
      'Wing plugin · ${session.server.connectionLabel}',
      style: Theme.of(context).textTheme.bodySmall,
    ),
    if (session.profiles.isEmpty)
      const Padding(
        padding: EdgeInsets.only(top: 24),
        child: Text('Profile inventory is not available yet.'),
      ),
    for (final row in session.profiles) ...[
      const SizedBox(height: 20),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.person_outline, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.profile.label,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                if (row.profile.label != row.profile.name)
                  Text(
                    row.profile.name,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                const SizedBox(height: 4),
                Text(row.installedLabel),
                if (row.plugin?.pinnedSha?.isNotEmpty == true)
                  Text(
                    'Pinned version',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                if (row.error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: StudioError(error),
                  ),
                if (row.result case final result?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(result),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          StudioButtonPress(
            child: IconButton(
              tooltip: row.plugin?.enabled == false
                  ? 'Enable Wing in ${row.profile.label}'
                  : 'Install or update Wing in ${row.profile.label}',
              onPressed:
                  session.reviewRelease == null &&
                      (row.plugin?.enabled == false
                          ? session.canEnable(row.profile.name)
                          : session.canApplyTo(row.profile.name))
                  ? () => unawaited(
                      row.plugin?.enabled == false
                          ? session.enable(row.profile.name)
                          : session.requestApply(profileName: row.profile.name),
                    )
                  : null,
              icon: Icon(
                row.plugin?.enabled == false
                    ? Icons.power_settings_new
                    : Icons.system_update_alt,
              ),
            ),
          ),
        ],
      ),
      if (row.cards case final setup?) _cards(context, row, setup),
      if (row.cardsError case final message?) StudioError(message),
      const Divider(height: 24),
    ],
  ];

  Widget _footer(BuildContext context) {
    final review =
        session.reviewRelease != null &&
        (!profiles || session.reviewProfileName != null);
    final reviewLabel = session.reviewProfileLabel;
    final scopeLabel =
        (review ? reviewLabel : null) ?? session.operationProfileLabel;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '${scopeLabel ?? (session.profiles.isEmpty ? 'All profiles' : 'All ${session.profiles.length} profiles')}\n${session.server.connectionLabel}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(width: 12),
            if (review)
              StudioFormActions(
                onCancel: session.busy ? null : session.cancelReview,
                onConfirm: session.canConfirmReview
                    ? () => unawaited(session.confirmPinnedUpdate())
                    : null,
                confirmLabel: reviewLabel == null
                    ? 'Replace pinned Wing and update all profiles'
                    : 'Replace pinned Wing in $reviewLabel',
              )
            else ...[
              StudioButtonPress(
                child: IconButton(
                  tooltip: 'Refresh Wing plugin versions',
                  onPressed: session.busy
                      ? null
                      : () => unawaited(session.refresh()),
                  icon: const Icon(Icons.refresh),
                ),
              ),
              if (!session.restartRequired &&
                  session.profiles.any((row) => row.plugin != null)) ...[
                const SizedBox(width: 8),
                StudioButtonPress(
                  child: IconButton(
                    tooltip: 'Restart Hermes gateway',
                    onPressed: session.canRestart ? _restartGateway : null,
                    icon: const Icon(Icons.restart_alt),
                  ),
                ),
              ],
              if (session.canApply || session.updating) ...[
                const SizedBox(width: 8),
                StudioButtonPress(
                  child: IconButton.filled(
                    tooltip: 'Install or update Wing in all profiles',
                    onPressed: session.canApply ? () => _apply(context) : null,
                    icon: const Icon(Icons.system_update_alt),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) => Scaffold(
      appBar: WingAppBar(
        context: context,
        title: Text(profiles ? 'Profiles' : 'Wing plugin'),
      ),
      body: StudioPageLoading(
        active: session.busy || _openingGitHub,
        label: session.busy ? session.progressLabel : 'Opening GitHub',
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                key: ValueKey(session.reviewRelease),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: profiles
                      ? _profileRows(context)
                      : _details(context),
                ),
              ),
            ),
            const Divider(height: 1),
            _footer(context),
          ],
        ),
      ),
    ),
  );
}

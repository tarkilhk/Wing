import 'package:flutter/material.dart';

import '../../models/memory_layers.dart';
import '../../models/retained_memory.dart';
import '../../models/settings_edit.dart';
import '../../services/administration_repository.dart';
import '../../services/memory_layers_session.dart';
import '../../services/retained_memory_session.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/read_recovery.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';
import '../../widgets/studio_operation_banner.dart';
import 'admin_memory_provider_config_page.dart';
import 'admin_settings_page.dart';
import 'admin_widgets.dart';

class AdminMemoryPage extends StatefulWidget {
  final ProfileAdministration profile;
  const AdminMemoryPage({super.key, required this.profile});
  @override
  State<AdminMemoryPage> createState() => _AdminMemoryPageState();
}

class _AdminMemoryPageState extends State<AdminMemoryPage> {
  late final session = RetainedMemoryCatalogSession(widget.profile);
  late final layersSession = MemoryLayersSession(widget.profile);
  late bool _opening;
  late bool _animateInitialReveal;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _opening = !(session.reading.value != null && layersSession.state.settled);
    _animateInitialReveal = _opening;
    _loadInitial();
  }

  Future<void> _loadInitial() async {
    try {
      await Future.wait([session.refresh(), layersSession.refresh()]);
    } finally {
      if (mounted && _opening) {
        setState(() => _opening = false);
      }
    }
  }

  Future<void> _runExplicitRefresh(Future<void> Function() action) async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await action();
    } finally {
      if (mounted) {
        setState(() => _refreshing = false);
      }
    }
  }

  @override
  void dispose() {
    session.dispose();
    layersSession.dispose();
    super.dispose();
  }

  Future<void> _openProviderConfig(
    String providerName, {
    String? label,
    MemoryProviderConfig? initialConfig,
  }) async {
    await adminPushProfile(
      context,
      session.profile,
      (context, profile) {
        final sameProfile =
            profile.name == layersSession.profile.name &&
            !layersSession.disposed;
        return AdminMemoryProviderConfigPage(
          profile: profile,
          providerName: providerName,
          providerLabel: label,
          initialConfig: sameProfile ? initialConfig : null,
          layersSession: sameProfile ? layersSession : null,
        );
      },
    );
  }

  Future<void> _openProviderSwitcher() async {
    layersSession.clearActionError();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => _MemoryProviderSwitcherSheet(
        layersSession: layersSession,
        onConfigureProvider: (provider) async {
          Navigator.pop(sheetContext);
          await _openProviderConfig(
            provider.name,
            label: provider.displayName,
            initialConfig: layersSession.state.configFor(provider.name),
          );
        },
      ),
    );
  }

  Future<void> _openMemorySettings() async {
    await adminPushProfile(
      context,
      session.profile,
      (context, profile) => AdminSettingsPage(
        profile: profile,
        title: 'Memory settings',
        fields: memoryFields,
      ),
    );
    if (mounted) {
      layersSession.refresh();
    }
  }

  @override
  Widget build(BuildContext context) => AdminPage(
    title: 'Memory',
    scope: session.profile.label,
    actions: [
      StudioButtonPress(
        child: IconButton(
          tooltip: 'Pending memory changes',
          icon: const Icon(Icons.fact_check_outlined),
          onPressed: () => adminPushProfile(
            context,
            session.profile,
            (context, profile) => _PendingMemoryPage(profile: profile),
          ),
        ),
      ),
      StudioButtonPress(
        child: IconButton(
          tooltip: 'Memory settings',
          icon: const Icon(Icons.tune),
          onPressed: _openMemorySettings,
        ),
      ),
    ],
    child: ListenableBuilder(
      listenable: Listenable.merge([session, layersSession]),
      builder: (context, _) {
        final reading = session.reading;
        final layers = layersSession.state;
        final data = reading.value;
        final rows = data?.cards ?? const <RetainedMemoryCard>[];
        final visible = session.cards;

        final loadingActive =
            _opening || _refreshing || layers.switching || layers.savingConfig;
        final loadingLabel = layers.switching || layers.savingConfig
            ? 'Updating memory provider'
            : (_opening ? 'Loading memory' : 'Refreshing memory');

        return ReadRecovery(
          shouldRetry: () =>
              !_opening &&
              (session.reading.canRecover || layersSession.state.canRecover),
          retry: () async {
            await Future.wait([
              if (session.reading.canRecover) session.refresh(),
              if (layersSession.state.canRecover) layersSession.refresh(),
            ]);
          },
          child: StudioPageLoading(
            active: loadingActive,
            label: loadingLabel,
            child: _opening
                ? const _MemoryLoadingSkeleton()
                : TweenAnimationBuilder<double>(
                    tween: Tween(begin: _animateInitialReveal ? 0 : 1, end: 1),
                    duration:
                        !_animateInitialReveal ||
                            MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 150),
                    curve: Curves.easeOutCubic,
                    builder: (context, opacity, child) =>
                        Opacity(opacity: opacity, child: child),
                    child: StudioRefresh(
                      available: data != null,
                      enabled: !(_refreshing || reading.loading),
                      label: loadingLabel,
                      onRefresh: () => _runExplicitRefresh(() async {
                        await Future.wait([
                          session.refresh(),
                          layersSession.refresh(),
                        ]);
                      }),
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(16),
                      children: [
                        if (!(data == null &&
                            reading.error != null &&
                            layers.snapshot == null)) ...[
                          MemoryLayersCard(
                            state: layers,
                            onRefresh: () =>
                                _runExplicitRefresh(layersSession.refresh),
                            onSwitchProvider: _openProviderSwitcher,
                            onOpenProviderConfig: (providerName) =>
                                _openProviderConfig(
                                  providerName,
                                  label: layers.snapshot
                                      ?.providerNamed(providerName)
                                      ?.displayName,
                                  initialConfig: layers.activeConfig,
                                ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (reading.error case final error?)
                          AdminNotice.error(
                            '${reading.checkedAt == null ? '' : 'Last checked ${TimeOfDay.fromDateTime(reading.checkedAt!).format(context)}. '}$error',
                            retry: (_refreshing || reading.loading)
                                ? null
                                : () => _runExplicitRefresh(() async {
                                    await Future.wait([
                                      session.refresh(),
                                      if (layers.snapshot == null)
                                        layersSession.refresh(),
                                    ]);
                                  }),
                          ),
                        if (data != null) ...[
                          viewportSelection(
                            TextField(
                              decoration: const InputDecoration(
                                labelText: 'Search memories',
                                prefixIcon: Icon(Icons.search),
                              ),
                              onChanged: session.searchFor,
                              selectionWidthStyle: .tight,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Read only',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 8),
                          if (rows.isEmpty)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Nothing remembered yet',
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                                const AdminNotice(
                                  'No retained memories in this profile.',
                                ),
                                StudioButtonPress(
                                  child: TextButton(
                                    onPressed: _openMemorySettings,
                                    child: const Text('Memory settings'),
                                  ),
                                ),
                              ],
                            ),
                          if (rows.isNotEmpty && visible.isEmpty)
                            const AdminNotice('No matching memories.'),
                          for (final entry in visible)
                            StudioButtonPress(
                              child: ListTile(
                                title: Text(entry.title),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      entry.preview,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      'Source: ${entry.source.name}',
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () => adminPushProfile(
                                  context,
                                  session.profile,
                                  (context, profile) => AdminMemoryDetail(
                                    profile: profile,
                                    identity: entry.identity,
                                  ),
                                ),
                              ),
                            ),
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 8,
                            children: [
                              StudioButtonPress(
                                child: TextButton(
                                  onPressed: () => showDialog<void>(
                                    context: context,
                                    builder: (context) => StudioDialog(
                                      title: const Text('Why read only?'),
                                      content: const Text(
                                        'You can read and copy these memories. Editing and deleting are unavailable in this Wing view. Retention and character budgets are available in Memory settings.',
                                      ),
                                      actions: [
                                        StudioButtonPress(
                                          child: IconButton(
                                            tooltip: 'Close',
                                            onPressed: () =>
                                                Navigator.pop(context),
                                            icon: const Icon(Icons.close),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  child: const Text('Why read only?'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                      ),
                    ),
                  ),
          ),
        );
      },
    ),
  );
}

class _MemoryLoadingSkeleton extends StatelessWidget {
  const _MemoryLoadingSkeleton();

  static const _titleFactors = [0.42, 0.56, 0.36];
  static const _previewLineOneFactors = [0.92, 0.84, 0.88];
  static const _previewLineTwoFactors = [0.66, 0.74, 0.58];

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    return ExcludeSemantics(
      child: ListView(
        key: const ValueKey('memory-loading-placeholder'),
        padding: const EdgeInsets.all(16),
        children: [
          AdminGroup(
            children: const [
              ListTile(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                leading: StudioSkeletonBar(width: 22, height: 22, radius: 5),
                title: StudioSkeletonBar(height: 15, widthFactor: 0.38),
                subtitle: Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: StudioSkeletonBar(height: 12, widthFactor: 0.68),
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                leading: StudioSkeletonBar(width: 22, height: 22, radius: 5),
                title: StudioSkeletonBar(height: 15, widthFactor: 0.44),
                subtitle: Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: StudioSkeletonBar(height: 12, widthFactor: 0.76),
                ),
                trailing: StudioSkeletonBar(width: 20, height: 20, radius: 4),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              border: Border.all(color: tokens.border),
              borderRadius: WingRadius.control,
            ),
            child: const Row(
              children: [
                StudioSkeletonBar(width: 18, height: 18, radius: 9),
                SizedBox(width: 12),
                Expanded(
                  child: StudioSkeletonBar(height: 14, widthFactor: 0.42),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const Align(
            alignment: AlignmentDirectional.centerStart,
            child: StudioSkeletonBar(height: 11, width: 72),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < _titleFactors.length; i++)
            ListTile(
              title: StudioSkeletonBar(
                height: 15,
                widthFactor: _titleFactors[i],
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 6),
                  StudioSkeletonBar(
                    height: 12,
                    widthFactor: _previewLineOneFactors[i],
                  ),
                  const SizedBox(height: 6),
                  StudioSkeletonBar(
                    height: 12,
                    widthFactor: _previewLineTwoFactors[i],
                  ),
                  const SizedBox(height: 6),
                  const StudioSkeletonBar(height: 10, widthFactor: 0.26),
                ],
              ),
              trailing: const StudioSkeletonBar(
                height: 14,
                width: 10,
                radius: 3,
              ),
            ),
        ],
      ),
    );
  }
}

class MemoryLayersCard extends StatelessWidget {
  const MemoryLayersCard({
    super.key,
    required this.state,
    required this.onRefresh,
    required this.onSwitchProvider,
    required this.onOpenProviderConfig,
  });

  final MemoryLayersState state;
  final VoidCallback onRefresh;
  final VoidCallback onSwitchProvider;
  final ValueChanged<String> onOpenProviderConfig;

  @override
  Widget build(BuildContext context) {
    final snapshot = state.snapshot;
    if (snapshot == null) {
      if (state.error != null) {
        return AdminGroup(
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              minTileHeight: 56,
              leading: const Icon(Icons.layers_outlined, size: 22),
              title: const Text(
                'Memory layers',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                state.error!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              trailing: StudioRefreshMorphButton(
                tooltip: 'Retry memory layers',
                onPressed: state.busy ? null : onRefresh,
              ),
            ),
          ],
        );
      }
      return const SizedBox.shrink();
    }

    final scheme = Theme.of(context).colorScheme;
    final builtinParts = <String>[
      _builtinLayerLabel(
        'MEMORY.md',
        enabled: snapshot.memoryEnabled,
        bytes: snapshot.builtinMemoryBytes,
      ),
      _builtinLayerLabel(
        'USER.md',
        enabled: snapshot.userProfileEnabled,
        bytes: snapshot.builtinUserBytes,
      ),
    ];

    final activeName = snapshot.effectiveExternalProvider;
    final hasExternal = snapshot.hasExternalProvider;
    final verification = snapshot.verification;
    final activeConfig = state.activeConfig;
    final facts = activeConfig?.summaryFacts() ?? const <MemoryProviderFact>[];

    return AdminGroup(
      children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 4,
          ),
          leading: const Icon(Icons.description_outlined, size: 22),
          title: const Text(
            'Built-in layer',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            builtinParts.join(' · '),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 4,
          ),
          leading: const Icon(Icons.hub_outlined, size: 22),
          title: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                hasExternal
                    ? memoryProviderDisplayName(activeName)
                    : 'External provider',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              _VerificationBadge(verification: verification),
            ],
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (snapshot.activeProviderSummary?.description.isNotEmpty ==
                  true)
                Text(
                  snapshot.activeProviderSummary!.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                )
              else if (!hasExternal)
                Text(
                  'Using built-in profile memory files only.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              if (state.error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    state.error!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.error,
                    ),
                  ),
                ),
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (state.error != null)
                StudioRefreshMorphButton(
                  tooltip: 'Retry memory layers',
                  onPressed: state.busy ? null : onRefresh,
                ),
              if (snapshot.memoryStatusVerified)
                StudioButtonPress(
                  child: IconButton(
                    tooltip: 'Switch memory provider',
                    icon: const Icon(Icons.swap_horiz),
                    onPressed: state.busy ? null : onSwitchProvider,
                  ),
                ),
            ],
          ),
        ),
        if (hasExternal && snapshot.memoryStatusVerified)
          StudioButtonPress(
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 6,
              ),
              leading: const Icon(Icons.settings_outlined, size: 22),
              title: const Text(
                'Provider configuration',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: facts.isNotEmpty
                  ? Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        children: [
                          for (final fact in facts)
                            Text(
                              '${fact.label}: ${fact.value}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                        ],
                      ),
                    )
                  : Text(
                      state.configError ??
                          'Open schema settings for ${memoryProviderDisplayName(activeName)}.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
              trailing: const Icon(Icons.chevron_right, size: 20),
              onTap: () => onOpenProviderConfig(activeName),
            ),
          ),
      ],
    );
  }

  static String _builtinLayerLabel(
    String fileName, {
    required bool? enabled,
    required int? bytes,
  }) {
    final stateText = enabled == null ? null : (enabled ? 'On' : 'Off');
    final sizeText = bytes == null ? null : formatMemoryBytes(bytes);
    final details = [?stateText, ?sizeText];
    return details.isEmpty ? fileName : '$fileName (${details.join(', ')})';
  }
}

class _VerificationBadge extends StatelessWidget {
  const _VerificationBadge({required this.verification});

  final MemoryProviderVerification verification;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (bg, fg) = switch (verification) {
      MemoryProviderVerification.confirmedReady => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      MemoryProviderVerification.builtinOnly => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
      ),
      MemoryProviderVerification.needsConfig ||
      MemoryProviderVerification.configuredUnverified ||
      MemoryProviderVerification.unverified => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
      ),
      MemoryProviderVerification.unavailable ||
      MemoryProviderVerification.missing => (
        scheme.errorContainer,
        scheme.onErrorContainer,
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: WingRadius.control),
      child: Text(
        verification.label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg),
      ),
    );
  }
}

class _ProviderStatusBadge extends StatelessWidget {
  const _ProviderStatusBadge({required this.status});

  final MemoryProviderStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (bg, fg) = switch (status) {
      MemoryProviderStatus.ready => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      MemoryProviderStatus.needsConfig => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
      ),
      MemoryProviderStatus.unavailable || MemoryProviderStatus.missing => (
        scheme.errorContainer,
        scheme.onErrorContainer,
      ),
      MemoryProviderStatus.unknown => (
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: WingRadius.control),
      child: Text(
        status.label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg),
      ),
    );
  }
}

class _MemoryProviderSwitcherSheet extends StatefulWidget {
  const _MemoryProviderSwitcherSheet({
    required this.layersSession,
    required this.onConfigureProvider,
  });

  final MemoryLayersSession layersSession;
  final Future<void> Function(MemoryProviderSummary provider) onConfigureProvider;

  @override
  State<_MemoryProviderSwitcherSheet> createState() =>
      _MemoryProviderSwitcherSheetState();
}

class _MemoryProviderSwitcherSheetState
    extends State<_MemoryProviderSwitcherSheet> {
  final StudioOperationController _operation = StudioOperationController();

  @override
  void dispose() {
    _operation.dispose();
    super.dispose();
  }

  Future<void> _switchTo(
    String providerNameOrEmpty, {
    required String label,
  }) async {
    if (widget.layersSession.state.switching) return;
    _operation.start(
      title: 'Switching memory provider…',
      detail: 'Applying $label',
    );
    final ok = await widget.layersSession.switchProvider(providerNameOrEmpty);
    if (!mounted) return;
    _operation.clear();
    if (ok) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => StudioLoadingFrame(
    child: ListenableBuilder(
      listenable: widget.layersSession,
      builder: (context, _) {
        final state = widget.layersSession.state;
        final snapshot = state.snapshot;
        final active = snapshot?.effectiveExternalProvider ?? '';
        final providers = snapshot?.providers ?? const <MemoryProviderSummary>[];

        return StudioPageLoading(
          active: state.switching,
          label: 'Switching memory provider',
          child: SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .75,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                    child: WingModalHeader(
                      title: const Text('Memory provider'),
                      onClose: state.switching
                          ? null
                          : () => Navigator.pop(context),
                      closeLabel: 'Close',
                    ),
                  ),
                  StudioOperationBanner.controlled(
                    controller: _operation,
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    dismissTooltip: 'Dismiss memory provider status',
                  ),
                  if (state.actionError != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: AdminNotice.error(state.actionError!),
                    ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      children: [
                        AdminGroup(
                          children: [
                            StudioButtonPress(
                              child: ListTile(
                                leading: Icon(
                                  active.isEmpty
                                      ? Icons.radio_button_checked
                                      : Icons.radio_button_unchecked,
                                  color: active.isEmpty
                                      ? Theme.of(context).colorScheme.primary
                                      : null,
                                ),
                                title: const Text(
                                  'Built-in only',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                                subtitle: const Text(
                                  'Use MEMORY.md and USER.md without an external plugin.',
                                ),
                                enabled: !state.switching,
                                onTap: () async {
                                  if (active.isEmpty) {
                                    Navigator.pop(context);
                                    return;
                                  }
                                  await _switchTo('', label: 'Built-in only');
                                },
                              ),
                            ),
                            for (final provider in providers)
                              StudioButtonPress(
                                child: ListTile(
                                  leading: Icon(
                                    active == provider.name
                                        ? Icons.radio_button_checked
                                        : Icons.radio_button_unchecked,
                                    color: active == provider.name
                                        ? Theme.of(context).colorScheme.primary
                                        : null,
                                  ),
                                  title: Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          provider.displayName,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      _ProviderStatusBadge(
                                        status: provider.status,
                                      ),
                                    ],
                                  ),
                                  subtitle: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (provider.description.isNotEmpty)
                                        Text(
                                          provider.description,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      if (provider.status ==
                                          MemoryProviderStatus.needsConfig)
                                        Text(
                                          'Configure before activating.',
                                          style: Theme.of(
                                            context,
                                          ).textTheme.bodySmall,
                                        ),
                                      if (provider.status ==
                                              MemoryProviderStatus
                                                  .unavailable &&
                                          !provider.setup.dependenciesInstalled)
                                        Text(
                                          'Dependencies not installed on server.',
                                          style: Theme.of(
                                            context,
                                          ).textTheme.bodySmall,
                                        ),
                                    ],
                                  ),
                                  trailing:
                                      provider.status ==
                                          MemoryProviderStatus.missing
                                      ? null
                                      : StudioButtonPress(
                                          child: IconButton(
                                            tooltip:
                                                'Configure ${provider.displayName}',
                                            icon: const Icon(Icons.tune),
                                            onPressed: state.switching
                                                ? null
                                                : () => widget
                                                      .onConfigureProvider(
                                                        provider,
                                                      ),
                                          ),
                                        ),
                                  enabled: !state.switching,
                                  onTap: () async {
                                    if (provider.status ==
                                        MemoryProviderStatus.needsConfig) {
                                      await widget.onConfigureProvider(
                                        provider,
                                      );
                                      return;
                                    }
                                    if (active == provider.name) {
                                      Navigator.pop(context);
                                      return;
                                    }
                                    await _switchTo(
                                      provider.name,
                                      label: provider.displayName,
                                    );
                                  },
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
      },
    ),
  );
}

class AdminMemoryDetail extends StatefulWidget {
  final ProfileAdministration profile;
  final RetainedMemoryIdentity identity;
  const AdminMemoryDetail({
    super.key,
    required this.profile,
    required this.identity,
  });
  @override
  State<AdminMemoryDetail> createState() => _AdminMemoryDetailState();
}

class _AdminMemoryDetailState extends State<AdminMemoryDetail> {
  late final session = RetainedMemoryDetailSession(
    widget.profile,
    widget.identity,
  );
  @override
  void initState() {
    super.initState();
    session.refresh();
  }

  @override
  void dispose() {
    session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AdminPage(
    title: 'Retained memory',
    scope: session.profile.label,
    child: ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final reading = session.reading;
        return ReadRecovery(
          shouldRetry: () => session.reading.canRecover,
          retry: session.refresh,
          child: StudioLoadingRegion(
            available: reading.value != null,
            busy: reading.loading,
            label: 'Loading memory',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (reading.error case final error?)
                  Flexible(
                    child: SingleChildScrollView(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: AdminNotice.error(
                          '${reading.checkedAt == null ? '' : 'Last checked ${TimeOfDay.fromDateTime(reading.checkedAt!).format(context)}. '}$error',
                          retry: reading.loading ? null : session.refresh,
                        ),
                      ),
                    ),
                  ),
                if (reading.value case final data?)
                  Expanded(
                    key: const ValueKey('content'),
                    child: ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        viewportSelection(
                          SelectableText(
                            data.content,
                            selectionWidthStyle: .tight,
                          ),
                        ),
                        const SizedBox(height: 24),
                        const AdminNotice(
                          'Read only. Editing and deleting are unavailable in this Wing view.',
                        ),
                        StudioButtonPress(
                          child: TextButton(
                            onPressed: session.refresh,
                            child: const Text('Refresh'),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _PendingMemoryPage extends StatefulWidget {
  const _PendingMemoryPage({required this.profile});
  final ProfileAdministration profile;
  @override
  State<_PendingMemoryPage> createState() => _PendingMemoryPageState();
}

class _PendingMemoryPageState extends State<_PendingMemoryPage> {
  late final session = PendingMemorySession(widget.profile)..refresh();

  @override
  void dispose() {
    session.dispose();
    super.dispose();
  }

  Future<void> _decide(PendingMemoryChange item, bool approve) async {
    final action = approve ? 'Approve' : 'Discard';
    await adminConfirmAction<bool>(
      context,
      '$action this change?',
      '${widget.profile.label} · ${item.target} · ${item.id}\n'
          '${approve ? "Apply every operation in this record." : "Remove the proposal without changing memory."}',
      action: action,
      actionIcon: approve ? Icons.check : Icons.delete_outline,
      destructive: !approve,
      progressLabel: approve ? 'Applying change' : 'Discarding change',
      onConfirm: () async {
        await session.decide(item, approve: approve);
        return const AdminActionResult.completed(true);
      },
    );
  }

  @override
  Widget build(BuildContext context) => AdminPage(
    title: 'Pending changes',
    scope: widget.profile.label,
    child: ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final tokens = WingTokens.of(context);
        return StudioPageLoading(
          active: session.loading,
          label: 'Reading pending changes',
          child: StudioRefresh(
            available: true,
            enabled: !session.loading,
            label: 'Refreshing pending changes',
            onRefresh: session.refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(WingSpacing.lg),
              children: [
                if (session.gate != null)
                  Text(
                    session.gate!
                        ? 'Write approval is on'
                        : 'Write approval is off',
                    style: tokens.typography.body,
                  ),
                if (session.receipt case final receipt?) AdminNotice(receipt),
                if (session.error case final error?)
                  AdminNotice.error(error, retry: session.refresh)
                else if (!session.loading && session.items.isEmpty)
                  const AdminNotice('No pending changes.')
                else
                  for (final item in session.items)
                    ExpansionTile(
                      key: ObjectKey(item),
                      tilePadding: EdgeInsets.zero,
                      title: Text(
                        item.summary.isEmpty ? item.target : item.summary,
                      ),
                      subtitle: Text('${item.target} · ${item.origin}'),
                      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SelectableText(
                          'Record ${item.id}',
                          style: tokens.typography.label.copyWith(
                            color: tokens.muted,
                          ),
                        ),
                        if (session.applied(item))
                          const AdminNotice(
                            'Already applied. Only discard the pending record.',
                          )
                        else if (!item.readable)
                          const AdminNotice.error(
                            'The full preview is unavailable.',
                          )
                        else ...[
                          if (item.stale)
                            const AdminNotice.error(
                              'The original entry has changed.',
                            ),
                          if (item.unpinned)
                            const AdminNotice.error(
                              'The original entry was not pinned.',
                            ),
                        ],
                        for (final op in item.operations) ...[
                          const SizedBox(height: WingSpacing.md),
                          Text(
                            '${op.action} · ${op.target}',
                            style: tokens.typography.section,
                          ),
                          if (op.before case final text?) ...[
                            const SizedBox(height: WingSpacing.sm),
                            Text(
                              op.pinned ? 'Before' : 'Original fragment',
                              style: tokens.typography.label.copyWith(
                                color: tokens.muted,
                              ),
                            ),
                            viewportSelection(SelectableText(text)),
                          ],
                          if (op.after case final text?) ...[
                            const SizedBox(height: WingSpacing.sm),
                            Text(
                              op.pinned ? 'Proposed' : 'Proposed fragment',
                              style: tokens.typography.label.copyWith(
                                color: tokens.muted,
                              ),
                            ),
                            viewportSelection(SelectableText(text)),
                          ],
                        ],
                        const SizedBox(height: WingSpacing.md),
                        Wrap(
                          alignment: WrapAlignment.end,
                          spacing: WingSpacing.sm,
                          children: [
                            StudioButtonPress(
                              child: IconButton.outlined(
                                tooltip: 'Discard change',
                                onPressed: session.loading
                                    ? null
                                    : () => _decide(item, false),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ),
                            if (item.canApprove && !session.applied(item))
                              StudioButtonPress(
                                child: IconButton.filled(
                                  tooltip: 'Approve change',
                                  onPressed: session.loading
                                      ? null
                                      : () => _decide(item, true),
                                  icon: const Icon(Icons.check),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: WingSpacing.sm),
                      ],
                    ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

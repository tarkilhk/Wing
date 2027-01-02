import '../models/hermes_profile.dart';
import '../services/administration_repository.dart';
import '../models/wing_plugin.dart';
import '../services/profile_plugins_session.dart';
import '../widgets/adaptive_inspector_pane.dart';
import '../widgets/wing_plugin_settings_card.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import '../widgets/notification_channel_diagnostics.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../widgets/compact_switch.dart';
import 'package:flutter/foundation.dart';
import '../services/voice_preferences_session.dart';

import '../config/support_wing.dart';
import '../theme/profile_workspace_theme.dart';
import '../theme/wing_theme.dart';
import '../theme/wing_window_class.dart';
import '../services/background_monitoring_service.dart';
import '../services/app_preferences.dart';
import '../models/app_preferences.dart';
import '../theme/app_preferences_rendering.dart';
import '../widgets/studio_error.dart';
import '../widgets/studio_operation_banner.dart';
import '../widgets/config_backup_actions.dart';
import '../widgets/support_wing_section.dart';
import '../widgets/text_size_settings_card.dart';
import '../widgets/installed_app_version_card.dart';
import '../widgets/activity_display_settings_card.dart';
import '../widgets/quota_display_settings_card.dart';
import '../widgets/composer_action_settings.dart';
import '../widgets/navigation_menu_settings_card.dart';
import '../widgets/voice_preferences_card.dart';
import 'desktop_pane_header.dart';
import 'privacy_policy_screen.dart';
import '../widgets/diagnostic_logs_tile.dart';

enum _SettingsCategory {
  appearance(
    'Appearance',
    'Theme, accent & text size',
    Icons.palette_outlined,
  ),
  workspace(
    'Workspace & composer',
    'Menu, composer, activity & links',
    Icons.tune_outlined,
  ),
  notifications(
    'Notifications & monitoring',
    'Alerts, background & channels',
    Icons.notifications_outlined,
  ),
  voiceAndPlugins(
    'Voice & plugins',
    'Speech & Wing plugin',
    Icons.mic_none_outlined,
  ),
  about(
    'Diagnostics & about',
    'Version, logs, privacy & support',
    Icons.info_outline,
  );

  const _SettingsCategory(this.label, this.subtitle, this.icon);
  final String label;
  final String subtitle;
  final IconData icon;
}

/// Existing device preferences, shared by connected and disconnected navigation.
class AppSettingsContent extends StatefulWidget {
  const AppSettingsContent({
    super.key,
    required this.preferences,
    required this.pluginServer,
    required this.createVoiceSession,
    this.activeProfileName,
    this.openCardsChat,
    this.onRunPluginCommand,
    this.enableNotifications,
    this.backgroundMonitoringState,
    this.retryBackgroundMonitoring,
    this.openMonitoringBatterySettings,
  });

  final AppPreferences preferences;
  final AdministrationRepository? pluginServer;
  final String? activeProfileName;
  final ValueChanged<WingCardsChatRequest>? openCardsChat;
  final void Function(WorkspaceScope owner, String prompt)? onRunPluginCommand;
  final VoicePreferencesSession Function() createVoiceSession;
  final Future<void> Function()? enableNotifications;
  final ValueListenable<BackgroundMonitoringState>? backgroundMonitoringState;
  final Future<void> Function()? retryBackgroundMonitoring;
  final Future<void> Function()? openMonitoringBatterySettings;

  @override
  State<AppSettingsContent> createState() => _AppSettingsContentState();
}

class _AppSettingsContentState extends State<AppSettingsContent> {
  final _backupOperationHandle = ConfigBackupOperationHandle(bannerHost: true);
  StudioOperationController? _backupOperation;
  bool _requesting = false;
  bool _retryingMonitoring = false;
  _SettingsCategory _selectedCategory = _SettingsCategory.appearance;
  bool _inspectorOpen = true;
  late final Future<PackageInfo> _packageInfo = PackageInfo.fromPlatform();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _backupOperation = _backupOperationHandle.sync(context);
  }

  @override
  void dispose() {
    _backupOperationHandle.detach();
    super.dispose();
  }

  void _toggleInspector() => setState(() => _inspectorOpen = !_inspectorOpen);

  Future<void> _retryMonitoring() async {
    if (_retryingMonitoring) return;
    setState(() => _retryingMonitoring = true);
    try {
      await widget.retryBackgroundMonitoring!();
    } catch (_) {
      // A failed retry leaves the existing monitoring notice visible.
    } finally {
      if (mounted) setState(() => _retryingMonitoring = false);
    }
  }

  Widget _monitoringError(BuildContext context) {
    const notice = StudioError(
      'Background notifications paused.',
      framed: false,
    );
    final retry = widget.retryBackgroundMonitoring == null
        ? null
        : StudioButtonPress(
            child: IconButton(
              tooltip: 'Retry background monitoring',
              onPressed: _retryingMonitoring ? null : _retryMonitoring,
              icon: _retryingMonitoring
                  ? const SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(
                        semanticsLabel: 'Retrying background monitoring',
                        strokeWidth: 2,
                      ),
                    )
                  : const Icon(Icons.refresh),
            ),
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: StudioErrorFrame(
        child: Padding(
          padding: const EdgeInsets.all(WingSpacing.md),
          child: MediaQuery.textScalerOf(context).scale(14) > 21
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    notice,
                    if (retry != null)
                      Align(alignment: Alignment.centerRight, child: retry),
                  ],
                )
              : Row(
                  children: [
                    const Expanded(child: notice),
                    ?retry,
                  ],
                ),
        ),
      ),
    );
  }

  Future<void> _notifications() async {
    setState(() => _requesting = true);
    try {
      await widget.enableNotifications!();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Test alert sent. Check your notifications.'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        showStudioError(
          context,
          error is StateError
              ? error.message.toString()
              : 'Could not send the test notification.',
        );
      }
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<AppPreferencesState>(
        valueListenable: widget.preferences.state,
        builder: (context, state, _) => _buildSettings(context, state),
      );

  Widget _buildSettings(BuildContext context, AppPreferencesState state) {
    final windowLayout = WingWindowLayout.of(context);
    final Widget content = windowLayout.supportsInspector
        ? AdaptiveInspectorShortcutScope(
            onToggle: _toggleInspector,
            child: _buildWideDesktopSettings(context, state, windowLayout),
          )
        : _buildCompactSettings(context, state);
    final operation = _backupOperation;
    if (operation == null) return content;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StudioOperationBanner.controlled(
          controller: operation,
          bannerKey: const ValueKey('settings-backup-operation-banner'),
          pulseBoxKey: const ValueKey('settings-backup-operation-pulse-box'),
          settledBoxKey: const ValueKey(
            'settings-backup-operation-settled-box',
          ),
          successIndicatorKey: const ValueKey(
            'settings-backup-operation-success-icon',
          ),
          dismissKey: const ValueKey('settings-backup-operation-dismiss'),
          dismissTooltip: 'Dismiss backup status',
        ),
        Expanded(child: content),
      ],
    );
  }

  Widget _buildReloadCard(BuildContext context, AppPreferencesState state) =>
      Card(
        child: StudioLoadingRegion(
          available: !state.reloadControl.busy,
          busy: state.reloadControl.busy,
          label: 'Reloading settings',
          child: Column(
            children: [
              StudioButtonPress(
                child: ListTile(
                  leading: const Icon(Icons.refresh),
                  title: const Text('Reload settings'),
                  subtitle: state.reloadControl.error == null
                      ? null
                      : StudioError(state.reloadControl.error!),
                  onTap: state.reloadControl.invoke,
                ),
              ),
            ],
          ),
        ),
      );

  Widget _buildAppearanceSection(
    BuildContext context,
    AppPreferencesState state,
  ) {
    final accent = state.values.accent?.appearance ?? WorkspaceAccent.teal;
    final mode = state.theme.selected;
    return _SettingsSection(
      title: 'Appearance',
      child: Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: StudioLoadingRegion(
                available: !state.theme.busy && !state.accent.busy,
                busy: state.theme.busy || state.accent.busy,
                label: state.theme.busy ? 'Saving theme' : 'Saving accent',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _AppearancePreview(
                      mode: mode?.name ?? 'unconfigured',
                      accent: accent,
                    ),
                    if (state.needsAppearanceRepair)
                      const StudioError(
                        'Saved appearance settings need repair. Choose the affected settings below.',
                      ),
                    const SizedBox(height: 16),
                    Text('Theme', style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final option in [
                          (
                            AppThemePreference.system,
                            'System',
                            Icons.brightness_auto_outlined,
                          ),
                          (
                            AppThemePreference.light,
                            'Light',
                            Icons.light_mode_outlined,
                          ),
                          (
                            AppThemePreference.dark,
                            'Dark',
                            Icons.dark_mode_outlined,
                          ),
                        ])
                          StudioButtonPress(
                            child: ChoiceChip(
                              showCheckmark: false,
                              key: ValueKey('theme-${option.$1.name}'),
                              avatar: Icon(option.$3, size: 18),
                              label: Text(option.$2),
                              selected: mode == option.$1,
                              onSelected: state.theme.choose == null
                                  ? null
                                  : (_) => state.theme.choose!(option.$1),
                            ),
                          ),
                      ],
                    ),
                    if (state.theme.notice != null)
                      StudioError(state.theme.notice!),
                    if (state.theme.error != null)
                      StudioError(state.theme.error!),
                    const SizedBox(height: 20),
                    Text(
                      'Accent color',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final choice in AppAccentPreference.values)
                          StudioButtonPress(
                            child: ChoiceChip(
                              showCheckmark: false,
                              key: ValueKey('accent-${choice.name}'),
                              label: Text(choice.appearance.label),
                              selected: state.accent.selected == choice,
                              avatar: CircleAvatar(
                                radius: 8,
                                backgroundColor:
                                    Theme.of(context).brightness ==
                                        Brightness.dark
                                    ? choice.appearance.dark
                                    : choice.appearance.light,
                              ),
                              onSelected: state.accent.choose == null
                                  ? null
                                  : (_) => state.accent.choose!(choice),
                            ),
                          ),
                      ],
                    ),
                    if (state.accent.notice != null)
                      StudioError(state.accent.notice!),
                    if (state.accent.error != null)
                      StudioError(state.accent.error!),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            TextSizeSettingsCard(preferences: widget.preferences),
          ],
        ),
      ),
    );
  }

  Widget _buildChatSection(BuildContext context, AppPreferencesState state) =>
      _SettingsSection(
        title: 'Workspace',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NavigationMenuSettingsCard(
              state: state,
              preferences: widget.preferences,
            ),
            const SizedBox(height: 12),
            ComposerActionSettings(preferences: widget.preferences),
            const SizedBox(height: 12),
            QuotaDisplaySettingsCard(state: state),
            const SizedBox(height: 12),
            ActivityDisplaySettingsCard(state: state),
          ],
        ),
      );

  Widget _buildNotificationsSection(
    BuildContext context,
    AppPreferencesState state,
  ) => _SettingsSection(
    title: 'Notifications',
    child: Card(
      child: Column(
        children: [
          _PreferenceSwitch(
            title: 'Completed work',
            control: state.completedNotifications,
          ),
          _PreferenceSwitch(
            title: 'Needs attention',
            subtitle: 'Questions, approvals and failed turns.',
            control: state.attentionNotifications,
          ),
          _PreferenceSwitch(
            title: 'Routine Inbox',
            subtitle: 'Delivered results from scheduled tasks.',
            control: state.inboxNotifications,
          ),
          _PreferenceSwitch(
            title: 'Show message previews',
            subtitle: 'Include reply and question text in alerts.',
            control: state.notificationPreviews,
          ),
          if (widget.backgroundMonitoringState != null) ...[
            ValueListenableBuilder<BackgroundMonitoringState>(
              valueListenable: widget.backgroundMonitoringState!,
              builder: (_, monitoring, _) {
                if (_retryingMonitoring ||
                    monitoring == BackgroundMonitoringState.failed) {
                  return _monitoringError(context);
                }
                if (monitoring != BackgroundMonitoringState.batteryRestricted) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Notifications may be delayed.'),
                      if (widget.openMonitoringBatterySettings != null)
                        Builder(
                          builder: (anchor) => StudioButtonPress(
                            child: TextButton(
                              onPressed: () async {
                                const key = 'open-battery-settings';
                                dismissTransientError(anchor, errorKey: key);
                                try {
                                  await widget.openMonitoringBatterySettings!();
                                } catch (_) {
                                  if (anchor.mounted) {
                                    showTransientError(
                                      anchor,
                                      'Could not open battery settings.',
                                      errorKey: key,
                                      icon: Icons.battery_alert_outlined,
                                    );
                                  }
                                }
                              },
                              child: const Text('Allow background activity'),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ],
          const Divider(height: 1),
          StudioButtonPress(
            child: ListTile(
              leading: const Icon(Icons.notifications_outlined),
              title: widget.backgroundMonitoringState == null
                  ? const Text('Test notification')
                  : ValueListenableBuilder<BackgroundMonitoringState>(
                      valueListenable: widget.backgroundMonitoringState!,
                      builder: (_, monitoring, _) => Text(
                        monitoring ==
                                BackgroundMonitoringState.permissionRequired
                            ? 'Enable notifications'
                            : 'Test notification',
                      ),
                    ),
              trailing: const Icon(Icons.chevron_right),
              onTap: _requesting ? null : _notifications,
            ),
          ),
          const NotificationChannelDiagnostics(),
        ],
      ),
    ),
  );

  Widget _buildVoiceSection(BuildContext context) => _SettingsSection(
    title: 'Voice',
    child: Card(
      child: StudioButtonPress(
        child: ListTile(
          key: const ValueKey('voice-settings'),
          leading: const Icon(Icons.mic_none),
          title: const Text('Voice input and output'),
          subtitle: const Text('Processing, Android voices and read-aloud.'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => VoicePreferencesPage(
                createSession: widget.createVoiceSession,
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _buildHermesSection(BuildContext context) {
    final server = widget.pluginServer;
    final profileName = widget.activeProfileName ?? 'default';
    return _SettingsSection(
      title: 'Hermes',
      child: WingPluginSettingsCard(
        key: ValueKey((server, profileName)),
        openCardsChat: widget.openCardsChat,
        onRunPluginCommand: server == null ? null : widget.onRunPluginCommand,
        createPluginsSession: server == null
            ? null
            : () => ProfilePluginsSession(server.profile(profileName)),
      ),
    );
  }

  Widget _buildAboutSection(BuildContext context) => _SettingsSection(
    title: 'About',
    child: Card(
      child: Column(
        children: [
          const InstalledAppVersionCard(),
          const Divider(height: 1),
          if (defaultTargetPlatform == TargetPlatform.android) ...[
            const DiagnosticLogsTile(),
            const Divider(height: 1),
          ],
          StudioButtonPress(
            child: ListTile(
              key: const ValueKey('privacy-policy'),
              leading: const Icon(Icons.privacy_tip_outlined),
              title: const Text('Privacy policy'),
              subtitle: const Text('How your data is stored and used.'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => const PrivacyPolicyScreen()),
              ),
            ),
          ),
          const Divider(height: 1),
          SupportWingSection(
            githubUri: wingGitHubSponsorsUri,
            koFiUri: wingKoFiUri,
          ),
        ],
      ),
    ),
  );

  Widget _buildCompactSettings(
    BuildContext context,
    AppPreferencesState state,
  ) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (state.reloadControl.visible) _buildReloadCard(context, state),
              _buildAppearanceSection(context, state),
              _buildChatSection(context, state),
              Padding(
                padding: const EdgeInsets.only(bottom: 24),
                child: _webLinkSettings(context, state.webLinkDestination),
              ),
              if (widget.enableNotifications != null)
                _buildNotificationsSection(context, state),
              _buildVoiceSection(context),
              _buildHermesSection(context),
              _buildAboutSection(context),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _buildWideDesktopSettings(
    BuildContext context,
    AppPreferencesState state,
    WingWindowLayout windowLayout,
  ) {
    final tokens = WingTokens.of(context);
    final theme = Theme.of(context);
    final categories = <_SettingsCategory>[
      _SettingsCategory.appearance,
      _SettingsCategory.workspace,
      if (widget.enableNotifications != null) _SettingsCategory.notifications,
      _SettingsCategory.voiceAndPlugins,
      _SettingsCategory.about,
    ];
    final activeCategory = categories.contains(_selectedCategory)
        ? _selectedCategory
        : _SettingsCategory.appearance;

    Widget buildCategoryContent(_SettingsCategory category) =>
        switch (category) {
          _SettingsCategory.appearance => _buildAppearanceSection(
            context,
            state,
          ),
          _SettingsCategory.workspace => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildChatSection(context, state),
              Padding(
                padding: const EdgeInsets.only(bottom: 24),
                child: _webLinkSettings(context, state.webLinkDestination),
              ),
            ],
          ),
          _SettingsCategory.notifications => _buildNotificationsSection(
            context,
            state,
          ),
          _SettingsCategory.voiceAndPlugins => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildVoiceSection(context),
              _buildHermesSection(context),
            ],
          ),
          _SettingsCategory.about => _buildAboutSection(context),
        };

    bool categoryHasWarning(
      _SettingsCategory category,
      BackgroundMonitoringState? monitoring,
    ) {
      if (category == _SettingsCategory.appearance) {
        return state.needsAppearanceRepair;
      }
      if (category == _SettingsCategory.notifications && monitoring != null) {
        return monitoring == BackgroundMonitoringState.failed ||
            monitoring == BackgroundMonitoringState.batteryRestricted ||
            monitoring == BackgroundMonitoringState.permissionRequired;
      }
      return false;
    }

    return SafeArea(
      top: false,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Pane 1: Settings categories rail (260dp)
          Semantics(
            container: true,
            label: 'Settings categories',
            child: SizedBox(
              key: const ValueKey('settings-desktop-categories-pane'),
              width: 260,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.raised,
                  border: Border(right: BorderSide(color: tokens.border)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: tokens.border.withValues(alpha: 0.65),
                          ),
                        ),
                      ),
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Categories',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: tokens.onSurface,
                        ),
                      ),
                    ),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.all(10),
                        itemCount: categories.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 4),
                        itemBuilder: (context, index) {
                          final category = categories[index];
                          final selected = category == activeCategory;
                          if (category == _SettingsCategory.notifications &&
                              widget.backgroundMonitoringState != null) {
                            return ValueListenableBuilder<
                              BackgroundMonitoringState
                            >(
                              valueListenable:
                                  widget.backgroundMonitoringState!,
                              builder: (context, monitoring, _) =>
                                  _SettingsCategoryTile(
                                    key: ValueKey(
                                      'settings-category-${category.name}',
                                    ),
                                    category: category,
                                    selected: selected,
                                    showAttentionDot: categoryHasWarning(
                                      category,
                                      monitoring,
                                    ),
                                    onTap: () => setState(
                                      () => _selectedCategory = category,
                                    ),
                                  ),
                            );
                          }
                          final showDot = categoryHasWarning(category, null);
                          return _SettingsCategoryTile(
                            key: ValueKey('settings-category-${category.name}'),
                            category: category,
                            selected: selected,
                            showAttentionDot: showDot,
                            onTap: () =>
                                setState(() => _selectedCategory = category),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Pane 2: Active category settings (flex: 1, centered maxWidth: 660)
          Expanded(
            key: const ValueKey('settings-desktop-detail-pane'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DesktopPaneHeader(
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          activeCategory.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: tokens.onSurface,
                          ),
                        ),
                      ),
                      AdaptiveInspectorToggleButton(
                        open: _inspectorOpen,
                        onToggle: _toggleInspector,
                        tooltip: _inspectorOpen
                            ? 'Hide live preview'
                            : 'Show live preview',
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 660),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (state.reloadControl.visible) ...[
                              _buildReloadCard(context, state),
                              const SizedBox(height: 16),
                            ],
                            buildCategoryContent(activeCategory),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Pane 3: Live Studio preview & device runtime (316dp, toggleable)
          if (_inspectorOpen)
            AdaptiveInspectorPane(
              key: const ValueKey('settings-desktop-inspector-pane'),
              title: 'Live preview',
              semanticsLabel: 'Live Studio preview and device runtime',
              width: 316,
              onClose: _toggleInspector,
              child: _buildInspectorBody(context, state, windowLayout),
            ),
        ],
      ),
    );
  }

  Widget _buildInspectorBody(
    BuildContext context,
    AppPreferencesState state,
    WingWindowLayout windowLayout,
  ) {
    final tokens = WingTokens.of(context);
    final themeLabel = switch (state.theme.selected) {
      AppThemePreference.system => 'System',
      AppThemePreference.light => 'Light',
      AppThemePreference.dark => 'Dark',
      null => 'Unconfigured',
    };
    final accentPref = state.accent.selected;
    final accentLabel = accentPref?.appearance.label ?? 'Unconfigured';
    final textSize = state.textSize.selected;
    final textSizeLabel = switch (textSize) {
      null => 'Unconfigured',
      AppTextSizePreference.system => 'System (100%)',
      final chosen => '${chosen.label} (${(chosen.multiplier * 100).round()}%)',
    };
    final windowClassLabel = switch (windowLayout.windowClass) {
      WingWindowClass.compact => 'Compact',
      WingWindowClass.medium => 'Medium',
      WingWindowClass.expanded => 'Expanded',
      WingWindowClass.wide => 'Wide DeX',
    };

    String monitoringLabel(BackgroundMonitoringState monitoring) =>
        switch (monitoring) {
          BackgroundMonitoringState.active => 'Active',
          BackgroundMonitoringState.idle => 'Idle',
          BackgroundMonitoringState.waitingForApp => 'Waiting',
          BackgroundMonitoringState.permissionRequired => 'Permission needed',
          BackgroundMonitoringState.batteryRestricted => 'Battery restricted',
          BackgroundMonitoringState.failed => 'Paused',
          BackgroundMonitoringState.disabled => 'Disabled',
          BackgroundMonitoringState.unsupported => 'Not available',
        };

    Color? monitoringColor(BackgroundMonitoringState monitoring) =>
        switch (monitoring) {
          BackgroundMonitoringState.active => tokens.success,
          BackgroundMonitoringState.failed => tokens.danger,
          BackgroundMonitoringState.batteryRestricted ||
          BackgroundMonitoringState.permissionRequired => tokens.warning,
          _ => null,
        };

    final alertsEnabled =
        state.completedNotificationsAllowed ||
        state.attentionNotificationsAllowed ||
        state.inboxNotificationsAllowed;

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        AdaptiveInspectorSection(
          title: 'Studio preview',
          child: _LiveStudioPreviewCard(state: state),
        ),
        const SizedBox(height: 16),
        AdaptiveInspectorSection(
          title: 'App & DeX runtime',
          child: AdaptiveInspectorCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AdaptiveInspectorKeyValue(label: 'Theme', value: themeLabel),
                AdaptiveInspectorKeyValue(
                  label: 'Accent',
                  value: accentLabel,
                  valueColor: accentPref == null ? tokens.muted : tokens.accent,
                ),
                AdaptiveInspectorKeyValue(
                  label: 'Text scale',
                  value: textSizeLabel,
                  monospace: true,
                ),
                AdaptiveInspectorKeyValue(
                  label: 'Viewport',
                  value: '${windowLayout.width.round()} dp · $windowClassLabel',
                  monospace: true,
                ),
                FutureBuilder<PackageInfo>(
                  future: _packageInfo,
                  builder: (context, snapshot) {
                    final version = snapshot.data?.version;
                    return AdaptiveInspectorKeyValue(
                      label: 'Wing version',
                      value: version == null || version.isEmpty
                          ? '—'
                          : 'v$version',
                      monospace: true,
                    );
                  },
                ),
                if (widget.backgroundMonitoringState != null)
                  ValueListenableBuilder<BackgroundMonitoringState>(
                    valueListenable: widget.backgroundMonitoringState!,
                    builder: (_, monitoring, _) => AdaptiveInspectorKeyValue(
                      label: 'Monitoring',
                      value: monitoringLabel(monitoring),
                      valueColor: monitoringColor(monitoring),
                    ),
                  )
                else
                  AdaptiveInspectorKeyValue(
                    label: 'Alerts',
                    value: alertsEnabled ? 'Enabled' : 'Muted',
                  ),
                AdaptiveInspectorKeyValue(
                  label: 'Storage',
                  value: state.storageVerified ? 'Verified' : 'Needs attention',
                  valueColor: state.storageVerified
                      ? tokens.success
                      : tokens.warning,
                  showDivider: false,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

Widget _webLinkSettings(
  BuildContext context,
  AppPreferenceControl<WebLinkDestination> control,
) {
  final theme = Theme.of(context);
  final (value, accessibleValue) = switch (control.selected) {
    WebLinkDestination.wing => ('Wing', 'Open in Wing'),
    WebLinkDestination.externalBrowser => (
      'Browser',
      'Open in external browser',
    ),
    null => ('Choose', 'Choose a link destination'),
  };
  return Card(
    child: StudioLoadingRegion(
      available: !control.busy,
      busy: control.busy,
      label: 'Saving link preference',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Theme(
            data: theme.copyWith(
              highlightColor: theme.colorScheme.primaryContainer,
            ),
            child: Builder(
              builder: (anchor) => Tooltip(
                message: 'Default link destination',
                child: Semantics(
                  button: true,
                  child: StudioButtonPress(
                    child: InkWell(
                      key: const ValueKey('link-destination'),
                      borderRadius: WingRadius.card,
                      onTap: control.choose == null
                          ? null
                          : () => _showWebLinkDestinationMenu(anchor, control),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: LayoutBuilder(
                                  builder: (context, constraints) => FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: AlignmentDirectional.centerStart,
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(
                                        minWidth: constraints.maxWidth,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            'Open links in',
                                            maxLines: 1,
                                            style: theme.textTheme.bodyLarge,
                                          ),
                                          const SizedBox(width: 12),
                                          Text(
                                            value,
                                            semanticsLabel: accessibleValue,
                                            maxLines: 1,
                                            style: theme.textTheme.bodyLarge
                                                ?.copyWith(
                                                  color: theme
                                                      .colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Icon(Icons.arrow_drop_down),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          for (final message in [control.notice, control.error])
            if (message != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: StudioError(message),
              ),
        ],
      ),
    ),
  );
}

Future<void> _showWebLinkDestinationMenu(
  BuildContext context,
  AppPreferenceControl<WebLinkDestination> control,
) async {
  final overlay =
      Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
  final row = context.findRenderObject()! as RenderBox;
  final alignment = AlignmentDirectional.bottomEnd.resolve(
    Directionality.of(context),
  );
  RelativeRect position() {
    final anchor = row.localToGlobal(
      alignment.alongSize(row.size),
      ancestor: overlay,
    );
    return RelativeRect.fromSize(anchor & Size.zero, overlay.size);
  }

  var lastPosition = position();
  final selected = await showMenu<WebLinkDestination>(
    context: context,
    initialValue: control.selected,
    requestFocus: true,
    positionBuilder: (_, _) {
      if (row.attached && overlay.attached && row.hasSize && overlay.hasSize) {
        lastPosition = position();
      }
      return lastPosition;
    },
    popUpAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    items: const [
      StudioPopupMenuItem(
        value: WebLinkDestination.wing,
        child: Text('Open in Wing'),
      ),
      StudioPopupMenuItem(
        value: WebLinkDestination.externalBrowser,
        child: Text('Open in external browser'),
      ),
    ],
  );
  if (selected != null && context.mounted) {
    await control.choose?.call(selected);
  }
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
        ),
        child,
      ],
    ),
  );
}

/// A real themed reading sample, updated only after the preference is saved.
class _AppearancePreview extends StatelessWidget {
  const _AppearancePreview({required this.mode, required this.accent});

  final String mode;
  final WorkspaceAccent accent;

  @override
  Widget build(BuildContext context) {
    final brightness = switch (mode) {
      'light' => Brightness.light,
      'dark' => Brightness.dark,
      _ => MediaQuery.platformBrightnessOf(context),
    };
    return Theme(
      data: profileWorkspaceTheme(
        ThemeData(brightness: brightness),
        accent: accent,
      ),
      child: Builder(
        builder: (context) {
          final tokens = WingTokens.of(context);
          return Container(
            key: const ValueKey('appearance-preview'),
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: WingRadius.card,
              border: Border.all(color: tokens.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Chat preview',
                  style: Theme.of(
                    context,
                  ).textTheme.labelMedium?.copyWith(color: tokens.muted),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      borderRadius: WingRadius.card,
                    ),
                    child: Text(
                      'Let’s make a plan.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'One step at a time.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: tokens.onSurface),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PreferenceSwitch extends StatelessWidget {
  const _PreferenceSwitch({
    required this.title,
    required this.control,
    this.subtitle,
  });
  final String title;
  final String? subtitle;
  final AppPreferenceControl<bool> control;

  @override
  Widget build(BuildContext context) => StudioLoadingRegion(
    available: !control.busy,
    busy: control.busy,
    label: 'Saving app settings',
    child: Column(
      children: [
        if (control.selected case final bool selected)
          CompactSwitchListTile(
            title: Text(title),
            subtitle: subtitle == null ? null : Text(subtitle!),
            value: selected,
            onChanged: control.choose,
          )
        else
          ListTile(
            title: Text(title),
            subtitle: Wrap(
              spacing: 8,
              children: [
                for (final option in [(true, 'On'), (false, 'Off')])
                  StudioButtonPress(
                    child: ChoiceChip(
                      showCheckmark: false,
                      selected: false,
                      label: Text(option.$2),
                      onSelected: control.choose == null
                          ? null
                          : (_) => control.choose!(option.$1),
                    ),
                  ),
              ],
            ),
          ),
        if (control.notice != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: StudioError(control.notice!),
          ),
        if (control.error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: StudioError(control.error!),
          ),
      ],
    ),
  );
}

class _SettingsCategoryTile extends StatelessWidget {
  const _SettingsCategoryTile({
    super.key,
    required this.category,
    required this.selected,
    required this.showAttentionDot,
    required this.onTap,
  });

  final _SettingsCategory category;
  final bool selected;
  final bool showAttentionDot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? scheme.primaryContainer : Colors.transparent,
        borderRadius: WingRadius.control,
        child: StudioButtonPress(
          child: InkWell(
            borderRadius: WingRadius.control,
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              decoration: BoxDecoration(
                borderRadius: WingRadius.control,
                border: Border.all(
                  color: selected
                      ? tokens.accent.withValues(alpha: 0.55)
                      : Colors.transparent,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      category.icon,
                      size: 18,
                      color: selected ? tokens.accent : tokens.muted,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                category.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: selected
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: selected
                                      ? tokens.accent
                                      : tokens.onSurface,
                                ),
                              ),
                            ),
                            if (showAttentionDot)
                              Container(
                                width: 7,
                                height: 7,
                                margin: const EdgeInsets.only(left: 6),
                                decoration: BoxDecoration(
                                  color: tokens.warning,
                                  shape: BoxShape.circle,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          category.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: tokens.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Live Studio appearance preview in Pane 3 on wide DeX, combining a mini
/// Wing unread recent card and assistant/user conversation bubbles.
class _LiveStudioPreviewCard extends StatelessWidget {
  const _LiveStudioPreviewCard({required this.state});

  final AppPreferencesState state;

  @override
  Widget build(BuildContext context) {
    final accent = state.values.accent?.appearance ?? WorkspaceAccent.teal;
    final brightness = switch (state.theme.selected) {
      AppThemePreference.light => Brightness.light,
      AppThemePreference.dark => Brightness.dark,
      _ => MediaQuery.platformBrightnessOf(context),
    };
    final systemScaler = MediaQuery.textScalerOf(context);
    final previewScaler =
        state.textSize.selected?.applyTo(systemScaler) ?? systemScaler;

    return Theme(
      data: profileWorkspaceTheme(
        ThemeData(brightness: brightness),
        accent: accent,
      ),
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: previewScaler),
        child: Builder(
          builder: (context) {
            final tokens = WingTokens.of(context);
            final theme = Theme.of(context);
            final unreadTint = Color.lerp(
              tokens.surface,
              tokens.accent,
              tokens.brightness == Brightness.dark ? 0.12 : 0.06,
            )!;
            return Container(
              key: const ValueKey('settings-live-studio-preview'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: WingRadius.card,
                border: Border.all(color: tokens.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Mini Wing unread recent card
                  Container(
                    key: const ValueKey('settings-preview-recent-card'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: unreadTint,
                      borderRadius: WingRadius.card,
                      border: Border.all(
                        color: tokens.accent.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Release readiness',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.onSurface,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              width: 18,
                              height: 18,
                              decoration: BoxDecoration(
                                color: tokens.accent.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Icon(
                                Icons.home_outlined,
                                size: 12,
                                color: tokens.accent,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Checks green across Android and DeX panes.',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 12,
                            color: tokens.muted,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: tokens.success,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              'New answer',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: tokens.onSurface,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              '2m',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: tokens.accent,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Mini user bubble
                  Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: WingRadius.card,
                      ),
                      child: Text(
                        'Summarize the changes.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  // Mini assistant bubble
                  Text(
                    'All three panes adapt cleanly to DeX.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 12.5,
                      color: tokens.onSurface,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

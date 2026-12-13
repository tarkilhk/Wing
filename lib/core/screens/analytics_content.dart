import 'package:flutter/material.dart';

import '../models/app_preferences.dart';
import '../services/administration_repository.dart';
import '../services/app_preferences.dart';
import '../services/profile_quota_session.dart';
import '../services/usage_analytics.dart';
import '../services/usage_analytics_session.dart';
import '../services/profile_workspace_controller.dart';
import '../widgets/workspace_picker.dart';
import 'administration/admin_usage_dashboard.dart';
import 'administration/admin_widgets.dart';

/// Analytics defaults to all discovered profiles; selection stays local to
/// analytics without changing the conversation workspace or starting checks.
class HermesAnalyticsContent extends StatefulWidget {
  const HermesAnalyticsContent({
    super.key,
    required this.controller,
    this.profileName,
    this.repository,
    this.initialTab = UsageDashboardTab.history,
  });

  final ProfileWorkspaceController controller;
  final String? profileName;
  final AdministrationRepository? repository;
  final UsageDashboardTab initialTab;

  @override
  State<HermesAnalyticsContent> createState() => _HermesAnalyticsContentState();
}

class _HermesAnalyticsContentState extends State<HermesAnalyticsContent> {
  late final _server = widget.repository ?? widget.controller.administration();
  String? _localProfileName;
  bool _hasLocalProfileOverride = false;

  @override
  void didUpdateWidget(HermesAnalyticsContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profileName != widget.profileName ||
        oldWidget.controller != widget.controller) {
      _localProfileName = widget.profileName;
      _hasLocalProfileOverride = false;
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final profiles = widget.controller.discovery?.profiles ?? const [];
      final sortedProfiles = [...profiles]
        ..sort((a, b) => a.name.compareTo(b.name));
      final requestedName = _hasLocalProfileOverride
          ? _localProfileName
          : widget.profileName;
      final effectiveName =
          requestedName != null &&
              widget.controller.discovery?.named(requestedName) == null &&
              _hasLocalProfileOverride
          ? null
          : requestedName;
      if (profiles.isEmpty ||
          effectiveName != null &&
              widget.controller.discovery?.named(effectiveName) == null) {
        return ListView(
          padding: const EdgeInsets.all(16),
          children: const [
            AdminNotice('Choose an available profile to view analytics.'),
          ],
        );
      }
      final names = effectiveName == null
          ? sortedProfiles.map((profile) => profile.name).toList()
          : [effectiveName];
      // Provider subscriptions are shared across profiles on a host; when "All"
      // is selected, read only the `default` profile (falling back to the first
      // discovered profile) instead of fanning out across every profile.
      final quotaProfile = effectiveName ??
          (sortedProfiles.any((p) => p.name == 'default')
              ? 'default'
              : sortedProfiles.first.name);
      final scopeLabel = effectiveName == null
          ? (sortedProfiles.length > 1
                ? 'All profiles'
                : sortedProfiles.first.label)
          : (widget.controller.discovery?.named(effectiveName)?.label ??
                effectiveName);
      return ValueListenableBuilder<AppPreferencesState>(
        valueListenable: widget.controller.appPreferences.state,
        builder: (context, prefState, _) => UsageDashboard(
          key: ValueKey((_server.connectionIdentity, names.join('\u0000'))),
          initialTab: widget.initialTab,
          quotaOptions: prefState.quotaDisplayOptions,
          availableProfiles: [
            for (final profile in sortedProfiles)
              UsageProfileScopeOption(name: profile.name, label: profile.label),
          ],
          selectedProfileName: effectiveName,
          scopeLabel: scopeLabel,
          onSelectProfile: sortedProfiles.length > 1
              ? (next) => setState(() {
                  _localProfileName = next;
                  _hasLocalProfileOverride = true;
                })
              : null,
          createSession: () => UsageAnalyticsSession(
            UsageAnalyticsReader(_server.usageAnalytics, names),
          ),
          createQuotaSession: () => ProfileQuotaSession(
            profiles: [quotaProfile],
            cacheKey: '${_server.connectionIdentity}:$quotaProfile',
            // Never pass refresh=1 to model/options for quotas: in stock Hermes
            // refresh=1 triggers a slow blocking catalog & pricing re-probe and
            // does not change account_usage_cache.
            readModelOptions: (name, {required refresh}) =>
                _server.profile(name).read('model/options'),
            readPickerUsage: (name) => _server.profile(name).read(
              'model/options',
              const {'picker_usage': '1'},
            ),
            readQuotaHistory: (name, {required days}) => _server
                .profile(name)
                .optionalRead('plugins/wing/quota-history/v1', {
                  'days': '$days',
                }),
          ),
        ),
      );
    },
  );
}

/// Profile-scoped entry from administration search or chat Models shortcut.
class AnalyticsPage extends StatelessWidget {
  const AnalyticsPage({
    super.key,
    required this.profile,
    this.initialTab = UsageDashboardTab.history,
    this.quotaOptions = QuotaDisplayOptions.defaults,
  });
  final ProfileAdministration profile;
  final UsageDashboardTab initialTab;
  final QuotaDisplayOptions quotaOptions;

  @override
  Widget build(BuildContext context) => AdminPage(
    title: 'Usage',
    scope: profile.label,
    pickerMode: WorkspacePickerMode.profiles,
    child: UsageDashboard(
      key: ValueKey((profile.scope, initialTab)),
      scopeLabel: profile.label,
      initialTab: initialTab,
      quotaOptions: quotaOptions,
      createSession: () => UsageAnalyticsSession(
        UsageAnalyticsReader(profile.server.usageAnalytics, [profile.name]),
      ),
      createQuotaSession: () => ProfileQuotaSession(
        profiles: [profile.name],
        cacheKey: '${profile.server.connectionIdentity}:${profile.name}',
        readModelOptions: (name, {required refresh}) =>
            profile.server.profile(name).read('model/options'),
        readPickerUsage: (name) => profile.server.profile(name).read(
          'model/options',
          const {'picker_usage': '1'},
        ),
        readQuotaHistory: (name, {required days}) => profile.server
            .profile(name)
            .optionalRead('plugins/wing/quota-history/v1', {'days': '$days'}),
      ),
    ),
  );
}

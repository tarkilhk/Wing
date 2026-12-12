import 'package:flutter/material.dart';

import '../services/administration_repository.dart';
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
  });

  final ProfileWorkspaceController controller;
  final String? profileName;
  final AdministrationRepository? repository;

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
      final scopeLabel = effectiveName == null
          ? (sortedProfiles.length > 1
                ? 'All profiles'
                : sortedProfiles.first.label)
          : (widget.controller.discovery?.named(effectiveName)?.label ??
                effectiveName);
      return UsageDashboard(
        key: ValueKey((_server.connectionIdentity, names.join('\u0000'))),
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
      );
    },
  );
}

/// Profile-scoped entry from administration search.
class AnalyticsPage extends StatelessWidget {
  const AnalyticsPage({super.key, required this.profile});
  final ProfileAdministration profile;

  @override
  Widget build(BuildContext context) => AdminPage(
    title: 'Hermes analytics',
    scope: profile.label,
    pickerMode: WorkspacePickerMode.profiles,
    child: UsageDashboard(
      key: ValueKey(profile.scope),
      scopeLabel: profile.label,
      createSession: () => UsageAnalyticsSession(
        UsageAnalyticsReader(profile.server.usageAnalytics, [profile.name]),
      ),
    ),
  );
}

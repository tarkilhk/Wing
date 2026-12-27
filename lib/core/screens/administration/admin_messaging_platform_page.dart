import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/messaging_platforms.dart';
import '../../services/messaging_platforms_session.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_error.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';
import 'admin_widgets.dart';

/// Returns the Studio icon for a stock Hermes messaging platform id.
IconData messagingPlatformIcon(String platformId) =>
    switch (platformId.trim().toLowerCase()) {
      'telegram' => Icons.send_outlined,
      'discord' => Icons.forum_outlined,
      'slack' => Icons.tag_outlined,
      'whatsapp' || 'whatsapp_cloud' || 'signal' || 'imessage' || 'sms' =>
        Icons.chat_outlined,
      'email' => Icons.mail_outline,
      'matrix' => Icons.hub_outlined,
      'homeassistant' => Icons.home_outlined,
      'api_server' => Icons.api_outlined,
      _ => Icons.chat_bubble_outline,
    };

/// Detail and configuration screen for a single Hermes messaging platform
/// (Telegram, Discord, Slack, WhatsApp, etc.).
class AdminMessagingPlatformPage extends StatefulWidget {
  const AdminMessagingPlatformPage({
    super.key,
    required this.session,
    required this.platformId,
  });

  final MessagingPlatformsSession session;
  final String platformId;

  @override
  State<AdminMessagingPlatformPage> createState() =>
      _AdminMessagingPlatformPageState();
}

class _AdminMessagingPlatformPageState
    extends State<AdminMessagingPlatformPage> {
  final Map<String, TextEditingController> _controllers = {};
  final Set<TextEditingController> _retiredControllers = {};
  final Set<String> _clearedKeys = {};
  bool? _enabledDraft;
  MessagingPlatform? _seededPlatform;
  String? _seededSignature;

  @override
  void initState() {
    super.initState();
    _seedFromPlatform(widget.session.platformById(widget.platformId));
    widget.session.addListener(_onSessionChanged);
    if (!widget.session.hasObservation && !widget.session.loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(widget.session.refresh());
      });
    }
  }

  @override
  void didUpdateWidget(AdminMessagingPlatformPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sessionChanged = !identical(oldWidget.session, widget.session);
    if (sessionChanged) {
      oldWidget.session.removeListener(_onSessionChanged);
      widget.session.addListener(_onSessionChanged);
    }
    if (sessionChanged || oldWidget.platformId != widget.platformId) {
      _seededSignature = null;
      _seededPlatform = null;
      _enabledDraft = null;
      _clearedKeys.clear();
      for (final controller in _controllers.values) {
        _retireController(controller);
      }
      _controllers.clear();
      _seedFromPlatform(widget.session.platformById(widget.platformId));
      if (!widget.session.hasObservation && !widget.session.loading) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(widget.session.refresh());
        });
      }
    }
  }

  void _onSessionChanged() {
    if (!mounted) return;
    _seedFromPlatform(widget.session.platformById(widget.platformId));
  }

  void _retireController(TextEditingController controller) {
    _retiredControllers.add(controller);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_retiredControllers.remove(controller)) {
        controller.dispose();
      }
    });
  }

  void _seedFromPlatform(MessagingPlatform? platform) {
    if (platform == null) return;
    final sig =
        '${platform.id}\x1f${platform.enabled}\x1f${platform.envVars.map((e) => '${e.key}\x1e${e.isSet}\x1e${e.isSecret}\x1e${e.value}').join('\x1d')}';
    if (_seededSignature == sig) return;
    final previous = _seededPlatform;
    final freshSeed = previous == null || previous.id != platform.id;
    _seededSignature = sig;
    _seededPlatform = platform;
    final keepKeys = {for (final ev in platform.envVars) ev.key};
    final retireAll = previous != null && previous.id != platform.id;
    _controllers.removeWhere((key, controller) {
      if (retireAll || !keepKeys.contains(key)) {
        _retireController(controller);
        return true;
      }
      return false;
    });
    if (freshSeed) {
      _enabledDraft = platform.enabled;
      _clearedKeys.clear();
      for (final ev in platform.envVars) {
        final initialText = ev.isSecret ? '' : (ev.value ?? '');
        final existing = _controllers[ev.key];
        if (existing == null) {
          _controllers[ev.key] = TextEditingController(text: initialText);
        } else {
          existing.text = initialText;
        }
      }
      return;
    }

    final enabledDirty =
        _enabledDraft != null && _enabledDraft != previous.enabled;
    if (!enabledDirty) {
      _enabledDraft = platform.enabled;
    }
    _clearedKeys.removeWhere((key) => !keepKeys.contains(key));
    final previousByKey = {for (final ev in previous.envVars) ev.key: ev};
    for (final ev in platform.envVars) {
      final initialText = ev.isSecret ? '' : (ev.value ?? '');
      final prev = previousByKey[ev.key];
      final existing = _controllers[ev.key];
      if (existing == null || prev == null) {
        if (existing == null) {
          _controllers[ev.key] = TextEditingController(text: initialText);
        } else {
          existing.text = initialText;
        }
        _clearedKeys.remove(ev.key);
        continue;
      }
      if (_clearedKeys.contains(ev.key)) {
        if (!ev.isSet) {
          _clearedKeys.remove(ev.key);
        }
        continue;
      }
      if (ev.isSecret) {
        continue;
      }
      final fieldDirty = existing.text.trim() != (prev.value ?? '').trim();
      if (!fieldDirty && existing.text != initialText) {
        existing.text = initialText;
      }
    }
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSessionChanged);
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    for (final controller in _retiredControllers) {
      controller.dispose();
    }
    _retiredControllers.clear();
    super.dispose();
  }

  bool _hasUnsavedChanges(MessagingPlatform platform) {
    if (_enabledDraft != null && _enabledDraft != platform.enabled) return true;
    if (_clearedKeys.isNotEmpty) return true;
    for (final ev in platform.envVars) {
      final text = (_controllers[ev.key]?.text ?? '').trim();
      if (ev.isSecret) {
        if (text.isNotEmpty) return true;
      } else {
        if (text != (ev.value ?? '').trim()) return true;
      }
    }
    return false;
  }

  Future<void> _save(MessagingPlatform platform) async {
    final envUpdates = <String, String>{};
    for (final ev in platform.envVars) {
      if (_clearedKeys.contains(ev.key)) continue;
      final text = (_controllers[ev.key]?.text ?? '').trim();
      if (ev.isSecret) {
        if (text.isNotEmpty) envUpdates[ev.key] = text;
      } else if (text != (ev.value ?? '').trim()) {
        if (text.isNotEmpty) {
          envUpdates[ev.key] = text;
        } else if (ev.isSet) {
          _clearedKeys.add(ev.key);
        }
      }
    }
    final ok = await widget.session.updatePlatform(
      platform.id,
      enabled: _enabledDraft,
      env: envUpdates,
      clearEnv: _clearedKeys.toList(),
    );
    if (ok && mounted) {
      _seededSignature = null;
      _seededPlatform = null;
      _seedFromPlatform(widget.session.platformById(platform.id));
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final platform = widget.session.platformById(widget.platformId);
      final tokens = WingTokens.of(context);
      final testResult = widget.session.testResultFor(widget.platformId);
      final testing = widget.session.testingPlatformId == widget.platformId;
      final dirty = platform != null && _hasUnsavedChanges(platform);

      return AdminPage(
        title: platform?.name ?? widget.platformId,
        scope: widget.session.scopeLabel,
        actions: [
          StudioButtonPress(
            child: IconButton(
              key: const ValueKey('messaging-platform-test-button'),
              tooltip: 'Test connection',
              icon: testing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.network_check_outlined),
              onPressed: widget.session.busy
                  ? null
                  : () =>
                        unawaited(widget.session.testPlatform(widget.platformId)),
            ),
          ),
        ],
        bottomNavigationBar: platform == null
            ? null
            : SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: StudioFormActions(
                    onCancel: widget.session.mutating
                        ? null
                        : () => Navigator.of(context).maybePop(),
                    onConfirm: widget.session.mutating || !dirty
                        ? null
                        : () => unawaited(_save(platform)),
                    confirmLabel: 'Save changes',
                    busy: widget.session.mutating,
                    progressLabel: 'Saving platform settings',
                  ),
                ),
              ),
        child: StudioPageLoading(
          active: widget.session.busy,
          label: widget.session.mutating
              ? 'Saving platform'
              : testing
              ? 'Testing platform'
              : 'Loading platform',
          child: StudioRefresh(
            available: platform != null,
            enabled: !widget.session.busy,
            label: 'Loading platform',
            onRefresh: widget.session.refresh,
            child: platform == null
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(WingSpacing.lg),
                    children: [
                      if (widget.session.error case final err?)
                        StudioRetryNotice(
                          message: err,
                          busy: widget.session.loading,
                          onRetry: () => unawaited(widget.session.refresh()),
                        )
                      else if (widget.session.hasObservation)
                        const AdminNotice('Platform details are unavailable.'),
                    ],
                  )
                : ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(WingSpacing.lg),
                  children: [
                    if (widget.session.error case final err?) ...[
                      StudioError(err),
                      const SizedBox(height: WingSpacing.md),
                    ],
                    if (widget.session.notice case final notice?
                        when testResult == null) ...[
                      AdminNotice(notice),
                      const SizedBox(height: WingSpacing.md),
                    ],
                    if (testResult != null) ...[
                      Container(
                        key: const ValueKey('messaging-platform-test-result'),
                        padding: const EdgeInsets.all(WingSpacing.md),
                        decoration: BoxDecoration(
                          color: tokens.raised,
                          borderRadius: WingRadius.card,
                          border: Border.all(
                            color: !testResult.ok
                                ? tokens.danger
                                : testResult.isWarningPosture
                                ? tokens.warning
                                : tokens.success,
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              !testResult.ok
                                  ? Icons.error_outline
                                  : testResult.isWarningPosture
                                  ? Icons.warning_amber_outlined
                                  : Icons.check_circle_outline,
                              size: 20,
                              color: !testResult.ok
                                  ? tokens.danger
                                  : testResult.isWarningPosture
                                  ? tokens.warning
                                  : tokens.success,
                            ),
                            const SizedBox(width: WingSpacing.sm),
                            Expanded(
                              child: Text(
                                testResult.message.isNotEmpty
                                    ? testResult.message
                                    : (testResult.ok
                                          ? '${platform.name} is connected.'
                                          : 'Connection check failed.'),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: WingSpacing.md),
                    ],
                    AdminGroup(
                      children: [
                        ListTile(
                          leading: Icon(
                            messagingPlatformIcon(platform.id),
                            color: platform.isConnected
                                ? tokens.success
                                : platform.hasError
                                ? tokens.danger
                                : tokens.muted,
                          ),
                          title: Text(
                            platform.statusLabel,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (platform.description.isNotEmpty)
                                Text(platform.description),
                              if (platform.homeChannel case final home?)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    'Home channel: ${home.displayLabel}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(color: tokens.muted),
                                  ),
                                ),
                              if (platform.errorMessage case final err?)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    err,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(color: tokens.danger),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        ListTile(
                          title: const Text('Enabled'),
                          subtitle: Text(
                            platform.disabledByRelay
                                ? 'Managed by relay for this profile'
                                : 'Allow Hermes gateway to connect to ${platform.name}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          trailing: CompactSwitch(
                            value: _enabledDraft ?? platform.enabled,
                            onChanged:
                                platform.disabledByRelay ||
                                    widget.session.mutating
                                ? null
                                : (value) =>
                                      setState(() => _enabledDraft = value),
                          ),
                        ),
                      ],
                    ),
                    if (platform.envVars.isNotEmpty) ...[
                      const SizedBox(height: WingSpacing.lg),
                      Text(
                        'Channel settings',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: WingSpacing.sm),
                      for (final ev in platform.envVars) ...[
                        _EnvVarField(
                          envVar: ev,
                          controller: _controllers.putIfAbsent(
                            ev.key,
                            () => TextEditingController(
                              text: ev.isSecret ? '' : (ev.value ?? ''),
                            ),
                          ),
                          cleared: _clearedKeys.contains(ev.key),
                          disabled: widget.session.mutating,
                          onChanged: () => setState(() {
                            _clearedKeys.remove(ev.key);
                          }),
                          onClear: ev.isSet
                              ? () => setState(() {
                                  _clearedKeys.add(ev.key);
                                  _controllers[ev.key]?.clear();
                                })
                              : null,
                        ),
                        const SizedBox(height: WingSpacing.md),
                      ],
                    ],
                  ],
                ),
          ),
        ),
      );
    },
  );
}

class _EnvVarField extends StatelessWidget {
  const _EnvVarField({
    required this.envVar,
    required this.controller,
    required this.cleared,
    required this.disabled,
    required this.onChanged,
    this.onClear,
  });

  final MessagingEnvVar envVar;
  final TextEditingController controller;
  final bool cleared;
  final bool disabled;
  final VoidCallback onChanged;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final label = envVar.required
        ? '${envVar.displayLabel} *'
        : envVar.displayLabel;
    final hint = cleared
        ? 'Will be cleared on save'
        : envVar.isSecret && envVar.isSet
        ? (envVar.redactedValue ?? 'Stored (enter new value to replace)')
        : envVar.key;
    final helperLines = <String>[
      if (envVar.description.isNotEmpty) envVar.description,
      if (envVar.help.isNotEmpty) envVar.help,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        viewportSelection(
          TextField(
            key: ValueKey('messaging-env-${envVar.key}'),
            controller: controller,
            enabled: !disabled,
            obscureText: envVar.isSecret,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: label,
              hintText: hint,
              suffixIcon: onClear != null && !cleared
                  ? StudioButtonPress(
                      child: IconButton(
                        tooltip: 'Clear ${envVar.displayLabel}',
                        icon: const Icon(Icons.delete_outline, size: 20),
                        onPressed: disabled ? null : onClear,
                      ),
                    )
                  : null,
            ),
            onChanged: (_) => onChanged(),
            selectionWidthStyle: .tight,
          ),
        ),
        if (helperLines.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 4, right: 4),
            child: Text(
              helperLines.join(' '),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: tokens.muted),
            ),
          ),
      ],
    );
  }
}

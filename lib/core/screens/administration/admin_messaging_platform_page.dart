import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/app_connections.dart';
import '../../models/messaging_platforms.dart';
import '../../services/connection_custom_icon_store.dart';
import '../../services/messaging_platforms_session.dart';
import '../../theme/wing_theme.dart';
import '../../widgets/compact_switch.dart';
import '../../widgets/dirty_editor_guard.dart';
import '../../widgets/selection_viewport.dart';
import '../../widgets/studio_action_label.dart';
import '../../widgets/studio_error.dart';
import '../../widgets/studio_form_actions.dart';
import '../../widgets/studio_loading.dart';
import 'admin_widgets.dart';
import 'connection_brand_mark.dart';

export 'connection_brand_mark.dart' show messagingPlatformIcon;

/// Detail and configuration screen for a single Hermes messaging platform
/// (Telegram, Discord, Slack, WhatsApp, etc.).
class AdminMessagingPlatformPage extends StatefulWidget {
  const AdminMessagingPlatformPage({
    super.key,
    this.session,
    this.createSession,
    required this.platformId,
  }) : assert(
         (session != null) != (createSession != null),
         'Provide either session or createSession.',
       );

  final MessagingPlatformsSession? session;
  final MessagingPlatformsSession Function()? createSession;
  final String platformId;

  @override
  State<AdminMessagingPlatformPage> createState() =>
      _AdminMessagingPlatformPageState();
}

class _AdminMessagingPlatformPageState
    extends State<AdminMessagingPlatformPage> {
  late MessagingPlatformsSession _session;
  late bool _ownsSession;
  final Map<String, TextEditingController> _controllers = {};
  final Set<TextEditingController> _retiredControllers = {};
  final Set<String> _clearedKeys = {};
  bool? _enabledDraft;
  MessagingPlatform? _seededPlatform;
  String? _seededSignature;
  bool _testConfirmed = false;
  Timer? _testConfirmTimer;

  @override
  void initState() {
    super.initState();
    _ownsSession = widget.session == null;
    _session = widget.session ?? widget.createSession!();
    _seedFromPlatform(_session.platformById(widget.platformId));
    _session.addListener(_onSessionChanged);
    if (!_session.hasObservation && !_session.loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_session.refresh());
      });
    }
  }

  @override
  void didUpdateWidget(AdminMessagingPlatformPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final switchingBorrowed =
        widget.session != null && !identical(oldWidget.session, widget.session);
    final switchingFromBorrowedToOwned =
        widget.session == null && oldWidget.session != null;
    final sessionChanged = switchingBorrowed || switchingFromBorrowedToOwned;
    if (sessionChanged) {
      _session.removeListener(_onSessionChanged);
      if (_ownsSession) _session.dispose();
      _ownsSession = widget.session == null;
      _session = widget.session ?? widget.createSession!();
      _session.addListener(_onSessionChanged);
    }
    if (sessionChanged || oldWidget.platformId != widget.platformId) {
      _seededSignature = null;
      _seededPlatform = null;
      _enabledDraft = null;
      _clearedKeys.clear();
      _testConfirmTimer?.cancel();
      _testConfirmTimer = null;
      _testConfirmed = false;
      for (final controller in _controllers.values) {
        _retireController(controller);
      }
      _controllers.clear();
      _seedFromPlatform(_session.platformById(widget.platformId));
      if (!_session.hasObservation && !_session.loading) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_session.refresh());
        });
      }
    }
  }

  void _onSessionChanged() {
    if (!mounted) return;
    _seedFromPlatform(_session.platformById(widget.platformId));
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
    _testConfirmTimer?.cancel();
    _testConfirmTimer = null;
    _session.removeListener(_onSessionChanged);
    if (_ownsSession) _session.dispose();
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
      if (ev.isSecret || ev.value == null) {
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
      if (ev.isSecret || ev.value == null) {
        if (text.isNotEmpty) envUpdates[ev.key] = text;
      } else if (text != (ev.value ?? '').trim()) {
        if (text.isNotEmpty) {
          envUpdates[ev.key] = text;
        } else if (ev.isSet) {
          _clearedKeys.add(ev.key);
        }
      }
    }
    _testConfirmTimer?.cancel();
    _testConfirmTimer = null;
    if (_testConfirmed) setState(() => _testConfirmed = false);
    final ok = await _session.updatePlatform(
      platform.id,
      enabled: _enabledDraft,
      env: envUpdates,
      clearEnv: _clearedKeys.toList(),
    );
    if (ok && mounted) {
      _seededSignature = null;
      _seededPlatform = null;
      _seedFromPlatform(_session.platformById(platform.id));
      setState(() {});
    }
  }

  Future<void> _runTest() async {
    if (_session.busy) return;
    final session = _session;
    final platformId = widget.platformId;
    _testConfirmTimer?.cancel();
    _testConfirmTimer = null;
    if (_testConfirmed) setState(() => _testConfirmed = false);
    final result = await session.testPlatform(platformId);
    if (!mounted ||
        !identical(_session, session) ||
        widget.platformId != platformId ||
        result == null ||
        !result.ok) {
      return;
    }
    setState(() => _testConfirmed = true);
    _testConfirmTimer = Timer(studioCheckConfirmationDuration, () {
      if (!mounted ||
          !identical(_session, session) ||
          widget.platformId != platformId) {
        return;
      }
      setState(() => _testConfirmed = false);
    });
  }

  @override
  Widget build(BuildContext context) => ConnectionCustomIconScope(
    store: ConnectionCustomIconStore.shared,
    server: _session.server,
    child: ListenableBuilder(
      listenable: _session,
      builder: (context, _) {
      final platform = _session.platformById(widget.platformId);
      final tokens = WingTokens.of(context);
      final reducedMotion = MediaQuery.disableAnimationsOf(context);
      final testResult = _session.testResultFor(widget.platformId);
      final testing = _session.testingPlatformId == widget.platformId;
      final dirty = platform != null && _hasUnsavedChanges(platform);

      return DirtyEditorGuard(
        dirty: dirty,
        busy: _session.mutating,
        confirmDiscard: () => adminConfirm(
          context,
          'Discard unsaved changes?',
          'Your unsaved changes to ${platform?.name ?? widget.platformId} will be discarded.',
          action: 'Discard',
          actionIcon: Icons.delete_outline,
          destructive: true,
        ),
        child: AdminPage(
          title: platform?.name ?? widget.platformId,
          scope: _session.scopeLabel,
          actions: [
            if (platform != null)
              StudioRefreshMorphButton(
                tooltip: 'Reload settings',
                onPressed: _session.busy || dirty
                    ? null
                    : () => unawaited(_session.refresh()),
              ),
          ],
        bottomNavigationBar: platform == null
            ? null
            : DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.raised,
                  border: Border(top: BorderSide(color: tokens.border)),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: WingSpacing.lg,
                      vertical: WingSpacing.sm,
                    ),
                    child: StudioFormActions(
                      onCancel: _session.mutating
                          ? null
                          : () => Navigator.of(context).maybePop(),
                      onConfirm: _session.mutating || !dirty
                          ? null
                          : () => unawaited(_save(platform)),
                      confirmLabel: 'Save changes',
                      busy: _session.mutating,
                      progressLabel: 'Saving platform settings',
                    ),
                  ),
                ),
              ),
        child: StudioPageLoading(
          active: _session.loading,
          label: 'Loading platform',
          child: platform == null
                ? ListView(
                    padding: const EdgeInsets.all(WingSpacing.lg),
                    children: [
                      if (_session.error case final err?)
                        StudioRetryNotice(
                          message: err,
                          busy: _session.loading,
                          onRetry: () => unawaited(_session.refresh()),
                        )
                      else if (_session.loading)
                        const ConnectionDetailSkeleton(sectionRows: 2)
                      else if (_session.hasObservation)
                        const AdminNotice('Platform details are unavailable.'),
                    ],
                  )
                : ListView(
                    padding: const EdgeInsets.all(WingSpacing.lg),
                    children: [
                      if (_session.error case final err?) ...[
                        StudioError(err),
                        const SizedBox(height: WingSpacing.md),
                      ],
                      if (_session.notice case final notice?) ...[
                        AdminNotice(notice),
                        const SizedBox(height: WingSpacing.md),
                      ],
                      ConnectionDetailHeroCard(
                        leading: ConnectionBrandMark(
                          id: platform.id,
                          label: platform.name,
                          kind: AppConnectionKind.messaging,
                          size: 48,
                          tapToCustomize: true,
                        ),
                        title: platform.statusLabel,
                        titleColor: switch (platform.statusTone) {
                          MessagingPlatformStatusTone.error => tokens.danger,
                          MessagingPlatformStatusTone.attention =>
                            tokens.warning,
                          MessagingPlatformStatusTone.ready => tokens.success,
                          MessagingPlatformStatusTone.muted => null,
                        },
                        statusLabel: platform.relayExclusive
                            ? 'Team Gateway'
                            : platform.disabledByRelay
                            ? 'Relay managed'
                            : platform.isReady
                            ? 'Active'
                            : null,
                        statusColor: platform.isReady
                            ? tokens.success
                            : tokens.muted,
                        statusFilled: platform.isReady,
                        highlightColor: switch (platform.statusTone) {
                          MessagingPlatformStatusTone.error => tokens.danger,
                          MessagingPlatformStatusTone.attention =>
                            tokens.warning,
                          _ => null,
                        },
                        subtitle: platform.description.isNotEmpty
                            ? platform.description
                            : null,
                        body: _buildHeroBody(
                          context,
                          platform: platform,
                          testResult: testResult,
                          reducedMotion: reducedMotion,
                        ),
                        actions: [
                          StudioButtonPress(
                            child: FilledButton(
                              key: const ValueKey(
                                'messaging-platform-test-button',
                              ),
                              onPressed: _session.busy
                                  ? null
                                  : () => unawaited(_runTest()),
                              child: StudioActionLabel(
                                'Test connection',
                                busy: testing,
                                confirmed: _testConfirmed,
                                confirmedColor: Theme.of(
                                  context,
                                ).colorScheme.onPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: WingSpacing.md),
                      AdminGroup(
                        children: [
                          ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: WingSpacing.md,
                              vertical: WingSpacing.xs,
                            ),
                            title: const Text(
                              'Enabled',
                              style: TextStyle(fontWeight: FontWeight.w500),
                            ),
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
                                      _session.mutating
                                  ? null
                                  : (value) =>
                                        setState(() => _enabledDraft = value),
                            ),
                          ),
                        ],
                      ),
                      if (platform.envVars.isNotEmpty) ...[
                        const AdminSectionHeader(
                          'Channel settings',
                          topPadding: WingSpacing.lg,
                        ),
                        Card(
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(WingSpacing.lg),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (var i = 0; i < platform.envVars.length; i++) ...[
                                  if (i > 0)
                                    const SizedBox(height: WingSpacing.md),
                                  _EnvVarField(
                                    envVar: platform.envVars[i],
                                    controller: _controllers.putIfAbsent(
                                      platform.envVars[i].key,
                                      () => TextEditingController(
                                        text: platform.envVars[i].isSecret
                                            ? ''
                                            : (platform.envVars[i].value ?? ''),
                                      ),
                                    ),
                                    cleared: _clearedKeys.contains(
                                      platform.envVars[i].key,
                                    ),
                                    disabled: _session.mutating,
                                    onChanged: () => setState(() {
                                      _clearedKeys.remove(
                                        platform.envVars[i].key,
                                      );
                                    }),
                                    onClear: platform.envVars[i].isSet
                                        ? () => setState(() {
                                            _clearedKeys.add(
                                              platform.envVars[i].key,
                                            );
                                            _controllers[platform
                                                    .envVars[i]
                                                    .key]
                                                ?.clear();
                                          })
                                        : null,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ),
      );
    },
    ),
  );
  Widget? _buildHeroBody(
    BuildContext context, {
    required MessagingPlatform platform,
    required MessagingPlatformTestResult? testResult,
    required bool reducedMotion,
  }) {
    final tokens = WingTokens.of(context);
    final hasContext =
        platform.homeChannel != null || platform.errorMessage != null;
    if (!hasContext && testResult == null) return null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasContext)
          ConnectionDetailInset(
            accentColor: platform.errorMessage != null
                ? (platform.hasError ? tokens.danger : tokens.warning)
                : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (platform.homeChannel case final home?)
                  Row(
                    children: [
                      Icon(Icons.home_outlined, size: 16, color: tokens.muted),
                      const SizedBox(width: WingSpacing.sm),
                      Expanded(
                        child: Text(
                          'Home channel: ${home.displayLabel}',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: tokens.onSurface),
                        ),
                      ),
                    ],
                  ),
                if (platform.errorMessage case final err?)
                  Padding(
                    padding: EdgeInsets.only(
                      top: platform.homeChannel != null ? WingSpacing.xs : 0,
                    ),
                    child: Text(
                      err,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: platform.hasError
                            ? tokens.danger
                            : tokens.warning,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        AnimatedSize(
          duration: reducedMotion ? Duration.zero : WingMotion.standard,
          curve: WingMotion.curve,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: reducedMotion ? Duration.zero : WingMotion.standard,
            switchInCurve: WingMotion.curve,
            switchOutCurve: WingMotion.curve,
            child: testResult == null
                ? const SizedBox.shrink(key: ValueKey('messaging-test-none'))
                : Padding(
                    key: ValueKey((
                      testResult.ok,
                      testResult.isWarningPosture,
                      testResult.message,
                    )),
                    padding: EdgeInsets.only(
                      top: hasContext ? WingSpacing.sm : 0,
                    ),
                    child: StudioTestFeedback(
                      key: const ValueKey('messaging-platform-test-result'),
                      tone: !testResult.ok
                          ? StudioTestFeedbackTone.error
                          : testResult.isWarningPosture
                          ? StudioTestFeedbackTone.warning
                          : StudioTestFeedbackTone.success,
                      message: testResult.message.isNotEmpty
                          ? testResult.message
                          : (testResult.ok
                                ? '${platform.name} is connected.'
                                : 'Connection check failed.'),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

class _EnvVarField extends StatefulWidget {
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
  State<_EnvVarField> createState() => _EnvVarFieldState();
}

class _EnvVarFieldState extends State<_EnvVarField> {
  late bool _obscure = widget.envVar.isSecret;

  @override
  void didUpdateWidget(_EnvVarField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.envVar.key != widget.envVar.key ||
        oldWidget.envVar.isSecret != widget.envVar.isSecret) {
      _obscure = widget.envVar.isSecret;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = WingTokens.of(context);
    final envVar = widget.envVar;
    final label = envVar.required
        ? '${envVar.displayLabel} *'
        : envVar.displayLabel;
    final hint = widget.cleared
        ? 'Will be cleared on save'
        : envVar.isSet &&
              (envVar.isSecret || (envVar.value ?? '').trim().isEmpty)
        ? (envVar.redactedValue ?? 'Stored (enter new value to replace)')
        : envVar.key;
    final helperLines = <String>[
      if (envVar.description.isNotEmpty) envVar.description,
      if (envVar.help.isNotEmpty) envVar.help,
    ];
    final showClear = widget.onClear != null && !widget.cleared;
    final showToggle = envVar.isSecret;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        viewportSelection(
          TextField(
            key: ValueKey('messaging-env-${envVar.key}'),
            controller: widget.controller,
            enabled: !widget.disabled,
            obscureText: _obscure,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: label,
              hintText: hint,
              suffixIcon: (showToggle || showClear)
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (showToggle)
                          StudioButtonPress(
                            child: IconButton(
                              tooltip: _obscure
                                  ? 'Show ${envVar.displayLabel}'
                                  : 'Hide ${envVar.displayLabel}',
                              icon: Icon(
                                _obscure
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                size: 20,
                              ),
                              onPressed: widget.disabled
                                  ? null
                                  : () => setState(() => _obscure = !_obscure),
                            ),
                          ),
                        if (showClear)
                          StudioButtonPress(
                            child: IconButton(
                              tooltip: 'Clear ${envVar.displayLabel}',
                              icon: const Icon(Icons.delete_outline, size: 20),
                              onPressed: widget.disabled
                                  ? null
                                  : widget.onClear,
                            ),
                          ),
                      ],
                    )
                  : null,
            ),
            onChanged: (_) => widget.onChanged(),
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

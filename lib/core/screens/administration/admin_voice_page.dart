import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:flutter/material.dart';
import '../../controllers/profile_voice_controller.dart';
import '../../widgets/read_recovery.dart';
import 'admin_widgets.dart';

class AdminVoicePage extends StatefulWidget {
  const AdminVoicePage({
    super.key,
    required this.createSession,
    required this.onLiveVoice,
    required this.onRecognition,
    required this.onSynthesis,
    required this.onDefaults,
  });
  final ProfileVoiceController Function() createSession;
  final Future<void> Function(BuildContext) onLiveVoice,
      onRecognition,
      onSynthesis,
      onDefaults;
  @override
  State<AdminVoicePage> createState() => _AdminVoicePageState();
}

class _AdminVoicePageState extends State<AdminVoicePage> {
  late final _session = widget.createSession();
  @override
  void initState() {
    super.initState();
    _session.loadDefaults();
  }

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final state = _session.state;
      return AdminPage(
        title: 'Voice',
        scope: _session.scopeLabel,
        child: ReadRecovery(
          shouldRetry: () => _session.canRecoverRead,
          retry: _session.loadDefaults,
          child: StudioLoadingRegion(
            available: state.settings != null,
            busy: state.loading,
            label: 'Loading voice settings',
            child: StudioRefresh(
              available: state.settings != null,
              enabled: !state.busy,
              label: 'Loading voice settings',
              onRefresh: _session.loadDefaults,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(WingSpacing.lg),
                children: [
                  if (state.error != null)
                    AdminNotice.error(state.error!, retry: _session.loadDefaults),
                  if (state.settings != null)
                    AdminGroup(
                      children: [
                        AdminRow(
                          title: 'Live voice (GPT-Live)',
                          subtitle:
                              'Account billing mode, voice, model and greeting',
                          icon: Icons.call_outlined,
                          onTap: () => widget.onLiveVoice(context),
                        ),
                        AdminRow(
                          title: 'Speech recognition provider',
                          subtitle: 'Configured backend providers and keys',
                          icon: Icons.mic_none,
                          onTap: () => widget.onRecognition(context),
                        ),
                        AdminRow(
                          title: 'Speech synthesis provider',
                          subtitle: 'Configured backend providers and keys',
                          icon: Icons.volume_up_outlined,
                          onTap: () => widget.onSynthesis(context),
                        ),
                        AdminRow(
                          title: 'Speech defaults',
                          subtitle: 'Language, model and automatic speech',
                          icon: Icons.tune,
                          onTap: () => widget.onDefaults(context),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

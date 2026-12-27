import 'package:flutter/material.dart';
import 'package:wing/core/models/recent_conversation.dart';
import 'package:wing/core/screens/profile_workspace_screen.dart';
import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/chat_notice_activity_scope.dart';

/// Launches a standalone profile workspace preview with fixture-owned disposal.
void runProfileFixturePreview(ProfileWorkspaceController controller) {
  runApp(
    ProfileFixtureRoot(
      controller: controller,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: wingTheme(Brightness.light),
        darkTheme: wingTheme(Brightness.dark),
        home: ProfileWorkspaceScreen(
          controller: controller,
          createBotsSession: () => BotsSession((_) async => const []),
        ),
      ),
    ),
  );
}

/// Owns one standalone preview's controller and its shared preferences owner.
/// WingApp-based fixtures use WingApp's corresponding lifetime instead.
class ProfileFixtureRoot extends StatefulWidget {
  ProfileFixtureRoot({required this.controller, required this.child})
    : super(key: ObjectKey(controller));

  final ProfileWorkspaceController controller;
  final Widget child;

  @override
  State<ProfileFixtureRoot> createState() => _ProfileFixtureRootState();
}

class _ProfileFixtureRootState extends State<ProfileFixtureRoot> {
  final _activity = ValueNotifier<ChatNoticeActivity?>(null);
  @override
  Widget build(BuildContext context) =>
      ChatNoticeActivityScope(activity: _activity, child: widget.child);

  @override
  void dispose() {
    _activity.dispose();
    widget.controller.dispose();
    widget.controller.appPreferences.dispose();
    super.dispose();
  }
}

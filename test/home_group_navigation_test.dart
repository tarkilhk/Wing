import 'support/wing_client_identity_fixture.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'support/profile_browser_fixture.dart';
import 'support/test_harness_helpers.dart';

class _HomeFixture extends ProfileBrowserFixture {
  final resumeDelays = <String, Completer<void>>{};

  @override
  ProfileGateway gateway(WorkspaceScope scope) {
    final base = super.gateway(scope);
    return ProfileGateway(
      loadClientIdentity: loadTestWingClientIdentity,
      scope: scope,
      discover: base.discover,
      get: base.read,
      rpc: (method, params) async {
        if (method == 'session.resume') {
          await resumeDelays[scope.profileName]?.future;
        }
        return base.call(method, params);
      },
    );
  }

  @override
  List<Map<String, dynamic>> projects(String profile) => [];

  @override
  List<Map<String, dynamic>> sessions(String profile) => [
    for (var i = 0; i < 2; i++)
      {
        'id': '$profile-$i',
        'title': '$profile chat $i',
        'profile': profile,
        'last_active': now - i * 60,
        'message_count': 2,
        'unread': false,
        'source': 'cli',
      },
  ];
}

void main() {
  testWidgets('a pending chat resume does not lock chats after a Home toggle', (
    tester,
  ) async {
    final fixture = _HomeFixture();
    final (:controller, appPreferences: _) =
        await createInitializedWorkspaceController(
          gatewayFactory: fixture.gateway,
          connectionIdentity: 'home-navigation',
        );
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(home: buildTestProfileWorkspaceBrowser(controller)),
    );
    await tester.pumpAndSettle();
    final delayed = Completer<void>();
    fixture.resumeDelays['work'] = delayed;
    addTearDown(() {
      if (!delayed.isCompleted) delayed.complete();
    });
    await tester.tap(find.text('work chat 0'));
    await tester.pump();
    expect(controller.notificationChat?.key.sessionId, 'work-0');
    expect(controller.notificationChat?.runtime.opening, isTrue);
    expect(delayed.isCompleted, isFalse);
    expect(controller.switching, isFalse);
    final header = find.byKey(const ValueKey('chat-group-project/work/home'));
    await tester.tap(header);
    await tester.pump();
    await tester.tap(find.text('personal chat 0'));
    await tester.pumpAndSettle();
    expect(controller.current!.selectedSession, 'personal-0');
    delayed.complete();
    await tester.pumpAndSettle();
    expect(controller.current!.scope.profileName, 'personal');
    expect(controller.current!.selectedSession, 'personal-0');
  });

  testWidgets(
    'Home headers can collapse and expand before opening either profile',
    (tester) async {
      final fixture = _HomeFixture();
      final (:controller, appPreferences: _) =
          await createInitializedWorkspaceController(
            gatewayFactory: fixture.gateway,
            connectionIdentity: 'home-navigation',
          );
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(home: buildTestProfileWorkspaceBrowser(controller)),
      );
      await tester.pumpAndSettle();
      for (var cycle = 0; cycle < 4; cycle++) {
        for (final profile in ['personal', 'work']) {
          final other = profile == 'personal' ? 'work' : 'personal';
          final heading = find.byKey(
            ValueKey('chat-group-project/$profile/home'),
          );
          await tester.tap(heading);
          await tester.pumpAndSettle();
          expect(find.text('$profile chat 0'), findsNothing);
          final before = fixture.calls
              .where((call) => call.$2 == 'session.resume')
              .length;
          await tester.tap(find.text('$other chat 0'));
          await tester.pumpAndSettle();
          expect(
            fixture.calls.where((call) => call.$2 == 'session.resume').length,
            before + 1,
          );
          expect(controller.current!.scope.profileName, other);
          await tester.tap(heading);
          await tester.pumpAndSettle();
          expect(find.text('$profile chat 0'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      }
    },
  );
}

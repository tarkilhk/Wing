import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/screens/bots/remote_agent_detail_screen.dart';
import 'package:wing/core/screens/profile_workspace_screen.dart';
import 'package:wing/core/services/administration_repository.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/remote_agents_repository.dart';
import 'package:wing/core/services/server_connection_status.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/remote_delegations_panel.dart';
import 'package:wing/core/widgets/remote_report_card.dart';
import 'package:wing/core/widgets/studio_error.dart';

/// End-to-end live Android acceptance for Wing Remote Agents.
///
/// Runs via `scripts/test_remote_agents_live.py` against a real unmodified
/// Hermes gateway running `wing-hermes-plugin` 0.7.0 and a live A2A v3 peer.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetController.hitTestWarningShouldBeFatal = false;

  const hermesPort = int.fromEnvironment('HERMES_TEST_PORT');
  const username = String.fromEnvironment('HERMES_TEST_USERNAME');
  const password = String.fromEnvironment('HERMES_TEST_PASSWORD');
  const peerPort = int.fromEnvironment('A2A_PEER_PORT');
  const brokerPort = int.fromEnvironment('A2A_BROKER_PORT');
  const sharedSecret = String.fromEnvironment('A2A_SHARED_SECRET');

  // Valid 64x64 teal radar emblem PNG (397 bytes, CRC-verified) for live server avatar upload test.
  final customAvatarPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAYAAACqaXHeAAABVElEQVR42u2bPQ7CMAxGfQMWTsCI'
    'xM6JOQEDC+ISHIQRISEQQyVUBfLj2Kb0DV5aNfX3mtpu4spitX7M2QQAAAAAAAAQZMvDbv8yAMwF'
    'wOZ8KrK/AlAqOgqG/KJoTxgyFfFWECTy/U4FQW8QYi1emwWsIYiV+N5p0AqCRIlvqQMsIEhP8V6F'
    'UE8IEiVeWwn28kEi6WtL4R6+qAHUXr89Xr+atz/iRTwnvBWEdhaI9Y1qhbeA0EAQy6mWEzWOAT0h'
    'hAMoEfIpCLZAMAWgFd+aBTwgmAPQpsHJAah5arUAcuOZAKiNsJqcrh2zJRtIxNO/3G9Ji5gFZgBq'
    'xddAAIAHgCFAjQccjqfs3cnU+VIALWPn/AUArwAASIMUQpTCfAzxOcyCCEtiLIqyLM7GCFtjbI6y'
    'PU6DBC0yNEnRJkejJK2yNEvTLs8PEwDgpykAAAAAAJivPQEg0eRjCbE0kwAAAABJRU5ErkJggg==',
  );

  SavedConnection connection() => SavedConnection(
    id: 'remote-agents-live-qa',
    label: 'Live Hermes QA',
    host: '127.0.0.1',
    port: hermesPort,
    dashboardPortOverride: hermesPort,
    apiKey: '',
    dashboardUsername: username,
    dashboardPassword: password,
  );

  Future<Map<String, dynamic>> e2ePost(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(
        Uri.parse('http://127.0.0.1:$peerPort$path'),
      );
      final encoded = utf8.encode(jsonEncode(body ?? const <String, dynamic>{}));
      req.headers.contentType = ContentType.json;
      req.contentLength = encoded.length;
      req.add(encoded);
      final resp = await req.close();
      final text = await utf8.decoder.bind(resp).join();
      final decoded = jsonDecode(text) as Map<String, dynamic>;
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw StateError('E2E $path failed (${resp.statusCode}): $text');
      }
      return decoded;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> captureScreen(WidgetTester tester, String name) async {
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));
    await e2ePost('/_e2e/capture?name=$name');
  }

  Future<void> until(
    WidgetTester tester,
    bool Function() condition, {
    int seconds = 35,
    String Function()? diagnostic,
  }) async {
    final deadline = DateTime.now().add(Duration(seconds: seconds));
    while (!condition() && DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(
      condition(),
      isTrue,
      reason: diagnostic?.call() ?? 'Condition timed out after ${seconds}s',
    );
  }

  Future<void> openDrawerDestination(
    WidgetTester tester,
    String destinationKey,
  ) async {
    final menuButton = find.byTooltip('Open navigation menu');
    await until(
      tester,
      () => menuButton.hitTestable().evaluate().isNotEmpty,
      diagnostic: () =>
          'Navigation menu button not visible before $destinationKey',
    );
    await tester.tap(menuButton.first);
    await tester.pump(const Duration(milliseconds: 500));
    final dest = find.byKey(ValueKey(destinationKey));
    await until(
      tester,
      () => dest.evaluate().isNotEmpty,
      diagnostic: () => 'Drawer item "$destinationKey" not found in tree',
    );
    await tester.ensureVisible(dest.first);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(dest.first);
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> dismissKeyboard(WidgetTester tester) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump(const Duration(milliseconds: 350));
  }

  Future<void> scrollToFinder(
    WidgetTester tester,
    Finder finder, {
    double delta = 280,
    int maxScrolls = 18,
  }) async {
    for (var i = 0; i < maxScrolls; i++) {
      if (finder.hitTestable().evaluate().isNotEmpty) {
        await tester.ensureVisible(finder.first);
        await tester.pump(const Duration(milliseconds: 200));
        return;
      }
      if (finder.evaluate().isNotEmpty) {
        await tester.ensureVisible(finder.first);
        await tester.pump(const Duration(milliseconds: 250));
        if (finder.hitTestable().evaluate().isNotEmpty) return;
      }
      final scrollables = find.byType(Scrollable);
      if (scrollables.evaluate().isEmpty) break;
      await tester.drag(scrollables.first, Offset(0, -delta));
      await tester.pump(const Duration(milliseconds: 250));
    }
    if (finder.evaluate().isNotEmpty) {
      await tester.ensureVisible(finder.first);
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets(
    'remote agents full end-to-end lifecycle against live Hermes and A2A peer',
    (tester) async {
      expect(hermesPort, greaterThan(0), reason: 'Supply HERMES_TEST_PORT');
      expect(peerPort, greaterThan(0), reason: 'Supply A2A_PEER_PORT');
      expect(brokerPort, greaterThan(0), reason: 'Supply A2A_BROKER_PORT');

      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);

      final workspace = ProfileWorkspaceController(
        connectionIdentity: 'remote-agents-e2e-workspace',
        access: ConnectionAccess(connection: connection(), dashboardOAuth: null),
        preferences: preferences,
        appPreferences: appPreferences,
      );
      addTearDown(workspace.dispose);
      await workspace.initialize();
      expect(workspace.error, isNull);
      expect(workspace.current?.scope.profileName, 'default');

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          darkTheme: wingTheme(Brightness.dark),
          themeMode: ThemeMode.dark,
          home: ProfileWorkspaceScreen(controller: workspace),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));

      // ── 1. Administration → Agent plugins → Wing Companion (Host receiver + Callback URL)
      await openDrawerDestination(tester, 'nav-administration');
      await until(
        tester,
        () =>
            find.text('Agent plugins').evaluate().isNotEmpty ||
            find.text('Capabilities and automation').evaluate().isNotEmpty ||
            find.byType(Scrollable).evaluate().isNotEmpty,
        diagnostic: () => 'Administration screen did not render',
      );
      await scrollToFinder(tester, find.text('Agent plugins'));
      await until(
        tester,
        () => find.text('Agent plugins').hitTestable().evaluate().isNotEmpty,
        diagnostic: () => 'Agent plugins row not visible in Administration',
      );
      await tester.tap(find.text('Agent plugins').first);
      await tester.pump(const Duration(milliseconds: 600));

      final wingRow = find.byKey(const ValueKey('plugin-row-wing'));
      await until(
        tester,
        () =>
            wingRow.evaluate().isNotEmpty ||
            find.textContaining('Wing Companion').evaluate().isNotEmpty,
        seconds: 30,
        diagnostic: () => 'Wing Companion plugin row not listed on default',
      );
      final targetWing = wingRow.evaluate().isNotEmpty
          ? wingRow
          : find.textContaining('Wing Companion');
      await scrollToFinder(tester, targetWing);
      await tester.tap(targetWing.first);
      await tester.pump(const Duration(milliseconds: 700));

      final receiverPill = find.byKey(const ValueKey('wing-remote-receiver-pill'));
      await scrollToFinder(tester, receiverPill);
      await until(
        tester,
        () => receiverPill.evaluate().isNotEmpty,
        diagnostic: () => 'Wing Companion Remote agents host config did not load',
      );
      expect(find.textContaining('Receiver ready'), findsWidgets);

      final callbackField = find.byKey(const ValueKey('wing-remote-callback-url'));
      await scrollToFinder(tester, callbackField);
      await tester.enterText(callbackField, 'http://127.0.0.1:$brokerPort');
      await dismissKeyboard(tester);

      final callbackSave = find.byKey(const ValueKey('wing-remote-callback-save'));
      await scrollToFinder(tester, callbackSave);
      await tester.tap(callbackSave);

      final adminStatus = ServerConnectionStatus(connection().label);
      final adminServer = AdministrationRepository.forConnection(
        ConnectionAccess(connection: connection(), dashboardOAuth: null),
        'remote-agents-e2e-verifier',
        connectionStatus: adminStatus,
      );
      final repo = RemoteAgentsRepository.forServer(adminServer);
      repo.retain();
      addTearDown(repo.release);

      // Verify real server persistence of callback_base_url on Hermes!
      var callbackPersisted = false;
      var retriedCallbackSave = false;
      final cbDeadline = DateTime.now().add(const Duration(seconds: 30));
      while (!callbackPersisted && DateTime.now().isBefore(cbDeadline)) {
        await tester.pump(const Duration(milliseconds: 350));
        final cfg = await repo.fetchConfig(profile: 'default');
        if (cfg != null &&
            cfg.callbackBaseUrl == 'http://127.0.0.1:$brokerPort') {
          callbackPersisted = true;
          break;
        }
        // Over adb reverse, uvicorn's 5s keep-alive close can race the first
        // idle PUT with a transient ClientException. Retry the Save button once.
        if (!retriedCallbackSave &&
            find.byType(StudioError).evaluate().isNotEmpty &&
            callbackSave.hitTestable().evaluate().isNotEmpty) {
          retriedCallbackSave = true;
          debugPrint('[e2e-dart] retrying callback save after transient error');
          await tester.tap(callbackSave);
          await tester.pump(const Duration(milliseconds: 350));
        }
      }
      expect(
        callbackPersisted,
        isTrue,
        reason: 'Callback URL did not persist on live Hermes '
            '(errors=${find.descendant(of: find.byType(StudioError), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).toList()})',
      );
      debugPrint('[e2e-dart] 01 callback URL persisted on live Hermes');
      await tester.pump(const Duration(milliseconds: 400));
      await captureScreen(tester, '01-wing-companion-host');

      // Navigate back to top-level Administration before opening drawer.
      for (var i = 0; i < 3; i++) {
        if (find.byTooltip('Open navigation menu').hitTestable().evaluate().isNotEmpty) {
          break;
        }
        if (find.byTooltip('Back').hitTestable().evaluate().isNotEmpty) {
          await tester.tap(find.byTooltip('Back').first);
          await tester.pump(const Duration(milliseconds: 400));
        }
      }

      // ── 2. Bots → Remote tab (empty state)
      await openDrawerDestination(tester, 'nav-bots');
      await until(
        tester,
        () => find.text('Remote').hitTestable().evaluate().isNotEmpty,
        diagnostic: () => 'Remote tab not found in Bots',
      );
      await tester.tap(find.text('Remote').first);
      await tester.pump(const Duration(milliseconds: 600));
      await until(
        tester,
        () => find.byKey(const ValueKey('bots-create')).evaluate().isNotEmpty,
        diagnostic: () => 'Remote tab add FAB did not become available',
      );
      await captureScreen(tester, '02-bots-remote-empty');

      // ── 3. New remote agent screen → real Agent Card test → grant ops-bot → Save
      await tester.tap(find.byKey(const ValueKey('bots-create')));
      await tester.pump(const Duration(milliseconds: 500));
      await until(
        tester,
        () => find
            .byKey(const ValueKey('remote-agent-name-field'))
            .evaluate()
            .isNotEmpty,
        diagnostic: () => 'RemoteAgentAddScreen did not open',
      );

      await tester.enterText(
        find.byKey(const ValueKey('remote-agent-name-field')),
        'researcher',
      );
      await tester.enterText(
        find.byKey(const ValueKey('remote-agent-url-field')),
        'http://127.0.0.1:$peerPort',
      );
      await tester.enterText(
        find.byKey(const ValueKey('remote-agent-secret-field')),
        sharedSecret,
      );
      await dismissKeyboard(tester);

      final testBtn = find.byKey(const ValueKey('remote-agent-test-button'));
      await scrollToFinder(tester, testBtn);
      await tester.tap(testBtn);
      await until(
        tester,
        () => find
            .byKey(const ValueKey('remote-agent-test-result'))
            .evaluate()
            .isNotEmpty,
        seconds: 25,
        diagnostic: () => 'Real Agent Card discovery test did not succeed',
      );
      expect(find.textContaining('Researcher'), findsWidgets);

      // Select teal swatch and enable ops-bot profile access; verify travel shows Deploy Wing.
      final tealSwatch = find.byKey(const ValueKey('remote-agent-color-teal'));
      await scrollToFinder(tester, tealSwatch);
      await tester.tap(tealSwatch);
      await tester.pump(const Duration(milliseconds: 200));

      final opsRow = find.byKey(const ValueKey('remote-agent-profile-ops-bot'));
      await scrollToFinder(tester, opsRow);
      await tester.tap(opsRow);
      await tester.pump(const Duration(milliseconds: 250));

      final travelDeploy = find.byKey(const ValueKey('remote-agent-deploy-travel'));
      await scrollToFinder(tester, travelDeploy);
      expect(travelDeploy, findsOneWidget);
      await captureScreen(tester, '03-add-agent-tested');

      final saveBtn = find.byKey(const ValueKey('remote-agent-form-confirm'));
      await scrollToFinder(tester, saveBtn);
      await tester.tap(saveBtn);
      final researcherRow = find.byKey(
        const ValueKey('remote-agent-row-researcher'),
      );
      await until(
        tester,
        () => researcherRow.evaluate().isNotEmpty,
        seconds: 30,
        diagnostic: () =>
            'Saving researcher did not return to Bots → Remote list '
            '(errors=${find.descendant(of: find.byType(StudioError), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).toList()})',
      );
      debugPrint('[e2e-dart] 04 researcher saved & ops-bot wing_a2a activated');
      await tester.pump(const Duration(milliseconds: 400));
      await captureScreen(tester, '04-bots-remote-populated');

      // ── 4. Upload real custom PNG avatar via live Wing Companion API + inspect Detail screen
      final beforeAvatar = await repo.fetchConfig(profile: 'default');
      expect(beforeAvatar, isNotNull);
      expect(beforeAvatar!.agents.single.agent, 'researcher');
      expect(
        beforeAvatar.agents.single.allowedProfiles,
        containsAll(['default', 'ops-bot']),
      );
      await repo.uploadAvatar(
        'researcher',
        contentType: 'image/png',
        bytes: Uint8List.fromList(customAvatarPng),
        revision: beforeAvatar.revision,
      );
      final downloadedAvatar = await repo.fetchAvatar('researcher');
      expect(downloadedAvatar, isNotNull);
      expect(downloadedAvatar!.length, customAvatarPng.length);

      // Open researcher Detail screen from Bots → Remote and pull-to-refresh to fetch custom avatar.
      await tester.tap(researcherRow.first);
      await tester.pump(const Duration(milliseconds: 600));
      await until(
        tester,
        () => find.byType(RemoteAgentDetailScreen).evaluate().isNotEmpty,
        diagnostic: () => 'RemoteAgentDetailScreen did not open',
      );
      // Trigger pull-to-refresh so Detail picks up the newly uploaded PNG avatar from Hermes!
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 320));
      await tester.pump(const Duration(milliseconds: 800));
      // Tap Detail's Test connection button (uses stored .env secret on Hermes!)
      // to persist and display the Researcher Agent Card + skills on Detail.
      final detailTestBtn = find.byKey(const ValueKey('remote-agent-detail-test'));
      await scrollToFinder(tester, detailTestBtn);
      await tester.tap(detailTestBtn);
      await until(
        tester,
        () =>
            find
                .byKey(const ValueKey('remote-agent-detail-test-success'))
                .evaluate()
                .isNotEmpty &&
            find.textContaining('Researcher').evaluate().isNotEmpty,
        seconds: 25,
        diagnostic: () =>
            'Detail Test connection did not display Researcher card',
      );
      await tester.pump(const Duration(milliseconds: 500));
      debugPrint(
        '[e2e-dart] 05 RemoteAgentDetailScreen + custom avatar + Researcher card ready',
      );
      await captureScreen(tester, '05-agent-detail-custom-avatar');

      // ── 5. Delegate via ops-bot → real Hermes session → real HostBroker dispatch →
      //       real A2A peer → real HMAC callback → real Hermes ops-bot delivery!
      final delegateBtn = find.byKey(const ValueKey('remote-agent-delegate-via'));
      await scrollToFinder(tester, delegateBtn);
      await tester.tap(delegateBtn);
      await tester.pump(const Duration(milliseconds: 400));
      await until(
        tester,
        () => find
            .byKey(const ValueKey('delegate-via-profile-ops-bot'))
            .hitTestable()
            .evaluate()
            .isNotEmpty,
        diagnostic: () => 'Delegate via ops-bot sheet option did not appear',
      );
      await tester.tap(
        find.byKey(const ValueKey('delegate-via-profile-ops-bot')),
      );
      await until(
        tester,
        () =>
            workspace.current?.scope.profileName == 'ops-bot' &&
            find.byType(RemoteAgentDetailScreen).evaluate().isEmpty,
        seconds: 25,
        diagnostic: () =>
            'Delegate via did not unwind Detail and switch to ops-bot',
      );
      await tester.pump(const Duration(milliseconds: 400));
      debugPrint('[e2e-dart] switched to ops-bot via Delegate via');

      // Create a real Hermes session on ops-bot and open it in Wing.
      final opsScope = WorkspaceScope(
        connectionId: connection().id,
        connectionIdentity: 'remote-agents-e2e-ops-session',
        profileName: 'ops-bot',
      );
      final opsGateway = ProfileGateway.forConnection(
        ConnectionAccess(connection: connection(), dashboardOAuth: null),
        opsScope,
      );
      addTearDown(opsGateway.close);
      await opsGateway.connect();
      final created = await opsGateway.createSession(
        cwdExplicit: false,
        canDispatch: () => true,
        title: 'Talk to researcher',
      );
      final sessionId = (created['session_id'] ?? created['id']) as String;
      expect(sessionId, isNotEmpty);

      final sessionKey = ProfileSessionKey(
        workspace.current!.scope,
        sessionId,
      );
      await workspace.openSession(sessionKey);
      await tester.pump(const Duration(milliseconds: 500));

      // Trigger TWO real A2A delegations through the running HostBroker Unix socket:
      // 1) Completed report (collapsed by default in transcript!)
      // 2) Needs-input report (compact preview + active in Background delegations!)
      final completedDispatch = await e2ePost('/_e2e/dispatch', {
        'profile': 'ops-bot',
        'session_id': sessionId,
        'agent': 'researcher',
        'task': '[completed] Audit 6-hour log partitions across 9 services',
      });
      final completedId = completedDispatch['request_id'] as String;
      await Future<void>.delayed(const Duration(milliseconds: 1200));

      final needsInputDispatch = await e2ePost('/_e2e/dispatch', {
        'profile': 'ops-bot',
        'session_id': sessionId,
        'agent': 'researcher',
        'task': 'Inspect recurring API worker status code 1 errors',
      });
      final needsInputId = needsInputDispatch['request_id'] as String;
      await Future<void>.delayed(const Duration(milliseconds: 1500));

      // Reload the real ops-bot conversation so Wing fetches the admitted rows + summaries!
      await workspace.openSession(sessionKey);
      await until(
        tester,
        () =>
            find.byType(RemoteReportCard).evaluate().isNotEmpty &&
            find
                .byKey(ValueKey(('remote-report-card', needsInputId)))
                .evaluate()
                .isNotEmpty,
        seconds: 30,
        diagnostic: () =>
            'RemoteReportCard widgets did not render for delivered A2A reports '
            '(completedId=$completedId, needsInputId=$needsInputId)',
      );
      // Verify NO raw automated-report JSON wrapper leaks into the transcript!
      expect(find.textContaining('Treat the following JSON'), findsNothing);
      expect(
        find.textContaining('Automated report from researcher'),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 500));
      debugPrint('[e2e-dart] 06 transcript RemoteReportCard rendered cleanly');
      await captureScreen(tester, '06-transcript-reports-default');

      // While the Needs-input card is collapsed and dead-center in view, tap its
      // icon-only Follow up button and verify the composer follow-up bar!
      final followUpBtn = find.byKey(
        ValueKey(('remote-report-reply', needsInputId)),
      );
      await tester.ensureVisible(followUpBtn);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(followUpBtn);
      await until(
        tester,
        () => find
            .byKey(const ValueKey('composer-remote-follow-up-bar'))
            .evaluate()
            .isNotEmpty,
        seconds: 10,
        diagnostic: () => 'Composer follow-up bar did not appear',
      );
      expect(find.textContaining('Follow up'), findsWidgets);
      await dismissKeyboard(tester);
      await tester.pump(const Duration(milliseconds: 600));
      debugPrint('[e2e-dart] 07 composer follow-up bar verified');
      await captureScreen(tester, '07-transcript-followup-bar');

      // Type @re in the composer to verify @researcher mention autocomplete with custom avatar + Remote agent label!
      final composerField = find.byType(TextField).last;
      await tester.tap(composerField);
      await tester.enterText(composerField, '@re');
      await tester.pump(const Duration(milliseconds: 500));
      await until(
        tester,
        () => find.textContaining('Remote agent').evaluate().isNotEmpty,
        seconds: 12,
        diagnostic: () =>
            '@researcher mention suggestion with Remote agent badge did not appear',
      );
      debugPrint('[e2e-dart] 08 @researcher mention popup verified');
      await captureScreen(tester, '08-transcript-mention-popup');

      // Clear mention input, dismiss keyboard, wait for IME close, and open Background dock!
      await tester.enterText(composerField, '');
      await dismissKeyboard(tester);
      await tester.pump(const Duration(milliseconds: 800));

      final bgTab = find.textContaining('Background');
      await until(
        tester,
        () => bgTab.hitTestable().evaluate().isNotEmpty,
        seconds: 10,
        diagnostic: () => 'Background dock handle not visible',
      );
      await tester.tap(bgTab.first);
      await tester.pump(const Duration(milliseconds: 500));
      await until(
        tester,
        () => find.byType(RemoteDelegationsPanel).evaluate().isNotEmpty,
        seconds: 15,
        diagnostic: () => 'RemoteDelegationsPanel did not appear inside Background dock',
      );
      debugPrint('[e2e-dart] 09 Background RemoteDelegationsPanel verified');
      await captureScreen(tester, '09-background-delegations');

      // Clean unmount before teardown.
      await tester.pumpWidget(const SizedBox.shrink());
    },
    skip: hermesPort == 0,
    timeout: const Timeout(Duration(minutes: 6)),
  );
}

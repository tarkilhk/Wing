import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:wing/core/models/chat_runtime.dart';
import 'package:wing/core/models/deleted_draft_cleanup.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/models/recent_conversation.dart';
import 'package:wing/core/screens/profile_workspace_screen.dart';
import 'package:wing/core/services/connection_diagnostics.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/scheduled_tasks_repository.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/app_drawer.dart';
import 'package:wing/core/widgets/chat_notice_activity_scope.dart';

import '../test/helpers/journey_controls.dart';
import 'hermes_next_conversation_prod_test.dart'
    show
        ownedProductionJourney,
        productionWorkspace,
        sendProductionText,
        showProductionWorkspace,
        waitForProductionState;
import 'support/journey_capture.dart';

const _nonce = String.fromEnvironment('WING_QA_NONCE');

bool _savedReply(ProfileChat chat, String marker) => chat.reading.messages.any(
  (row) =>
      row['role'] == 'assistant' &&
      row['content']?.toString().contains(marker) == true,
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetController.hitTestWarningShouldBeFatal = true;

  testJourney('HERMES_V1_INBOX_CONTINUATION', (tester) async {
    final owner = await productionWorkspace(
      'wing-v1-inbox-$_nonce',
      profile: _nonce,
    );
    final gateway = owner.current!.gateway;
    final tasks = ScheduledTasksRepository(
      owner.administration().profile(_nonce),
    );
    final name = 'Wing QA $_nonce inbox continuation';
    final initialMarker = 'WING_INBOX_ORIGINAL_$_nonce';
    final replyMarker = 'WING_INBOX_REPLY_$_nonce';
    final file = File(
      '${Directory.systemTemp.path}/wing-prod-owned-$_nonce-v1-inbox.json',
    );
    expect(await file.exists(), isFalse);
    expect(
      await tasks.list(),
      isEmpty,
      reason: 'Exact isolated profile starts without routines',
    );
    final taskIds = <String, String>{};
    final sessionIds = <String>{};
    final receipt = <String, dynamic>{
      'nonce': _nonce,
      'kind': 'v1-inbox',
      'profile': _nonce,
      'origin': const String.fromEnvironment('WING_HERMES_URL'),
      'task_names': [name],
      'task_ids': taskIds,
      'outcome': 'incomplete',
      'cleanup': 'not started',
    };
    Future<void> checkpoint() async {
      receipt['session_ids'] = sessionIds.toList();
      final pending = File('${file.path}.pending');
      await pending.writeAsString(jsonEncode(receipt), flush: true);
      await pending.rename(file.path);
    }

    await checkpoint();
    addTearDown(() async {
      try {
        // An uncertain create is recovered by its previously reserved exact name.
        for (final task in await tasks.list()) {
          if (task.name == name) taskIds[task.id] = name;
        }
        for (final id in taskIds.keys.toList()) {
          final task = await tasks.get(id);
          expect(task.name, name);
          if (task.running) await tasks.cancel(id);
          final deadline = DateTime.now().add(const Duration(seconds: 180));
          while ((await tasks.get(id)).running &&
              DateTime.now().isBefore(deadline)) {
            await tester.pump(const Duration(seconds: 1));
          }
          expect((await tasks.get(id)).running, isFalse);
          await tasks.delete(id);
        }
        // Runs can have been filed after an interrupted trigger or first read.
        final inbox = await gateway.call('inbox.list', {'limit': 200});
        for (final raw in inbox['items'] as List) {
          if (raw is Map && taskIds.containsKey(raw['job_id'])) {
            sessionIds.add(raw['session_id'] as String);
          }
        }
        await checkpoint();
        for (final id in sessionIds) {
          final key = ProfileSessionKey(owner.current!.scope, id);
          if (await gateway.sessionMetadata(id) != null) {
            await owner.mutateSession(
              key,
              delete: true,
              canDispatch: () => true,
            );
          }
          expect(
            await gateway.verifyDeletedSession(id),
            SessionPresence.absent,
          );
        }
        expect(
          (await tasks.list()).where((task) => task.name == name),
          isEmpty,
        );
        receipt['cleanup'] = 'confirmed absent';
      } catch (error) {
        receipt['cleanup'] = 'unconfirmed; retained for operator recovery';
        receipt['cleanup_error_type'] = error.runtimeType.toString();
        rethrow;
      } finally {
        await checkpoint();
      }
    });
    final task = await tasks.create({
      'name': name,
      'prompt':
          'Isolated Wing QA $_nonce. Reply exactly $initialMarker. Do not use tools, delegate, read files or contact anyone.',
      'schedule': '0 0 1 1 *',
      'timezone': 'UTC',
      'catch_up': false,
      'deliver': 'inbox',
      'enabled_toolsets': <String>[],
    });
    expect(task.profileName, _nonce);
    taskIds[task.id] = name;
    await checkpoint();
    await tasks.action(task.id, 'trigger');
    String? runId;
    final deadline = DateTime.now().add(const Duration(seconds: 240));
    while (runId == null && DateTime.now().isBefore(deadline)) {
      final inbox = await gateway.call('inbox.list', {'limit': 200});
      for (final raw in inbox['items'] as List) {
        if (raw is Map && raw['job_id'] == task.id) {
          final id = raw['session_id'] as String;
          sessionIds.add(id);
          await checkpoint();
          if (raw['running'] == false &&
              (raw['preview'] as String).contains(initialMarker)) {
            runId = id;
          }
        }
      }
      if (runId == null) await tester.pump(const Duration(seconds: 1));
    }
    expect(
      runId,
      isNotNull,
      reason: 'Real provider routine files its finished answer into Inbox',
    );
    final savedId = runId!;
    await owner.refreshRecents();
    final noticeActivity = ValueNotifier<ChatNoticeActivity?>(null);
    addTearDown(() async {
      // Retire the reading route before its app-level activity signal.
      await tester.pumpWidget(const SizedBox());
      noticeActivity.dispose();
    });
    await tester.pumpWidget(
      journeyCaptureBoundary(
        ChatNoticeActivityScope(
          activity: noticeActivity,
          child: MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: ProfileWorkspaceScreen(
              controller: owner,
              initialDestination: AppDestination.activity,
            ),
          ),
        ),
      ),
    );
    final card = find.byKey(ValueKey('activity-$_nonce-$savedId'));
    await waitForProductionState(
      tester,
      () => card.evaluate().isNotEmpty,
      'Original run appears in actual Recents',
    );
    await tester.ensureVisible(card);
    await tapJourneyControl(tester, card);
    await waitForProductionState(
      tester,
      () =>
          owner.current?.chat?.key.sessionId == savedId &&
          find
              .byKey(const Key('profile-message-composer'))
              .evaluate()
              .isNotEmpty &&
          owner.current!.chat!.runtime.opening == false,
      'Finished Inbox run opens with its existing history and writable composer',
    );
    final chat = owner.current!.chat!;
    expect(chat.readingInboxResult, isFalse);
    expect(
      chat.reading.messages.any(
        (row) => row['content']?.toString().contains(initialMarker) == true,
      ),
      isTrue,
    );
    await captureJourney(tester, 'v1-inbox-original');
    await sendProductionText(
      tester,
      'Continue this result. Reply exactly $replyMarker. No tools or delegation.',
    );
    await waitForProductionState(
      tester,
      () =>
          !chat.runtime.blocksTurnAdmission &&
          chat.runtime.execution == ChatExecution.completed &&
          _savedReply(chat, replyMarker),
      'Inbox follow-up provider answer completes',
    );
    await owner.refreshHistory(chat, propagateFailure: true);
    expect(
      chat.key.sessionId,
      savedId,
      reason: 'Continue the same saved run rather than a replacement chat',
    );
    final text = chat.reading.messages.map((row) => row['content']).join('\n');
    expect(text, contains(initialMarker));
    expect(text, contains(replyMarker));
    expect(chat.runtime.error, isNull);
    await captureJourney(tester, 'v1-inbox-continued');
    receipt['session_id'] = savedId;
    receipt['same_history_confirmed'] = true;
    receipt['provider_original_and_reply_confirmed'] = true;
    receipt['outcome'] = 'passed';
    await checkpoint();
  });

  testJourney('HERMES_V1_RECONNECT', (tester) async {
    final records = <Map<String, dynamic>>[];
    final previousSink = connectionDiagnosticSink;
    connectionDiagnosticSink = (record) {
      previousSink?.call(record);
      records.add(jsonDecode(record) as Map<String, dynamic>);
    };
    addTearDown(() => connectionDiagnosticSink = previousSink);
    final owner = await productionWorkspace(
      'wing-v1-reconnect-$_nonce',
      profile: _nonce,
    );
    await showProductionWorkspace(tester, owner);
    await ownedProductionJourney(
      tester,
      owner,
      'v1-reconnect',
      'Wing QA $_nonce hello reconnect',
      (chat, checkpoint) async {
        final firstMarker = 'WING_HELLO_BEFORE_$_nonce';
        final secondMarker = 'WING_HELLO_AFTER_$_nonce';
        await sendProductionText(
          tester,
          'Reply exactly $firstMarker. No tools or delegation.',
        );
        await waitForProductionState(
          tester,
          () =>
              !chat.runtime.blocksTurnAdmission &&
              chat.runtime.execution == ChatExecution.completed &&
              _savedReply(chat, firstMarker),
          'Provider establishes nonempty history',
        );
        await owner.refreshHistory(chat, propagateFailure: true);
        expect(
          chat.reading.messages.any(
            (row) => row['content']?.toString().contains(firstMarker) == true,
          ),
          isTrue,
        );
        final savedId = chat.key.sessionId;
        records.clear();
        owner.current!.gateway.disconnect();
        await owner.reconnect(chat.key.workspace);
        await waitForProductionState(
          tester,
          () =>
              !owner.recovering &&
              !owner.recoveryInProgress &&
              !chat.runtime.reconnecting &&
              owner.connectionStatus.liveAvailable(
                chat.key.workspace.profileName,
              ) &&
              records.any(
                (row) =>
                    row['event'] == 'ws.hello' &&
                    row['profile'] == chat.key.workspace.profileName,
              ),
          'Combined hello reconnect restores canonical subscription',
        );
        final ownedRecords = records.where(
          (row) =>
              row['connection'] == owner.connection.id &&
              row['profile'] == chat.key.workspace.profileName,
        );
        final hellos = ownedRecords
            .where((row) => row['event'] == 'ws.hello')
            .toList();
        expect(hellos, hasLength(1));
        expect(hellos.single['rpc_method'], 'client.hello');
        expect(hellos.single['replayed_sessions'], greaterThanOrEqualTo(1));
        expect(
          ownedRecords.where(
            (row) => row['rpc_method'] == 'client.capabilities',
          ),
          isEmpty,
        );
        expect(chat.key.sessionId, savedId);
        expect(
          chat.reading.messages.any(
            (row) => row['content']?.toString().contains(firstMarker) == true,
          ),
          isTrue,
        );
        await captureJourney(tester, 'v1-hello-reconnected');
        await sendProductionText(
          tester,
          'Reply exactly $secondMarker. No tools or delegation.',
        );
        await waitForProductionState(
          tester,
          () =>
              !chat.runtime.blocksTurnAdmission &&
              chat.runtime.execution == ChatExecution.completed &&
              _savedReply(chat, secondMarker),
          'Provider answers after the real reconnect',
        );
        await owner.refreshHistory(chat, propagateFailure: true);
        final text = chat.reading.messages
            .map((row) => row['content'])
            .join('\n');
        expect(text, contains(firstMarker));
        expect(text, contains(secondMarker));
        expect(chat.runtime.error, isNull);
        await checkpoint();
        await captureJourney(tester, 'v1-hello-reply');
      },
    );
  });
}

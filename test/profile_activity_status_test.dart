import 'package:wing/core/services/chat_runtime.dart';
import 'support/composer_fixture.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/models/chat_runtime.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/widgets/profile_activity_status.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'profile_connection_identity_test.dart' show identityTestConnection;
import 'profile_workspace_controller_test.dart' show Host;

void main() {

  late Host host;
  late ProfileWorkspaceController controller;
  late WorkspaceRuntimeFixture runtimes;
  late AppPreferences appPreferences;
  late ProfileChat chat;
  late ChatRuntime runtime;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    runtimes = WorkspaceRuntimeFixture();
    host = Host()..running = false;
    host.ownedPatch = (endpoint, body, canDispatch, onDispatched) async {
      expect(endpoint, 'sessions/same');
      expect(body, {'unread': false, 'profile': 'a'});
      expect(canDispatch(), isTrue);
      onDispatched();
      return {'ok': true};
    };
    final preferences = await SharedPreferences.getInstance();
    appPreferences = AppPreferences(preferences);
    controller = ProfileWorkspaceController(
      access: ConnectionAccess(
        connection: identityTestConnection(),
        dashboardOAuth: null,
      ),
      connectionIdentity: 'activity-status',
      preferences: preferences,
      appPreferences: appPreferences,
      gatewayFactory: host.gateway,
      runtimeFactory: runtimes.create,
    );
    await controller.initialize();

    chat = await openFixtureChat(
      controller: controller,
      key: ProfileSessionKey(controller.current!.scope, 'same'),
      title: 'Activity',
    );
    runtime = runtimes.forChat(chat);
  });

  tearDown(() {
    controller.dispose();
    appPreferences.dispose();
  });

  String? label({bool executionInTranscript = false}) => ProfileActivityStatus(
    runtime: chat.runtime,
    subagents: chat.subagents,
    unconfirmedSubagentIds: chat.unconfirmedSubagentIds,
    saving: chat.composer.observation.saving,
    executionInTranscript: executionInTranscript,
  ).label;

  testWidgets('opening and offline reading omit the composer status', (
    tester,
  ) async {
    host.event('a', 'message.start');
    runtime.beginOpening();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileActivityStatus(
            runtime: chat.runtime,
            subagents: chat.subagents,
            unconfirmedSubagentIds: chat.unconfirmedSubagentIds,
            saving: chat.composer.observation.saving,
          ),
        ),
      ),
    );
    expect(label(), isNull);
    expect(tester.getSize(find.byType(ProfileActivityStatus)).height, 0);
    expect(find.byIcon(Icons.pending_outlined), findsNothing);

    runtime.installOfflineReading();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileActivityStatus(
            runtime: chat.runtime,
            subagents: chat.subagents,
            unconfirmedSubagentIds: chat.unconfirmedSubagentIds,
            saving: chat.composer.observation.saving,
          ),
        ),
      ),
    );
    expect(label(), isNull);
    expect(tester.getSize(find.byType(ProfileActivityStatus)).height, 0);

    runtime.finishOpening(error: 'Could not open conversation');
    expect(label(), 'Sending unavailable · Your draft is kept');
    runtime.recovered();
    expect(label(), 'Hermes is working…');
  });

  test('stock automatic and manual compression show their own activity', () {
    host.event('a', 'message.start');
    host.event('a', 'message.delta', {'text': 'Earlier response'});
    for (final kind in ['compacting', 'compressing']) {
      host.event('a', 'status.update', {'kind': kind});
      expect(label(), 'Summarizing conversation…');
      host.event('a', 'status.update', {'kind': 'process'});
      expect(label(), 'Summarizing conversation…');
      host.event('a', 'status.update', {'kind': 'compacted'});
      expect(label(), 'Writing response…');
    }
    runtime.completeTurn(failed: false, cancelled: false, error: null);
    runtime.beginCommand();
    host.event('a', 'status.update', {'kind': 'compressing'});
    expect(label(), 'Summarizing conversation…');
    runtime.finishCommand();
    expect(label(), 'Summarizing conversation…');
    host.event('a', 'status.update', {'kind': 'ready'});
    expect(label(), isNull);
  });

  test('compression retires on main progress and terminal evidence', () async {
    final progress = <String, Map<String, dynamic>>{
      'message.delta': {'text': 'Resumed'},
      'message.interim': {},
      'reasoning.delta': {'text': 'Resumed'},
      'reasoning.available': {'text': 'Resumed'},
      'tool.generating': {'name': 'web_search'},
      'tool.start': {'name': 'web_search', 'tool_id': 'search'},
      'tool.complete': {'name': 'web_search', 'tool_id': 'search'},
      'message.start': {},
      'message.complete': {'text': 'Done'},
      'turn.end': {},
      'error': {'message': 'Failed'},
      'session.info': {'running': false},
    };
    for (final event in progress.entries) {
      host.event('a', 'message.start');
      host.event('a', 'status.update', {'kind': 'compacting'});
      expect(chat.runtime.compacting, isTrue);
      host.event('a', event.key, event.value);
      expect(chat.runtime.compacting, isFalse, reason: event.key);
      expect(label(), isNot('Summarizing conversation…'), reason: event.key);
      await Future<void>.delayed(Duration.zero);
    }
  });

  test(
    'compression belongs to its chat and survives unrelated activity',
    () async {
      host.event('a', 'message.start');
      final read = runtime.captureRead();
      host.event('a', 'status.update', {'kind': 'compacting'});
      expect(read.current, isFalse);
      await controller.switchProfile('b');
      final other = await controller.createChat(canDispatch: () => true);
      host.event('b', 'message.start');
      host.event('b', 'message.delta', {'text': 'Other chat'});
      expect(other.runtime.compacting, isFalse);
      host.event('a', 'subagent.start', {'subagent_id': 'child'});
      host.event('a', 'session.usage', {
        'usage': {'compressions': 1},
      });
      host.event('a', 'session.info', {'running': true});
      expect(label(), 'Summarizing conversation… · 1 subagent active');
      host.event('a', 'clarify', {
        'request_id': 'city',
        'question': 'Which city?',
      });
      expect(label(), 'Waiting for your reply');
      runtime.beginRecovery();
      expect(label(), isNull);
      runtime.recovered();
      runtime.reconcileOpenRequests(const []);
      runtime.installResume({'session_id': 'a-runtime', 'running': true});
      expect(chat.runtime.compacting, isTrue);
      runtime.installResume({'session_id': 'a-runtime', 'running': false});
      expect(chat.runtime.compacting, isFalse);
      host.event('a', 'status.update', {'kind': 'compacting'});
      runtime.replaceRuntime('replacement');
      expect(chat.runtime.compacting, isFalse);
    },
  );

  for (final status in [
    ChatExecution.idle,
    ChatExecution.completed,
    ChatExecution.cancelled,
  ]) {
    test('$status has no active-work label', () {
      switch (status) {
        case ChatExecution.idle:
          runtime.resetCompleted();
        case ChatExecution.completed:
          runtime.completeTurn(failed: false, cancelled: false, error: null);
        case ChatExecution.cancelled:
          runtime.completeTurn(failed: false, cancelled: true, error: null);
        default:
          throw StateError('Unexpected fixture execution');
      }
      expect(label(), isNull);
    });
  }
  test('history failure asks for attention until recovered', () {
    runtime.reportError('History failed');
    expect(label(), 'History needs attention');
    runtime.reportError(null);
    expect(label(), isNull);
  });
  test('command execution reports work until it finishes', () {
    runtime.beginCommand();
    expect(label(), 'Running command…');
    runtime.finishCommand();
    expect(label(), isNull);
  });
  test('compact execution suppresses only generic work feedback', () {
    host.event('a', 'message.start');
    expect(label(executionInTranscript: true), isNull);
    host.event('a', 'status.update', {'kind': 'compacting'});
    expect(label(executionInTranscript: true), 'Summarizing conversation…');
    host.event('a', 'reasoning.delta', {'text': 'Inspect the result'});
    expect(label(executionInTranscript: true), isNull);
    host.event('a', 'clarify', {
      'request_id': 'city',
      'question': 'Which city?',
    });
    expect(label(executionInTranscript: true), 'Waiting for your reply');
    runtime.cancelRequest({'id': 'city', 'method': 'clarify'});
    runtime.completeTurn(failed: false, cancelled: false, error: null);
    runtime.beginCommand();
    expect(label(executionInTranscript: true), 'Running command…');
    runtime.finishCommand();
    runtime.failTurn('Turn failed');
    expect(label(executionInTranscript: true), 'Something went wrong');
  });

  test('unfinished child work stays visible after the main turn is idle', () {
    host.event('a', 'subagent.start', {'subagent_id': 'child'});
    expect(label(), 'Waiting for 1 subagent…');
  });
  test('submission feedback is reserved for the shared header', () {
    runtime.beginTurn(submitting: true);
    expect(label(), isNull);
  });
  test('failed turn has its own recovery status', () {
    runtime.failTurn('Turn failed');
    expect(label(), 'Something went wrong');
  });

  test('latest main event replaces writing and completed tool activity', () {
    host.event('a', 'message.start');
    host.event('a', 'message.delta', {'text': 'I will check.'});
    expect(label(), 'Writing response…');
    host.event('a', 'reasoning.delta', {'text': 'Planning the next step'});
    expect(label(), 'Thinking…');
    host.event('a', 'tool.generating', {'name': 'web_search'});
    expect(label(), 'Preparing Web search');
    host.event('a', 'tool.start', {
      'tool_id': 'search',
      'name': 'web_search',
      'context': 'Checking accommodation',
    });
    expect(label(), 'Using Web search · Checking accommodation');
    host.event('a', 'tool.complete', {
      'tool_id': 'search',
      'name': 'web_search',
    });
    expect(label(), 'Hermes is working…');
    // Accumulated text and reasoning remain in the transcript, not the status.
    expect(chat.reading.streaming, isNotEmpty);
    expect(
      chat.runtime.activityEntries.whereType<ChatReasoningEntry>().last.text,
      isNotEmpty,
    );
    host.event('a', 'message.delta', {'text': 'Here are the results.'});
    host.event('a', 'reasoning.available', {'text': 'Earlier reasoning'});
    expect(label(), 'Writing response…');
    host.event('a', 'message.interim');
    expect(label(), 'Hermes is working…');
  });

  test('parallel tools retain current work when another tool completes', () {
    host.event('a', 'message.start');
    host.event('a', 'tool.start', {'name': 'web_search', 'tool_id': 'one'});
    host.event('a', 'tool.start', {'name': 'read_file', 'tool_id': 'two'});
    host.event('a', 'tool.complete', {'name': 'read_file', 'tool_id': 'two'});
    expect(label(), 'Using Web search');
    host.event('a', 'tool.start', {
      'tool_id': 'one',
      'name': 'web_search',
      'context': 'Reading results',
    });
    expect(label(), 'Using Web search · Reading results');
    host.event('a', 'message.delta', {'text': 'Result'});
    host.event('a', 'tool.complete', {'tool_id': 'one'});
    expect(label(), 'Writing response…');
  });

  test('child updates never replace main activity or an input request', () {
    host.event('a', 'message.start');
    host.event('a', 'reasoning.delta', {'text': 'Planning'});
    host.event('a', 'subagent.start', {'subagent_id': 'child'});
    host.event('a', 'subagent.tool', {
      'subagent_id': 'child',
      'tool': 'read_file',
    });
    expect(label(), 'Thinking… · 1 subagent active');
    host.event('a', 'clarify', {
      'request_id': 'city',
      'question': 'Which city?',
    });
    expect(label(), 'Waiting for your reply');
    host.event('a', 'approval', {
      'request_id': 'file',
      'server_request_id': 'file-server',
      'command': 'Check a file',
    });
    expect(label(), 'Waiting for your approval');
    runtime.beginRecovery();
    expect(label(), isNull);
    runtime.recovered();
    runtime.reconcileOpenRequests(const []);
    runtime.completeTurn(failed: false, cancelled: false, error: null);
    expect(label(), 'Waiting for 1 subagent…');
    host.event('a', 'subagent.complete', {
      'subagent_id': 'child',
      'status': 'completed',
    });
    expect(label(), isNull);
  });

  test(
    'same-name tools retain latest context after a third call completes',
    () {
      host.event('a', 'message.start');
      host.event('a', 'tool.start', {'name': 'web_search', 'tool_id': 'one'});
      host.event('a', 'tool.start', {'name': 'web_search', 'tool_id': 'two'});
      host.event('a', 'tool.start', {'name': 'read_file', 'tool_id': 'three'});
      host.event('a', 'tool.start', {
        'tool_id': 'one',
        'name': 'web_search',
        'context': 'Latest search context',
      });
      expect(label(), 'Using Web search · Latest search context');
      host.event('a', 'tool.complete', {'tool_id': 'three'});
      expect(label(), 'Using Web search · Latest search context');
    },
  );

  test('a new submission clears the previous execution phase', () async {
    host.event('a', 'message.start');
    host.event('a', 'tool.start', {'name': 'web_search', 'tool_id': 'one'});
    runtime.recovered();
    runtime.reconcileOpenRequests(const []);
    runtime.completeTurn(failed: false, cancelled: false, error: null);
    chat.composer.editText('Next question');
    await controller.send(chat);
    expect(label(), 'Hermes is working…');
    expect(chat.runtime.tool, isNull);
  });

  test('preparation before tool ID assignment does not leave phantom work', () {
    host.event('a', 'message.start');
    host.event('a', 'tool.generating', {'name': 'web_search'});
    host.event('a', 'tool.start', {'name': 'web_search', 'tool_id': 'one'});
    host.event('a', 'tool.complete', {'tool_id': 'one'});
    expect(label(), 'Hermes is working…');
    expect(
      chat.runtime.toolActivities.where((item) => !item.isTerminal),
      isEmpty,
    );
  });

  test(
    'reconnect waits for fresh activity instead of reusing old text',
    () async {
      host.event('a', 'message.start');
      host.event('a', 'tool.start', {'name': 'web_search', 'tool_id': 'one'});
      host.running = true;
      host.inflight = {'assistant': 'Previous partial text', 'streaming': true};
      await controller.reconnect(chat.key.workspace);
      expect(label(), 'Hermes is working…');
      host.event('a', 'reasoning.delta', {'text': 'Next step'});
      expect(label(), 'Thinking…');
    },
  );
}

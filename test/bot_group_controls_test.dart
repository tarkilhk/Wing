import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/bots.dart';
import 'package:wing/core/models/operational_error.dart';
import 'package:wing/core/services/android_share_intent_service.dart';
import 'package:wing/core/services/attachment_draft_service.dart';
import 'package:wing/core/services/bot_group_read_state.dart';
import 'package:wing/core/services/bot_group_session.dart';
import 'package:wing/core/services/bots_preferences.dart';
import 'package:wing/core/services/ws_client.dart';

import 'support/bots_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late BotsFixture fixture;
  late BotsPreferences preferences;
  late BotGroup group;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await BotsPreferences.load();
    fixture = BotsFixture();
    group = (await fixture.repository.groupCatalog()).single;
  });
  BotGroupSession owner({OperationalErrorReporter? onOperationalError}) =>
      BotGroupSession(
        fixture.repository,
        group,
        reads: BotGroupReadState(),
        preferences: preferences,
        groupMessages: null,
        appearances: FixedGroupAppearances(const []),
        onOperationalError: onOperationalError,
      );
  Map<String, dynamic> event(
    int seq,
    String id,
    String kind,
    Map<String, dynamic> payload,
  ) => {
    'room_id': group.id,
    'seq': seq,
    'event_id': id,
    'kind': kind,
    'actor': {'kind': 'gateway', 'id': 'install:install-1'},
    'payload': payload,
    'created_at': 1791756000.0 + seq,
  };
  void bounded({int grants = 0}) {
    fixture.events.add(
      event(1, 'discussion-1', 'message.user', {
        'text': 'Explore',
        'thread_id': 'thread-1',
      }),
    );
    for (var i = 1; i <= grants; i++) {
      fixture.events.add(
        event(i + 1, 'continued-$i', 'room.continued', {
          'discussion_event_id': 'discussion-1',
          'thread_id': 'thread-1',
          'grant': i,
        }),
      );
    }
    fixture.events.add(
      event(grants + 2, 'bounded', 'room.activity', {
        'discussion_event_id': 'discussion-1',
        'thread_id': 'thread-1',
        'status': 'bounded',
      }),
    );
  }

  test(
    'automatic group read failure keeps history and reports only to Alerts',
    () async {
      final observations = <OperationalErrorObservation>[];
      final session = owner(onOperationalError: observations.add);
      addTearDown(session.dispose);
      await session.refresh();
      expect(observations.single.error, isNull);
      fixture.readHook = (_, method, _) async {
        if (method == 'groups.state') throw StateError('Offline');
        return null;
      };
      await session.refresh(explicit: false);
      expect(session.error, isNull);
      final issue = observations.last;
      expect(issue.operation, 'group-updates:${group.id}');
      expect(issue.error, isNotNull);
      await session.refresh();
      expect(session.error, isNotNull);
      fixture.readHook = null;
      await session.refresh();
      expect(session.error, isNull);
      expect(observations.last.operation, issue.operation);
      expect(observations.last.error, isNull);
    },
  );

  test(
    'reply keeps the selected thread and mention through refusal and reopen',
    () async {
      fixture.events.add({
        ...event(1, 'member-answer', 'message.member', {
          'text': 'First answer\nMore detail',
          'thread_id': 'original-thread',
        }),
        'actor': {'kind': 'member', 'id': 'atlas', 'display_name': 'Atlas'},
      });
      var session = owner();
      await session.refresh();
      await session.editMentions('Follow up');
      await session.replyTo(session.events.single);
      expect(session.reply!.threadId, 'original-thread');
      expect(session.reply!.quote, 'First answer');
      expect(session.draftText, '@Atlas Follow up');
      await session.replyTo(session.events.single);
      expect(session.draftText, '@Atlas Follow up');
      expect(fixture.commands, isEmpty);
      fixture.commandHook = (_, method, _) async {
        if (method == 'groups.send') {
          throw JsonRpcError(method, 'Refused', data: {'admitted': false});
        }
        return null;
      };
      expect(await session.send(session.draftText), false);
      expect(session.canChooseReply, true);
      expect(session.reply!.threadId, 'original-thread');
      fixture.commandHook = (_, method, _) async {
        if (method == 'groups.send') throw StateError('Connection lost');
        return null;
      };
      expect(await session.send(session.draftText), false);
      final attempt = fixture.commands.last.$3;
      expect((attempt['payload'] as Map)['thread_id'], 'original-thread');
      expect(session.canChooseReply, false);
      await session.cancelReply();
      expect(session.reply, isNotNull);
      session.dispose();
      SharedPreferences.resetStatic();
      preferences = await BotsPreferences.load();
      session = owner();
      addTearDown(session.dispose);
      expect(session.reply!.threadId, 'original-thread');
      expect(session.draftText, '@Atlas Follow up');
      fixture.commandHook = null;
      expect(await session.send(session.draftText), true);
      expect(fixture.commands.last.$3, attempt);
      expect(session.reply, isNull);
      expect(session.draftText, isEmpty);
      expect(
        preferences.messageDraft(group.scope.connectionIdentity, group.id),
        isNull,
      );
    },
  );

  test(
    'cancel reply returns to a new thread and rejects foreign message targets',
    () async {
      fixture.events.add(
        event(1, 'question', 'message.user', {
          'text': 'Question',
          'thread_id': 'original-thread',
        }),
      );
      final session = owner();
      addTearDown(session.dispose);
      await session.refresh();
      await session.replyTo(session.events.single);
      expect(session.draftText, isEmpty);
      expect(session.reply, isNotNull);
      expect(
        preferences.messageDraft(
          group.scope.connectionIdentity,
          'another-room',
        ),
        isNull,
      );
      final foreign = BotGroupEvent(
        sequence: 1,
        eventId: 'foreign',
        kind: 'message.user',
        actor: 'gateway',
        actorId: 'other',
        actorName: 'Other',
        timestamp: DateTime(2026),
        text: 'Other',
      );
      await session.replyTo(foreign);
      expect(session.reply!.threadId, 'original-thread');
      await session.cancelReply();
      expect(session.reply, isNull);
      await session.editMentions('New discussion');
      expect(await session.send(session.draftText), true);
      final command = fixture.commands.last.$3;
      expect((command['payload'] as Map)['thread_id'], command['event_id']);
    },
  );

  test(
    'definite refusal restores editable persisted draft; unknown keeps same identity',
    () async {
      await preferences.writeMessageDraft(
        group.scope.connectionIdentity,
        group.id,
        'First draft',
        const [],
        attachments: const [
          BotGroupAttachment(
            id: 'att_00000000000000000000000000000001',
            kind: 'file',
            name: 'notes.txt',
            mime: 'text/plain',
            size: 5,
          ),
        ],
      );
      final session = owner();
      addTearDown(session.dispose);
      await session.editMentions('First draft');
      fixture.commandHook = (_, method, _) async {
        if (method == 'groups.send') {
          throw JsonRpcError(
            method,
            'Attachment expired',
            data: {'admitted': false},
          );
        }
        return null;
      };
      expect(await session.send('First draft'), isFalse);
      final refusedId = fixture.commands.last.$3['event_id'];
      expect(session.pendingText, isNull);
      expect(session.canAddAttachments, isTrue);
      expect(session.attachments.single.name, 'notes.txt');
      expect(
        preferences
            .messageDraft(group.scope.connectionIdentity, group.id)!
            .pendingEventId,
        isNull,
      );
      await session.editMentions('Edited draft');
      fixture.commandHook = (_, method, _) async {
        if (method == 'groups.send') throw StateError('Connection lost');
        return null;
      };
      await session.send('Edited draft');
      final unknownId = fixture.commands.last.$3['event_id'];
      expect(unknownId, isNot(refusedId));
      expect(session.pendingText, 'Edited draft');
      expect(session.canAddAttachments, isFalse);
      await session.send('Edited draft');
      expect(fixture.commands.last.$3['event_id'], unknownId);
    },
  );

  test(
    'refresh confirming a pending message during retry settles cleanly without false error or leaked preview',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'wing-group-retry-race-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final cacheDir = Directory('${directory.path}/cache');
      final source = await File(
        '${directory.path}/notes.txt',
      ).writeAsString('hello');
      final outcomes = <BotGroupSendOutcome>[];
      Completer<void>? holdRetry;
      final session = BotGroupSession(
        fixture.repository,
        group,
        reads: BotGroupReadState(),
        preferences: preferences,
        groupMessages: null,
        appearances: FixedGroupAppearances(const []),
        beforeSend: (_, _) async => holdRetry?.future,
        afterSend: (_, outcome) async => outcomes.add(outcome),
        attachmentService: AttachmentDraftService(
          cacheDirectoryProvider: () async => cacheDir,
        ),
      );
      addTearDown(session.dispose);
      fixture.commandHook = (_, method, _) async =>
          method == 'groups.attachment.upload'
          ? const {
              'attachment_id': 'att_00000000000000000000000000000001',
              'kind': 'file',
              'name': 'notes.txt',
              'mime': 'text/plain',
              'size': 5,
            }
          : null;
      expect(
        await session.addAttachments([
          AndroidSharedFile(
            path: source.path,
            name: 'notes.txt',
            mediaType: 'text/plain',
            byteLength: 5,
          ),
        ]),
        isTrue,
      );
      expect(cacheDir.listSync(recursive: true).whereType<File>(), hasLength(1));

      await session.editMentions('Hello team');
      fixture.sendLost = true;
      expect(await session.send('Hello team'), isFalse);
      expect(session.pendingText, 'Hello team');
      expect(
        fixture.commands.where((call) => call.$2 == 'groups.send'),
        hasLength(1),
      );

      holdRetry = Completer<void>();
      final retrying = session.send('Hello team');
      await Future<void>.delayed(Duration.zero);
      await session.refresh(explicit: false);

      holdRetry.complete();
      expect(await retrying, isTrue);
      expect(session.error, isNull);
      expect(session.pendingText, isNull);
      expect(session.draftText, isEmpty);
      expect(session.attachments, isEmpty);
      expect(
        fixture.commands.where((call) => call.$2 == 'groups.send'),
        hasLength(1),
      );
      expect(outcomes.last.sequence, 1);
      for (
        var i = 0;
        i < 50 &&
            cacheDir.listSync(recursive: true).whereType<File>().isNotEmpty;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(cacheDir.listSync(recursive: true).whereType<File>(), isEmpty);
    },
  );

  test(
    'discard preserves exact attempt and obeys method capabilities',
    () async {
      fixture.pending.add({
        'kind': 'discard',
        'member_id': 'atlas',
        'task_id': 'uncertain',
        'execution_generation': 7,
      });
      final session = owner();
      addTearDown(session.dispose);
      await session.refresh();
      final action = session.runtime!.actions.single;
      fixture.commandHook = (_, method, params) async {
        if (method == 'groups.discard') {
          return {
            'discarded': true,
            'task': {'room_id': group.id, 'task_id': 'uncertain'},
          };
        }
        return null;
      };
      await session.discard(action);
      await session.refresh();
      expect(fixture.commands.last.$2, 'groups.discard');
      expect(fixture.commands.last.$3, {
        'room_id': group.id,
        'member_id': 'atlas',
        'task_id': 'uncertain',
        'execution_generation': 7,
      });
      fixture.readHook = (_, method, _) async => method == 'groups.capabilities'
          ? {
              'driver': true,
              'seatable_profiles': ['atlas', 'mira'],
              'methods': ['groups.state'],
              'authority_gateway_id': 'install:install-1',
              'persistent_process': true,
              'features': <String>[], 'room_link': <String, dynamic>{},
            }
          : null;
      await session.refresh();
      final count = fixture.commands.length;
      await session.discard(action);
      expect(fixture.commands.length, count);
      expect(session.canStopGroupWork, isFalse);
    },
  );

  test(
    'bounded Continue is discussion-bound and refuses exhausted, superseded and stopped discussions',
    () async {
      bounded();
      final session = owner();
      addTearDown(session.dispose);
      await session.refresh();
      expect(session.continuations.single.discussionEventId, 'discussion-1');
      fixture.commandHook = (_, method, params) async {
        if (method != 'groups.continue') return null;
        final continued = event(3, 'continued-1', 'room.continued', {
          'discussion_event_id': params['discussion_event_id'],
          'thread_id': 'thread-1',
          'grant': 1,
        });
        fixture.events.add(continued);
        return {'continued': true, 'event': continued};
      };
      await session.continueDiscussion(session.continuations.single);
      expect(fixture.commands.last.$3, {
        'room_id': group.id,
        'discussion_event_id': 'discussion-1',
      });
      expect(session.continuations, isEmpty);
      fixture.events.add(
        event(4, 'bounded-again', 'room.activity', {
          'discussion_event_id': 'discussion-1',
          'thread_id': 'thread-1',
          'status': 'bounded',
        }),
      );
      fixture.events.add(
        event(5, 'stop', 'room.stop_requested', {'cancel_id': 'external'}),
      );
      await session.refresh();
      expect(session.continuations, isEmpty);
    },
  );

  test(
    'continuation budget and newer same-thread message are authoritative',
    () async {
      bounded(grants: 5);
      final session = owner();
      await session.refresh();
      expect(session.continuations, isEmpty);
      session.dispose();
      // Independent owner replays the revised fixture from the beginning.
      fixture.events.clear();
      bounded();
      fixture.events.add(
        event(3, 'new-message', 'message.user', {
          'text': 'New',
          'thread_id': 'thread-1',
        }),
      );
      final next = owner();
      addTearDown(next.dispose);
      await next.refresh();
      expect(next.continuations, isEmpty);
    },
  );

  test(
    'Stop remains available during send and waits for its own durable fence',
    () async {
      final session = owner();
      addTearDown(session.dispose);
      await session.refresh();
      final send = Completer<void>();
      fixture.commandHook = (_, method, params) async {
        if (method == 'groups.send') {
          await send.future;
          throw StateError('Lost response');
        }
        if (method == 'groups.stop') return {'cancelled': 0};
        return null;
      };
      await session.editMentions('Explore');
      final sending = session.send('Explore');
      await Future<void>.delayed(Duration.zero);
      expect(session.canStopGroupWork, isTrue);
      await session.stop();
      expect(session.awaitingStopFence, isTrue);
      final cancelId = fixture.commands
          .where((c) => c.$2 == 'groups.stop')
          .single
          .$3['cancel_id'];
      fixture.events.add(
        event(1, 'fence', 'room.stop_requested', {'cancel_id': cancelId}),
      );
      await session.refresh();
      expect(session.awaitingStopFence, isFalse);
      send.complete();
      await sending;
    },
  );

  Future<BotGroupSession> workingOwner() async {
    final state = await fixture.read('default', 'groups.state', {
      'room_id': group.id,
    });
    (state['driver_status'] as Map<String, dynamic>)['working'] = true;
    fixture.readHook = (_, method, _) async =>
        method == 'groups.state' ? state : null;
    final session = owner();
    addTearDown(session.dispose);
    await session.refresh();
    return session;
  }

  for (final refusal in [
    'preflight',
    'permission_denied',
    'profile_mismatch',
    'runtime_coordination_required',
  ]) {
    test('Stop $refusal failure permits a later natural Continue', () async {
      final session = await workingOwner();
      if (refusal == 'preflight') {
        fixture.beforeCommand = () async => throw StateError('Offline');
      } else {
        fixture.commandHook = (_, method, _) async =>
            throw JsonRpcError(method, 'Stop refused', reason: refusal);
      }
      await session.stop();
      expect(session.error, 'Stop could not be confirmed.');
      expect(session.awaitingStopFence, isFalse);
      expect(fixture.commands.length, refusal == 'preflight' ? 0 : 1);
      fixture.readHook = null;
      bounded();
      await session.refresh();
      expect(session.canStopGroupWork, isFalse);
      expect(session.continuations.single.discussionEventId, 'discussion-1');
    });
  }

  for (final failure in ['timeout', 'unknown', 'malformed', 'wrong method']) {
    test('Stop retains its dispatched fence after $failure', () async {
      final session = await workingOwner();
      fixture.commandHook = (_, method, _) async {
        if (failure == 'malformed') return {};
        if (failure == 'unknown') throw StateError('Lost response');
        throw JsonRpcError(
          failure == 'wrong method' ? 'groups.state' : method,
          'Unconfirmed',
          reason: failure == 'timeout'
              ? 'request_timeout'
              : 'permission_denied',
        );
      };
      await session.stop();
      expect(session.awaitingStopFence, isTrue);
      fixture.readHook = null;
      bounded();
      await session.refresh();
      expect(session.boundedDiscussions, hasLength(1));
      expect(session.continuations, isEmpty);
      final cancelId = fixture.commands.single.$3['cancel_id'];
      fixture.events.add(
        event(3, 'confirmed-stop', 'room.stop_requested', {
          'cancel_id': cancelId,
        }),
      );
      await session.refresh();
      expect(session.awaitingStopFence, isFalse);
    });
  }

  for (final secondFailure in ['preflight', 'refused', 'prior observed']) {
    test('Stop preserves prior uncertainty after $secondFailure', () async {
      final session = await workingOwner();
      fixture.commandHook = (_, _, _) async =>
          throw StateError('Lost response');
      await session.stop();
      final priorId = fixture.commands.single.$3['cancel_id'];
      final second = Completer<void>();
      if (secondFailure == 'preflight') {
        fixture.beforeCommand = () async => throw StateError('Offline');
      } else {
        fixture.commandHook = (_, method, _) async {
          await second.future;
          throw JsonRpcError(method, 'Refused', reason: 'permission_denied');
        };
      }
      final stopping = session.stop();
      await Future<void>.delayed(Duration.zero);
      if (secondFailure == 'prior observed') {
        fixture.events.add(
          event(1, 'prior-stop', 'room.stop_requested', {'cancel_id': priorId}),
        );
        await session.refresh();
      }
      second.complete();
      await stopping;
      expect(session.awaitingStopFence, secondFailure != 'prior observed');
      if (secondFailure != 'prior observed') {
        fixture.events.add(
          event(1, 'prior-stop', 'room.stop_requested', {'cancel_id': priorId}),
        );
        await session.refresh();
        expect(session.awaitingStopFence, isFalse);
      }
    });
  }

  test(
    'Stop keeps an older uncertain request fenced after a newer Stop settles',
    () async {
      final session = await workingOwner();
      fixture.commandHook = (_, method, _) async => throw JsonRpcError(
        method,
        'Timed out before the fence was observed',
        reason: 'request_timeout',
      );
      await session.stop();
      final olderId = fixture.commands.single.$3['cancel_id'];
      fixture.commandHook = (_, _, params) async {
        fixture.events.add(
          event(1, 'newer-stop', 'room.stop_requested', {
            'cancel_id': params['cancel_id'],
          }),
        );
        return {'cancelled': 0};
      };
      await session.stop();
      expect(fixture.commands, hasLength(2));
      expect(session.awaitingStopFence, isTrue);
      fixture.readHook = null;
      fixture.events.addAll([
        event(2, 'new-discussion', 'message.user', {
          'text': 'New discussion after the confirmed Stop',
          'thread_id': 'new-thread',
        }),
        event(3, 'new-bounded', 'room.activity', {
          'discussion_event_id': 'new-discussion',
          'thread_id': 'new-thread',
          'status': 'bounded',
        }),
      ]);
      await session.refresh();
      expect(
        session.boundedDiscussions.single.discussionEventId,
        'new-discussion',
      );
      expect(session.continuations, isEmpty);
      fixture.events.add(
        event(4, 'older-stop-arrives', 'room.stop_requested', {
          'cancel_id': olderId,
        }),
      );
      await session.refresh();
      expect(session.awaitingStopFence, isFalse);
      expect(session.boundedDiscussions, isEmpty);
    },
  );

  test(
    'context validates byte limit and retries the same uncertain write identity',
    () async {
      final session = owner();
      addTearDown(session.dispose);
      await session.refresh();
      expect(
        await session.saveContext(BotGroupContext(notes: '😀' * 1025)),
        isFalse,
      );
      expect(fixture.commands, isEmpty);
      fixture.commandHook = (_, method, _) async {
        if (method == 'groups.context') {
          throw StateError('Lost acknowledgement');
        }
        return null;
      };
      const value = BotGroupContext(
        purpose: 'Review Wing',
        notes: 'Check source',
        routing: 'auto',
      );
      expect(await session.saveContext(value), isFalse);
      final id = fixture.commands.last.$3['event_id'];
      fixture.commandHook = (_, method, params) async =>
          method == 'groups.context'
          ? {
              'context': value.toJson(),
              'event': event(
                1,
                params['event_id'] as String,
                'room.context_set',
                value.toJson(),
              ),
            }
          : null;
      expect(await session.saveContext(value), isTrue);
      expect(fixture.commands.last.$3['event_id'], id);
      expect(session.context, value);
    },
  );

  test(
    'read begun during settings save cannot overwrite its confirmed context',
    () async {
      final session = owner();
      addTearDown(session.dispose);
      await session.refresh();
      final oldState = await fixture.read('default', 'groups.state', {
        'room_id': group.id,
      });
      const value = BotGroupContext(purpose: 'Confirmed purpose');
      final saveGate = Completer<void>();
      final oldRead = Completer<Map<String, dynamic>>();
      var firstRead = true;
      fixture.readHook = (_, method, _) async {
        if (method != 'groups.state') return null;
        if (firstRead) {
          firstRead = false;
          return oldRead.future;
        }
        return {...oldState, 'context': value.toJson()};
      };
      fixture.commandHook = (_, method, params) async {
        if (method != 'groups.context') return null;
        await saveGate.future;
        return {
          'context': value.toJson(),
          'event': event(
            1,
            params['event_id'] as String,
            'room.context_set',
            value.toJson(),
          ),
        };
      };
      final saving = session.saveContext(value);
      final reading = session.refresh();
      await Future<void>.delayed(Duration.zero);
      saveGate.complete();
      expect(await saving, isTrue);
      oldRead.complete(oldState);
      await reading;
      expect(session.context, value);
    },
  );

  test(
    'member progress retains backend timestamps and drops missing retry progress',
    () async {
      final state = await fixture.read('default', 'groups.state', {
        'room_id': group.id,
      });
      final status = state['driver_status'] as Map<String, dynamic>;
      status['member_activity'] = [
        {
          'member_id': 'atlas',
          'status': 'running',
          'thread_id': 'discussion-thread',
          'round_index': 2,
          'tool': 'terminal',
          'started_at': 1791756000.0,
          'progress_at': 1791756012.0,
        },
      ];
      fixture.readHook = (_, method, _) async =>
          method == 'groups.state' ? state : null;
      final session = owner();
      addTearDown(session.dispose);
      await session.refresh();
      var activity = session.runtime!.memberActivity.single;
      expect(activity.tool, 'terminal');
      expect(activity.threadId, 'discussion-thread');
      expect(activity.roundIndex, 2);
      expect(
        activity.progressAt!.difference(activity.startedAt!),
        const Duration(seconds: 12),
      );
      status['member_activity'] = [
        {
          'member_id': 'atlas',
          'status': 'queued',
          'thread_id': 'discussion-thread',
        },
      ];
      await session.refresh();
      activity = session.runtime!.memberActivity.single;
      expect(activity.tool, isNull);
      expect(activity.startedAt, isNull);
      expect(activity.progressAt, isNull);
    },
  );
}

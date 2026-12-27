import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/bots.dart';
import 'package:wing/core/models/profile_colors.dart';
import 'package:wing/core/models/bot_group_peer.dart';
import 'package:wing/core/screens/bots/bot_group_screen.dart';
import 'package:wing/core/screens/bots/bot_group_members_sheet.dart';
import 'package:wing/core/services/bot_group_session.dart';
import 'package:wing/core/services/bot_group_read_state.dart';
import 'package:wing/core/services/bots_preferences.dart';
import 'package:wing/core/services/ws_client.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/background_markdown_content.dart';

import 'support/bots_fixture.dart';
import 'helpers/journey_controls.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (!const bool.fromEnvironment('CAPTURE_HERMES_V1_GROUPS')) return;
    const fonts = String.fromEnvironment('CAPTURE_FONT_DIR');
    for (final entry in {
      WingTypography.sans: 'Roboto-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      await (FontLoader(entry.key)..addFont(
            File(
              '$fonts/${entry.value}',
            ).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    }
  });
  late BotsFixture fixture;
  late BotsPreferences preferences;
  late BotGroup group;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await BotsPreferences.load();
    fixture = BotsFixture();
    group = (await fixture.repository.groupCatalog()).single;
  });
  BotGroupSession owner() => BotGroupSession(
    fixture.repository,
    group,
    reads: BotGroupReadState(),
    preferences: preferences,
    groupMessages: null,
    appearances: FixedGroupAppearances(const []),
  );
  BotGroupMember forge() => const BotGroupMember(
    id: 'forge',
    profile: 'forge',
    handle: 'bot_forge',
    name: 'Forge',
    target: BotGroupTarget.local('forge'),
  );
  Map<String, dynamic> event(
    int seq,
    String kind,
    String id,
    Map<String, dynamic> payload, {
    String actor = 'atlas',
    String actorName = 'Atlas at the time',
  }) => {
    'room_id': group.id,
    'seq': seq,
    'event_id': id,
    'kind': kind,
    'actor': {'kind': 'member', 'id': actor, 'display_name': actorName},
    'created_at': 1791756000.0 + seq,
    'payload': payload,
  };

  test('runtime and roster replies preserve catalog artwork', () async {
    final picture = Uint8List.fromList([1, 2, 3]);
    group = group.withIcon(
      picture: picture,
      color: ProfileColorChoice.cyan,
      revision: 7,
    );
    final session = owner();
    addTearDown(session.dispose);
    void expectArtwork() {
      expect(session.group.picture, picture);
      expect(session.group.iconColor, ProfileColorChoice.cyan);
      expect(session.group.iconRevision, 7);
    }

    await session.refresh();
    expectArtwork();
    await session.memberChoices();
    expectArtwork();
    expect(
      await session.saveMembers([
        session.group.members.first,
        forge(),
      ], expectedRoom: session.group),
      true,
    );
    expectArtwork();
    expect(session.group.members.last.profile, 'forge');
    expect(session.group.revision, greaterThan(group.revision!));
  });

  for (final value in ['missing', 'empty', 'null']) {
    test(
      'retained unnamed seats keep $value names out of the wire mutation',
      () async {
        final members = fixture.room['members'] as List;
        final seat = members.first as Map;
        switch (value) {
          case 'missing':
            seat.remove('display_name');
          case 'empty':
            seat['display_name'] = '';
          case 'null':
            seat['display_name'] = null;
        }
        group = (await fixture.repository.groupCatalog()).single;
        expect(group.members.first.name, 'atlas');
        expect(group.members.first.toJson().containsKey('display_name'), false);
        final session = owner();
        addTearDown(session.dispose);
        await session.refresh();
        expect(
          await session.saveMembers([
            group.members.first,
            forge(),
          ], expectedRoom: group),
          true,
        );
        final sent = fixture.commands.single.$3['members'] as List;
        expect((sent.first as Map).containsKey('display_name'), false);
        expect(session.group.members.first.hasDisplayName, false);
      },
    );
  }

  test(
    'local additions avoid retained remote IDs and restore removed local seats',
    () async {
      final bot = (await fixture.repository.bots()).singleWhere(
        (bot) => bot.profile.name == 'forge',
      );
      const peer = BotGroupMember(
        id: 'forge',
        profile: 'forge',
        handle: 'bot_forge',
        name: 'Remote Forge',
        target: BotGroupTarget.peer(
          profile: 'forge',
          installationId: 'install:remote',
          peerId: 'remote',
          capabilityDigest: 'digest',
        ),
      );
      final added = BotGroupMember.localAddition(
        bot,
        selected: [peer],
        existing: [peer],
      );
      expect(added.id, 'forge_local');
      expect(added.handle, 'bot_forge_local');
      expect(added.target.isPeer, false);
      final restored = BotGroupMember.localAddition(
        bot,
        selected: [peer],
        existing: [peer, added],
      );
      expect(identical(restored, added), true);
      expect(peer.toJson()['member_id'], 'forge');
    },
  );

  test(
    'member edit captures revision and preserves room history and draft',
    () async {
      fixture.events.add(
        event(1, 'message.member', 'reply-1', {'text': 'Original reply'}),
      );
      final session = owner();
      addTearDown(session.dispose);
      await session.refresh();
      await session.editMentions('Keep this draft');
      final before =
          session.reading.messages.single['_discussion_event'] as BotGroupEvent;
      final members = [session.group.members.first, forge()];
      expect(await session.saveMembers(members, expectedRoom: group), true);
      expect(session.group.id, group.id);
      expect(session.group.revision, greaterThan(group.revision!));
      expect(session.group.members.map((member) => member.profile), [
        'atlas',
        'forge',
      ]);
      expect(session.draftText, 'Keep this draft');
      expect(session.reading.messages.single['content'], before.text);
      final command = fixture.commands.single;
      expect(command.$1, 'default');
      expect(command.$2, 'groups.members.update');
      expect(command.$3['expected_revision'], 1);
      expect(command.$3['event_id'], isNotEmpty);
      await session.refresh();
      expect(session.error, isNull);
      expect(
        session.reading.messageForRow(session.reading.messages.first).sender,
        'Atlas at the time',
      );
      expect(session.draftText, 'Keep this draft');
    },
  );

  test(
    'external local roster update keeps authority, receipts and transcript',
    () async {
      fixture.events.add(
        event(1, 'message.member', 'reply-1', {'text': 'Before the edit'}),
      );
      final session = owner();
      addTearDown(session.dispose);
      await session.refresh();
      await session.editMentions('Unsent');
      fixture.room['members'] = [
        group.members.first.toJson(),
        forge().toJson(),
      ];
      fixture.room['revision'] = 2;
      await session.refresh();
      expect(session.error, isNull);
      expect(session.group.members.last.profile, 'forge');
      expect(session.group.sameAuthority(group), true);
      expect(session.group.sameRoster(group), false);
      expect(session.reading.messages.single['content'], 'Before the edit');
      expect(session.draftText, 'Unsent');
      expect((await fixture.repository.groupState(group)).roomAvailable, true);
      final current = session.group;
      session.updateDetails(group);
      expect(
        session.group.revision,
        current.revision,
        reason: 'Late older metadata cannot undo the edit',
      );
    },
  );

  test(
    'unknown member edit retries the exact immutable event and revision',
    () async {
      final session = owner();
      addTearDown(session.dispose);
      await session.refresh();
      final members = [session.group.members.first, forge()];
      fixture.commandHook = (_, method, _) async {
        if (method == 'groups.members.update') {
          throw StateError('Lost response');
        }
        return null;
      };
      expect(await session.saveMembers(members, expectedRoom: group), false);
      final original = fixture.commands.single.$3;
      expect(session.membersUncertain, true);
      fixture.commandHook = null;
      // A changed argument cannot alter an already-dispatched unknown attempt.
      expect(
        await session.saveMembers(group.members, expectedRoom: group),
        true,
      );
      expect(fixture.commands.last.$3, original);
      expect(session.group.members.last.profile, 'forge');
      expect(session.membersUncertain, false);
    },
  );

  test(
    'refused member edit retains current roster and allows a revised draft',
    () async {
      final session = owner();
      addTearDown(session.dispose);
      await session.refresh();
      fixture.commandHook = (_, method, _) async {
        if (method == 'groups.members.update') {
          throw JsonRpcError(
            method,
            'Finish the current discussion first.',
            code: 4129,
          );
        }
        return null;
      };
      expect(
        await session.saveMembers([
          group.members.first,
          forge(),
        ], expectedRoom: group),
        false,
      );
      expect(session.group.sameRoster(group), true);
      expect(session.membersUncertain, false);
      expect(session.error, 'Finish the current discussion first.');
      fixture.commandHook = null;
      expect(
        await session.saveMembers([
          ...group.members,
          forge(),
        ], expectedRoom: group),
        true,
      );
      expect(session.group.members.length, 3);
    },
  );

  test(
    'tool receipts link exact message and member without exposing private payload',
    () async {
      fixture.events.addAll([
        event(1, 'message.member', 'reply-1', {'text': 'Result'}),
        event(2, 'turn.tools', 'receipt-1', {
          'member_id': 'atlas',
          'message_event_id': 'reply-1',
          'omitted': 3,
          'tools': [
            {
              'name': 'terminal',
              'status': 'ok',
              'duration_s': 0,
              'arguments': 'PRIVATE',
              'result': 'PRIVATE',
            },
            {'name': 'read_file', 'status': 'error', 'duration_s': 1.25},
            {'name': 'web_search', 'status': 'ok', 'duration_s': -2},
          ],
        }, actor: 'gateway'),
        event(3, 'message.member', 'reply-2', {
          'text': 'Different member',
        }, actor: 'mira'),
        event(4, 'turn.tools', 'receipt-2', {
          'member_id': 'atlas',
          'message_event_id': 'reply-2',
          'tools': [
            {'name': 'terminal', 'status': 'ok'},
          ],
        }, actor: 'gateway'),
      ]);
      final session = owner();
      addTearDown(session.dispose);
      await session.refresh();
      final rows = session.reading.messages;
      expect(rows.length, 2);
      final first = session.reading.messageForRow(rows.first);
      expect(first.groupTools.map((tool) => tool.name), [
        'terminal',
        'read_file',
        'web_search',
      ]);
      expect(first.groupTools.first.durationSeconds, 0);
      expect(first.groupTools[1].error, true);
      expect(first.groupTools.last.durationSeconds, isNull);
      expect(first.groupToolsOmitted, 3);
      expect(session.reading.messageForRow(rows.last).groupTools, isEmpty);
      expect(
        (await session.readRecentMessages(
          limit: 2,
          canRead: () => true,
        )).first.tools.length,
        3,
      );
    },
  );

  for (final brightness in const [Brightness.dark]) {
    for (final enlarged in [false, true]) {
      testWidgets(
        'member form and receipts render ${brightness.name} enlarged=$enlarged',
        (tester) async {
          tester.view.physicalSize = Size(enlarged ? 320 : 390, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          fixture.events.addAll([
            event(1, 'message.member', 'reply-1', {
              'text': 'The report is ready.',
            }),
            event(2, 'turn.tools', 'receipt-1', {
              'member_id': 'atlas',
              'message_event_id': 'reply-1',
              'omitted': 2,
              'tools': [
                {'name': 'read_file', 'status': 'error', 'duration_s': 1.25},
              ],
            }, actor: 'gateway'),
          ]);
          final session = owner();
          final boundary = GlobalKey();
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: wingTheme(brightness),
                builder: (_, child) => MediaQuery(
                  data: MediaQueryData(
                    size: Size(enlarged ? 320 : 390, 844),
                    textScaler: TextScaler.linear(enlarged ? 2 : 1),
                  ),
                  child: child!,
                ),
                home: BotGroupScreen(
                  createSession: () => session,
                  voiceInputSettings: () => null,
                  stopVoicePlayback: () async {},
                ),
              ),
            ),
          );
          for (var i = 0; i < 12; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(session.error, isNull);
          await tapJourneyControl(tester, find.text('Activity · 1 tool'));
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.text('Failed'), findsOneWidget);
          expect(
            find.text('2 more tool calls were not included'),
            findsOneWidget,
          );
          await revealJourneyControl(tester, find.text('Failed'));
          await _capture(
            tester,
            boundary,
            'tools-${brightness.name}-$enlarged',
          );
          final profileResult = await fixture.read('default', 'profiles.list', {
            'include_sessions': true,
          });
          final heldRead = Completer<Map<String, dynamic>?>();
          fixture.readHook = (_, method, _) =>
              method == 'profiles.list' ? heldRead.future : Future.value();
          await tapJourneyControl(tester, find.byTooltip('Group options'));
          await tester.pump(const Duration(milliseconds: 300));
          await tapJourneyControl(tester, find.text('Edit members'));
          for (var i = 0; i < 8; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(find.byType(BotGroupMembersSheet), findsOneWidget);
          expect(
            find.byWidgetPredicate(
              (widget) =>
                  widget is StudioLoading &&
                  widget.label == 'Loading group members',
            ),
            findsOneWidget,
          );
          await _capture(
            tester,
            boundary,
            'members-loading-${brightness.name}-$enlarged',
          );
          heldRead.complete(profileResult);
          fixture.readHook = null;
          for (var i = 0; i < 3; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          await tester.ensureVisible(find.byTooltip('Add Forge'));
          await tapJourneyControl(tester, find.byTooltip('Add Forge'));
          await tester.pump();
          final held = Completer<Map<String, dynamic>?>();
          fixture.commandHook = (_, method, _) =>
              method == 'groups.members.update' ? held.future : Future.value();
          await tapJourneyControl(tester, find.byTooltip('Save group members'));
          for (var i = 0; i < 3; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(find.byType(CircularProgressIndicator), findsOneWidget);
          await _capture(
            tester,
            boundary,
            'members-pending-${brightness.name}-$enlarged',
          );
          held.completeError(
            JsonRpcError(
              'groups.members.update',
              'Finish the current discussion first.',
              code: 4129,
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(
            find.descendant(
              of: find.byType(BotGroupMembersSheet),
              matching: find.text('Finish the current discussion first.'),
            ),
            findsOneWidget,
          );
          expect(find.text('Forge'), findsOneWidget);
          await _capture(
            tester,
            boundary,
            'members-refused-${brightness.name}-$enlarged',
          );
          fixture.commandHook = null;
          await tapJourneyControl(tester, find.byTooltip('Save group members'));
          for (var i = 0; i < 8; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(find.byType(BotGroupMembersSheet), findsNothing);
          expect(session.group.members.length, 3);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  if (!const bool.fromEnvironment('CAPTURE_HERMES_V1_GROUPS')) return;
  await tester.pump(const Duration(milliseconds: 300));
  for (var attempt = 0; attempt < 200; attempt++) {
    final pending = tester
        .stateList<BackgroundMarkdownContentState>(
          find.byType(BackgroundMarkdownContent, skipOffstage: false),
        )
        .any((state) => state.pending);
    if (!pending) break;
    if (attempt == 199) fail('Group Markdown did not settle for capture');
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final output = Directory('build/design-previews/hermes-v1-groups');
    await output.create(recursive: true);
    await File(
      '${output.path}/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
  });
}

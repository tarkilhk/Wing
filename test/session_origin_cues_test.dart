import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/chat_list_status.dart';
import 'package:wing/core/models/chat_list_view.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/theme/wing_icons.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/chat_status_dot.dart';
import 'package:wing/core/widgets/recent_identity_card.dart';
import 'package:wing/core/widgets/session_origin_cues.dart';
import 'package:wing/core/widgets/studio_loading.dart';

void main() {
  Future<void> pumpCue(
    WidgetTester tester,
    Widget child, {
    Brightness brightness = Brightness.light,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: wingTheme(brightness),
        home: Scaffold(body: Center(child: child)),
      ),
    );
  }

  group('SessionSourceCue', () {
    for (final raw in [null, '', '   ', '\t\n']) {
      testWidgets('renders nothing for blank/null source ($raw)', (
        tester,
      ) async {
        await pumpCue(tester, SessionSourceCue(source: raw));
        expect(find.byType(Icon), findsNothing);
        expect(find.byType(Tooltip), findsNothing);
        expect(find.byType(Text), findsNothing);
        expect(SessionSourceCue.isVisible(raw), isFalse);
      });
    }

    final knownMappings = <(String, IconData, String)>[
      ('mobile', Icons.smartphone_outlined, 'Source: Mobile'),
      ('gui', Icons.desktop_windows_outlined, 'Source: Desktop'),
      ('Desktop', Icons.desktop_windows_outlined, 'Source: Desktop'),
      ('web', Icons.language_outlined, 'Source: Web'),
      ('dashboard', Icons.language_outlined, 'Source: Web'),
      ('cli', Icons.terminal_outlined, 'Source: CLI'),
      ('api', Icons.api_outlined, 'Source: API'),
      ('acp', Icons.api_outlined, 'Source: API'),
      ('telegram', Icons.send_outlined, 'Source: Telegram'),
      ('discord', Icons.forum_outlined, 'Source: Discord'),
      ('slack', Icons.tag_outlined, 'Source: Slack'),
      ('whatsapp', Icons.chat_outlined, 'Source: WhatsApp'),
      ('signal', Icons.chat_outlined, 'Source: Signal'),
      ('imessage', Icons.chat_outlined, 'Source: iMessage'),
      ('sms', Icons.chat_outlined, 'Source: SMS'),
      ('email', Icons.mail_outline, 'Source: Email'),
      ('matrix', Icons.hub_outlined, 'Source: Matrix'),
      ('homeassistant', Icons.home_outlined, 'Source: Home Assistant'),
      ('cron', Icons.event_repeat_outlined, 'Source: Scheduled'),
      ('cron_output', Icons.event_repeat_outlined, 'Source: Scheduled'),
      ('subagent', Icons.account_tree_outlined, 'Source: Subagent'),
      ('tool', Icons.build_outlined, 'Source: Tool'),
      ('oneshot', Icons.build_outlined, 'Source: Tool'),
      ('bot_room', Icons.groups_outlined, 'Source: Agent room'),
    ];

    for (final (source, expectedIcon, expectedLabel) in knownMappings) {
      testWidgets('maps "$source" to $expectedLabel icon-only cue', (
        tester,
      ) async {
        await pumpCue(tester, SessionSourceCue(source: source));
        final icon = tester.widget<Icon>(find.byType(Icon));
        expect(icon.icon, expectedIcon);
        expect(icon.size, 14);
        expect(find.byTooltip(expectedLabel), findsOneWidget);
        expect(find.bySemanticsLabel(expectedLabel), findsOneWidget);
        expect(find.byType(Text), findsNothing);
      });
    }

    for (final brightness in const [Brightness.dark]) {
      testWidgets(
        'maps "  WING  " to WingMarkIcon in ${brightness.name} theme',
        (tester) async {
          await pumpCue(
            tester,
            const SessionSourceCue(source: '  WING  '),
            brightness: brightness,
          );
          final mark = tester.widget<WingMarkIcon>(find.byType(WingMarkIcon));
          expect(mark.size, 14);
          expect(mark.color, WingTokens.forBrightness(brightness).muted);
          expect(find.byType(Icon), findsNothing);
          expect(find.byTooltip('Source: Wing'), findsOneWidget);
          expect(find.bySemanticsLabel('Source: Wing'), findsOneWidget);
          expect(find.byType(Text), findsNothing);
        },
      );
    }

    testWidgets(
      'clientName "wing" overrides source "gui" to WingMarkIcon while plain "gui" stays Desktop',
      (tester) async {
        expect(
          effectiveSessionOrigin('gui', clientName: 'wing'),
          'wing',
        );
        expect(
          effectiveSessionOrigin('gui', clientName: '  WING  '),
          'wing',
        );
        expect(
          SessionSourceCue.isVisible(null, clientName: 'wing'),
          isTrue,
        );
        expect(effectiveSessionOrigin('gui'), 'gui');

        await pumpCue(
          tester,
          const SessionSourceCue(source: 'gui', clientName: 'wing'),
        );
        expect(find.byType(WingMarkIcon), findsOneWidget);
        expect(find.byType(Icon), findsNothing);
        expect(find.byTooltip('Source: Wing'), findsOneWidget);
        expect(find.bySemanticsLabel('Source: Wing'), findsOneWidget);

        await pumpCue(tester, const SessionSourceCue(source: 'gui'));
        expect(find.byType(WingMarkIcon), findsNothing);
        expect(
          tester.widget<Icon>(find.byType(Icon)).icon,
          Icons.desktop_windows_outlined,
        );
        expect(find.byTooltip('Source: Desktop'), findsOneWidget);

        await pumpCue(
          tester,
          const ChatStatusDot(
            ChatListStatus.unread,
            source: 'gui',
            clientName: 'wing',
          ),
        );
        expect(find.byType(WingMarkIcon), findsOneWidget);
        expect(find.byTooltip('Source: Wing'), findsOneWidget);
        final pip = tester.widget<PositionedDirectional>(
          find.byType(PositionedDirectional),
        );
        expect(pip.end, 0);
        expect(pip.bottom, 0);
        expect(pip.top, isNull);

        final recentScope = WorkspaceScope(
          connectionId: 'conn-id',
          connectionIdentity: 'conn',
          profileName: 'personal',
        );
        await pumpCue(
          tester,
          RecentIdentityCard(
            item: WorkspaceRecentItem.chat(
              ProfileRecentChat(
                key: ProfileSessionKey(recentScope, 'wing-recent'),
                title: 'Recent Wing chat',
                source: 'gui',
                clientName: 'wing',
                lastActive: 1700000000,
              ),
              null,
            ),
            bots: const [],
            now: DateTime.fromMillisecondsSinceEpoch(1700000060 * 1000),
            profileChoice: null,
            isDefault: false,
            onTap: () {},
          ),
        );
        expect(find.byType(WingMarkIcon), findsOneWidget);
        expect(find.byTooltip('Source: Wing'), findsOneWidget);
      },
    );

    for (final brightness in Brightness.values) {
      testWidgets(
        'ChatStatusDot omits status pip for draft source icons in ${brightness.name} theme',
        (tester) async {
          await pumpCue(
            tester,
            const ChatStatusDot(
              ChatListStatus.draft,
              source: 'gui',
              clientName: 'wing',
            ),
            brightness: brightness,
          );
          final mark = tester.widget<WingMarkIcon>(find.byType(WingMarkIcon));
          expect(mark.color, WingTokens.forBrightness(brightness).muted);
          expect(find.byType(PositionedDirectional), findsNothing);
          expect(find.bySemanticsLabel(RegExp(r'Draft\b')), findsOneWidget);

          await pumpCue(
            tester,
            const ChatStatusDot(ChatListStatus.draft),
            brightness: brightness,
          );
          final plainDot = tester.widget<Container>(find.byType(Container));
          final plainDecoration = plainDot.decoration! as BoxDecoration;
          expect(plainDecoration.color, Colors.transparent);
          expect(plainDecoration.border, isNotNull);
        },
      );
    }

    testWidgets(
      'preserves exact trimmed label for unknown sources without misclassifying',
      (tester) async {
        await pumpCue(tester, const SessionSourceCue(source: '  CustomRelay '));
        final icon = tester.widget<Icon>(find.byType(Icon));
        expect(icon.icon, Icons.devices_other_outlined);
        expect(find.byTooltip('Source: CustomRelay'), findsOneWidget);
        expect(find.bySemanticsLabel('Source: CustomRelay'), findsOneWidget);
        expect(find.byType(Text), findsNothing);
      },
    );

    for (final brightness in const [Brightness.dark]) {
      testWidgets(
        'uses Studio muted token by default in ${brightness.name} theme',
        (tester) async {
          await pumpCue(
            tester,
            const SessionSourceCue(source: 'cli'),
            brightness: brightness,
          );
          final icon = tester.widget<Icon>(find.byType(Icon));
          expect(icon.color, WingTokens.forBrightness(brightness).muted);
        },
      );
    }
  });

  group('SessionForkCue', () {
    for (final raw in [null, '', '   ']) {
      testWidgets('renders nothing for blank/null parentSessionId ($raw)', (
        tester,
      ) async {
        await pumpCue(tester, SessionForkCue(parentSessionId: raw));
        expect(find.byType(Icon), findsNothing);
        expect(find.byType(Tooltip), findsNothing);
        expect(find.byType(Text), findsNothing);
        expect(SessionForkCue.isVisible(raw), isFalse);
      });
    }

    for (final brightness in const [Brightness.dark]) {
      testWidgets(
        'renders muted icon-only fork cue in ${brightness.name} theme',
        (tester) async {
          await pumpCue(
            tester,
            const SessionForkCue(parentSessionId: 'parent-1'),
            brightness: brightness,
          );
          final icon = tester.widget<Icon>(find.byType(Icon));
          expect(icon.icon, WingIcons.fork);
          expect(icon.size, 14);
          expect(icon.color, WingTokens.forBrightness(brightness).muted);
          expect(find.byTooltip('Has parent chat'), findsOneWidget);
          expect(find.bySemanticsLabel('Has parent chat'), findsOneWidget);
          expect(find.byType(Text), findsNothing);
        },
      );
    }
  });

  group('ChatListEntry.parentSessionId', () {
    final scope = WorkspaceScope(
      connectionId: 'conn-id',
      connectionIdentity: 'conn',
      profileName: 'personal',
    );

    test('parses valid server parent_session_id and trims whitespace', () {
      final entry = ChatListEntry.fromWire(
        scope: scope,
        row: const {
          'id': 'child-1',
          'title': 'Forked chat',
          'source': 'mobile',
          'parent_session_id': '  parent-1  ',
        },
        status: ChatListStatus.idle,
      );
      expect(entry.parentSessionId, 'parent-1');
      final updated = entry.withRuntime(ChatListStatus.working, 'Live');
      expect(updated.parentSessionId, 'parent-1');
    });

    test('rejects null, empty, blank, non-string, and self-referential IDs', () {
      for (final raw in [null, '', '   ', 42, true, 'child-1', '  child-1  ']) {
        final entry = ChatListEntry.fromWire(
          scope: scope,
          row: {'id': 'child-1', 'parent_session_id': raw},
          status: ChatListStatus.idle,
        );
        expect(
          entry.parentSessionId,
          isNull,
          reason: 'Expected null parentSessionId for raw value $raw',
        );
      }
    });

    test('participates in equality and hashCode', () {
      final a = ChatListEntry(
        scope: scope,
        id: 'child-1',
        status: ChatListStatus.idle,
        parentSessionId: 'parent-1',
      );
      final b = ChatListEntry(
        scope: scope,
        id: 'child-1',
        status: ChatListStatus.idle,
        parentSessionId: 'parent-1',
      );
      final c = ChatListEntry(
        scope: scope,
        id: 'child-1',
        status: ChatListStatus.idle,
        parentSessionId: null,
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });
  });

  group('ChatListEntry.clientName', () {
    final scope = WorkspaceScope(
      connectionId: 'conn-id',
      connectionIdentity: 'conn',
      profileName: 'personal',
    );

    test('parses server client map and client_name for effectiveSessionOrigin', () {
      final fromMap = ChatListEntry.fromWire(
        scope: scope,
        row: const {
          'id': 'wing-1',
          'title': 'Wing chat',
          'source': 'gui',
          'client': {'name': '  wing  ', 'kind': 'mobile'},
        },
        status: ChatListStatus.idle,
      );
      expect(fromMap.clientName, 'wing');
      expect(
        effectiveSessionOrigin(fromMap.source, clientName: fromMap.clientName),
        'wing',
      );
      expect(fromMap.withRuntime(ChatListStatus.working, 'Live').clientName, 'wing');

      final fromFlat = ChatListEntry.fromWire(
        scope: scope,
        row: const {
          'id': 'wing-2',
          'title': 'Wing cached chat',
          'source': 'gui',
          'client_name': 'wing',
        },
        status: ChatListStatus.idle,
      );
      expect(fromFlat.clientName, 'wing');
      expect(
        effectiveSessionOrigin(
          fromFlat.source,
          clientName: fromFlat.clientName,
        ),
        'wing',
      );

      final plainGui = ChatListEntry.fromWire(
        scope: scope,
        row: const {'id': 'gui-1', 'title': 'Desktop chat', 'source': 'gui'},
        status: ChatListStatus.idle,
      );
      expect(plainGui.clientName, isNull);
      expect(
        effectiveSessionOrigin(
          plainGui.source,
          clientName: plainGui.clientName,
        ),
        'gui',
      );
    });

    test('participates in equality and hashCode', () {
      final a = ChatListEntry(
        scope: scope,
        id: 'wing-1',
        status: ChatListStatus.idle,
        source: 'gui',
        clientName: 'wing',
      );
      final b = ChatListEntry(
        scope: scope,
        id: 'wing-1',
        status: ChatListStatus.idle,
        source: 'gui',
        clientName: 'wing',
      );
      final c = ChatListEntry(
        scope: scope,
        id: 'wing-1',
        status: ChatListStatus.idle,
        source: 'gui',
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });
  });
}

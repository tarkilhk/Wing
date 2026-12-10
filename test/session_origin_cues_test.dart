import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/chat_list_status.dart';
import 'package:wing/core/models/chat_list_view.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/theme/wing_icons.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/session_origin_cues.dart';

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
      ('  WING  ', Icons.smartphone_outlined, 'Source: Mobile'),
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
      ('bot_room', Icons.groups_outlined, 'Source: Bot room'),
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

    for (final brightness in Brightness.values) {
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

    for (final brightness in Brightness.values) {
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
}

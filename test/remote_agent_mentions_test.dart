import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/composer_reference.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/queued_prompt_draft.dart';
import 'package:wing/core/models/remote_agent.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/bots_repository.dart';
import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/services/composer_draft_store.dart';
import 'package:wing/core/services/composer_reference_preparation.dart';
import 'package:wing/core/services/composer_reference_repository.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/group_observations.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/mention_suggestions.dart';
import 'package:wing/core/widgets/remote_agent_avatar.dart';
import 'package:wing/core/widgets/slash_command_suggestions.dart';

import 'composer_references_test.dart' show ReferenceHost;
import 'profile_workspace_controller_test.dart' show Host;
import 'support/bots_fixture.dart';
import 'support/profile_test_helpers.dart';

const _tinyPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aK7sAAAAASUVORK5CYII=';

class _RemoteMentionWorkspaceHost extends Host {
  final references = ReferenceHost();
  String a2aScope = 'host';
  List<Map<String, dynamic>> remoteAgentsPayload = [
    {
      'agent': 'qa-lab',
      'url': 'http://qa-lab:9000',
      'has_secret': true,
      'allowed_profiles': ['a', 'default'],
      'appearance': {'shape': 'hexagon', 'color': 'teal'},
      'card': {
        'name': 'QA Lab',
        'description': 'Cluster incident responder',
        'skills': ['triage'],
      },
    },
    {
      'agent': 'ops.bot',
      'url': 'http://ops-bot:9001',
      'has_secret': true,
      'allowed_profiles': ['a', 'default'],
      'appearance': {'shape': 'circle', 'color': 'amber'},
      'card': {'name': 'Ops Bot'},
    },
    {
      'agent': 'restricted-agent',
      'url': 'http://restricted:9002',
      'has_secret': true,
      'allowed_profiles': ['other-profile'],
      'appearance': {'shape': 'hexagon', 'color': 'rose'},
    },
  ];
  DashboardHttpException? a2aFailure;
  int a2aReads = 0;

  @override
  ProfileGateway gateway(WorkspaceScope scope) {
    final base = super.gateway(scope);
    return wrapDelegatingProfileGateway(
      scope: scope,
      base: base,
      gateways: gateways,
      get: (path, query) async {
        if (path == ComposerReferenceRepository.remoteAgentsConfigEndpoint) {
          a2aReads++;
          if (a2aFailure case final failure?) throw failure;
          return {
            'revision': 'rev-1',
            'scope': a2aScope,
            'profile': scope.profileName,
            'writable': a2aScope == 'host',
            'callback_base_url': 'https://gateway.example.org',
            'receiver': {'ready': true},
            'profiles': [
              {'profile': scope.profileName, 'wing_installed': true},
            ],
            'agents': remoteAgentsPayload,
          };
        }
        if (path == 'profiles' || path.startsWith('files')) {
          return references.read(path, query);
        }
        return base.read(path, query);
      },
      rpc: (method, params) async {
        final result = await base.call(method, params);
        if (method == 'session.create' || method == 'session.resume') {
          return {
            ...result,
            'info': {
              ...result['info'] as Map,
              'cwd': '/work',
              'terminal_backend': 'local',
            },
          };
        }
        if (method == 'session.context_breakdown') {
          return {
            'context_used': 0,
            'context_max': 32768,
            'context_percent': 0,
          };
        }
        return result;
      },
    );
  }
}

void main() {
  group('ComposerReference remote agent tokens & parsing', () {
    test('JSON round-trips remoteAgent and accepts remote_agent alias', () {
      const ref = ComposerReference(
        kind: ComposerReferenceKind.remoteAgent,
        token: '@ops.bot',
        target: 'ops.bot',
      );
      final encoded = ref.toJson();
      expect(encoded['kind'], 'remoteAgent');
      expect(encoded['token'], '@ops.bot');
      expect(encoded['target'], 'ops.bot');

      final decoded = ComposerReference.decode([encoded]);
      expect(decoded.single.kind, ComposerReferenceKind.remoteAgent);
      expect(decoded.single.token, '@ops.bot');
      expect(decoded.single.target, 'ops.bot');

      final aliasDecoded = ComposerReference.decode([
        {'kind': 'remote_agent', 'token': '@qa-lab', 'target': 'qa-lab'},
      ]);
      expect(aliasDecoded.single.kind, ComposerReferenceKind.remoteAgent);
      expect(aliasDecoded.single.target, 'qa-lab');
    });

    test(
      'dotted remote agent names parse cleanly without consuming sentence periods',
      () {
        expect(composerAgentToken('qa-lab'), '@qa-lab');
        expect(composerAgentToken('ops.bot'), '@ops.bot');
        expect(composerAgentToken('backup_1'), '@backup_1');
        expect(composerAgentToken('ops.v2.bot'), '@ops.v2.bot');

        expect(MentionQuery.at('@ops.b', 6)!.term, 'ops.b');
        expect(MentionQuery.at('@ops.bot', 8)!.term, 'ops.bot');
        expect(MentionQuery.at('@qa-lab', 7)!.term, 'qa-lab');
        expect(MentionQuery.at('@backup_1', 9)!.term, 'backup_1');
        // Sentence-ending period still terminates mention query cleanly.
        expect(MentionQuery.at('Ask @ops.bot.', 13), isNull);
        expect(MentionQuery.at('Use.@hermes.', 12), isNull);
        // Leading/double dots remain rejected.
        expect(MentionQuery.at('@.ops', 5), isNull);
        expect(MentionQuery.at('@ops..bot', 9), isNull);

        const opsRef = ComposerReference(
          kind: ComposerReferenceKind.remoteAgent,
          token: '@ops.bot',
          target: 'ops.bot',
        );
        const sreRef = ComposerReference(
          kind: ComposerReferenceKind.remoteAgent,
          token: '@qa-lab',
          target: 'qa-lab',
        );
        const text = 'Ask @ops.bot. Also ping (@qa-lab), then @backup_1!';
        final spans = composerReferenceSpans(
          text,
          selected: const [opsRef, sreRef],
          remoteAgentNames: const ['backup_1'],
        );
        expect(spans, hasLength(3));
        expect(spans[0].reference.kind, ComposerReferenceKind.remoteAgent);
        expect(spans[0].reference.token, '@ops.bot');
        expect(spans[0].reference.target, 'ops.bot');
        expect(text.substring(spans[0].start, spans[0].end), '@ops.bot');

        expect(spans[1].reference.kind, ComposerReferenceKind.remoteAgent);
        expect(spans[1].reference.token, '@qa-lab');
        expect(spans[1].reference.target, 'qa-lab');

        expect(spans[2].reference.kind, ComposerReferenceKind.remoteAgent);
        expect(spans[2].reference.token, '@backup_1');
        expect(spans[2].reference.target, 'backup_1');

        // Paths, plugins, email addresses, and inline code never false-match.
        for (final literal in [
          'user@ops.bot',
          '@ops.bot/path',
          '@ops.bot:plugin',
          '`@ops.bot`',
          '```\n@ops.bot\n```',
        ]) {
          expect(
            composerReferenceSpans(
              literal,
              selected: const [opsRef],
              remoteAgentNames: const ['ops.bot'],
            ),
            isEmpty,
            reason: literal,
          );
        }

        // retainComposerReferences keeps remoteAgent kind intact.
        final retained = retainComposerReferences(text, const [opsRef, sreRef]);
        expect(retained.map((r) => (r.kind, r.token, r.target)), [
          (ComposerReferenceKind.remoteAgent, '@ops.bot', 'ops.bot'),
          (ComposerReferenceKind.remoteAgent, '@qa-lab', 'qa-lab'),
        ]);
      },
    );

    testWidgets(
      'SkillComposerController highlights remoteAgent mentions including dotted and qualified tokens',
      (tester) async {
        const opsRef = ComposerReference(
          kind: ComposerReferenceKind.remoteAgent,
          token: '@ops.bot',
          target: 'ops.bot',
        );
        const qualifiedRef = ComposerReference(
          kind: ComposerReferenceKind.remoteAgent,
          token: '@`qa-lab (remote)`',
          target: 'qa-lab',
        );
        final controller = SkillComposerController(
          text: 'Ask @ops.bot. Then escalate to @`qa-lab (remote)`.',
        );
        addTearDown(controller.dispose);
        controller.observeReferences(const [opsRef, qualifiedRef]);

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.light),
            home: Scaffold(body: TextField(controller: controller)),
          ),
        );
        final context = tester.element(find.byType(EditableText));
        final spans = controller
            .buildTextSpan(context: context, withComposing: false)
            .children!
            .whereType<TextSpan>()
            .toList();

        for (final token in ['@ops.bot', '@`qa-lab (remote)`']) {
          final span = spans.singleWhere((s) => s.text == token);
          expect(span.style!.fontWeight, FontWeight.w700);
          expect(span.style!.color, Theme.of(context).colorScheme.primary);
        }
      },
    );
  });

  group('ComposerReferencePreparation remote agent completion & dispatch', () {
    test(
      'completes @qa-lab and dotted @ops.bot by agent ID and Agent Card name',
      () async {
        final host = ReferenceHost();
        final remoteAgents = [
          RemoteAgentConfig(
            agent: 'qa-lab',
            url: 'http://qa-lab:9000',
            hasSecret: true,
            allowedProfiles: const ['default'],
            appearance: const RemoteAgentAppearance(
              shape: 'hexagon',
              color: 'teal',
              avatarHash: 'hash-1',
            ),
            card: RemoteAgentCard(name: 'QA Lab'),
          ),
          RemoteAgentConfig(
            agent: 'ops.bot',
            url: 'http://ops-bot:9001',
            hasSecret: true,
            allowedProfiles: const ['default'],
            appearance: const RemoteAgentAppearance(
              shape: 'circle',
              color: 'amber',
            ),
          ),
        ];
        final avatarBytes = base64Decode(_tinyPngBase64);
        final preparation = ComposerReferencePreparation(
          ComposerReferenceRepository(
            read: host.read,
            call: (method, params) async => {},
            loadRemoteAgents: () async => remoteAgents,
            loadRemoteAvatar: (agent) async =>
                agent == 'qa-lab' ? avatarBytes : null,
          ),
        );

        // Search by remote agent ID prefix.
        final sre = await preparation.complete(
          MentionQuery.at('@qa-lab', 7)!,
          cwd: null,
          requireCurrent: () {},
        );
        final sreItem = sre.items.singleWhere(
          (i) => i.reference.kind == ComposerReferenceKind.remoteAgent,
        );
        expect(sreItem.reference.token, '@qa-lab');
        expect(sreItem.reference.target, 'qa-lab');
        expect(sreItem.label, 'QA Lab');
        expect(sreItem.detail, '@qa-lab · Remote agent');
        expect(sreItem.isRemoteAgent, isTrue);
        expect(sreItem.remoteAppearance, remoteAgents.first.appearance);
        expect(sreItem.remoteAvatarBytes, avatarBytes);

        // Search by dotted agent name.
        final dotted = await preparation.complete(
          MentionQuery.at('@ops.b', 6)!,
          cwd: null,
          requireCurrent: () {},
        );
        final opsItem = dotted.items.singleWhere(
          (i) => i.reference.kind == ComposerReferenceKind.remoteAgent,
        );
        expect(opsItem.reference.token, '@ops.bot');
        expect(opsItem.reference.target, 'ops.bot');
        expect(opsItem.label, 'ops.bot');
        expect(opsItem.detail, '@ops.bot · Remote agent');

        // Search by Agent Card display name.
        final byCard = await preparation.complete(
          MentionQuery.at('@lab', 4)!,
          cwd: null,
          requireCurrent: () {},
        );
        expect(
          byCard.items
              .where((i) => i.reference.kind == ComposerReferenceKind.remoteAgent)
              .map((i) => i.reference.target),
          ['qa-lab'],
        );
      },
    );

    test(
      'disambiguates local/remote name collisions without overwriting targets',
      () async {
        final host = ReferenceHost()..profiles = ['hermes', 'qa-lab'];
        final remoteAgents = [
          RemoteAgentConfig(
            agent: 'qa-lab',
            url: 'http://qa-lab:9000',
            hasSecret: true,
            allowedProfiles: const ['default'],
            card: RemoteAgentCard(name: 'QA Lab Remote'),
          ),
        ];
        final preparation = ComposerReferencePreparation(
          ComposerReferenceRepository(
            read: host.read,
            call: (method, params) async => {},
            loadRemoteAgents: () async => remoteAgents,
          ),
        );

        final completion = await preparation.complete(
          MentionQuery.at('@qa-lab', 7)!,
          cwd: null,
          requireCurrent: () {},
        );
        final localCandidate = completion.items.singleWhere(
          (i) =>
              i.reference.kind == ComposerReferenceKind.agent &&
              i.reference.target == 'qa-lab',
        );
        final remoteCandidate = completion.items.singleWhere(
          (i) =>
              i.reference.kind == ComposerReferenceKind.remoteAgent &&
              i.reference.target == 'qa-lab',
        );

        expect(localCandidate.reference.token, isNot(remoteCandidate.reference.token));
        expect(remoteCandidate.reference.token, '@`qa-lab (remote)`');
        expect(remoteCandidate.detail, '@`qa-lab (remote)` · Remote agent');
        expect(remoteCandidate.label, 'QA Lab Remote');

        // Selecting BOTH local and remote in the same prompt preserves both
        // distinct identities and emits both context blocks on dispatch.
        final text =
            'Compare ${localCandidate.reference.token} with ${remoteCandidate.reference.token}.';
        final wire = await preparation.prepare(
          text,
          selected: [localCandidate.reference, remoteCandidate.reference],
          cwd: null,
          contextLimit: null,
          requireCurrent: () {},
        );
        final prepared = PreparedComposerMessage.parse(wire)!;
        expect(prepared.message, text);
        expect(prepared.references, hasLength(2));
        expect(
          prepared.references.map((r) => (r.kind, r.token, r.target)),
          [
            (
              ComposerReferenceKind.agent,
              localCandidate.reference.token,
              'qa-lab',
            ),
            (
              ComposerReferenceKind.remoteAgent,
              '@`qa-lab (remote)`',
              'qa-lab',
            ),
          ],
        );
        expect(prepared.context, contains('canonical profile qa-lab'));
        expect(prepared.context, contains('Remote agent reference: qa-lab'));
        expect(prepared.context, contains('delegate_async(agent="qa-lab"'));
      },
    );

    test(
      'prepare pauses for correction when a referenced remote agent is removed or revoked',
      () async {
        final host = ReferenceHost();
        var allowed = <RemoteAgentConfig>[
          RemoteAgentConfig(
            agent: 'qa-lab',
            url: 'http://qa-lab:9000',
            hasSecret: true,
            allowedProfiles: const ['default'],
          ),
        ];
        final preparation = ComposerReferencePreparation(
          ComposerReferenceRepository(
            read: host.read,
            call: (method, params) async => {},
            loadRemoteAgents: () async => allowed,
          ),
        );
        const ref = ComposerReference(
          kind: ComposerReferenceKind.remoteAgent,
          token: '@qa-lab',
          target: 'qa-lab',
        );

        // Allowed initially -> prepares cleanly.
        final wire = await preparation.prepare(
          'Please ask @qa-lab to inspect node-1.',
          selected: const [ref],
          cwd: null,
          contextLimit: null,
          requireCurrent: () {},
        );
        final prepared = PreparedComposerMessage.parse(wire)!;
        expect(prepared.references.single.kind, ComposerReferenceKind.remoteAgent);
        expect(prepared.references.single.target, 'qa-lab');
        expect(prepared.context, contains('Remote agent reference: qa-lab'));
        expect(prepared.context, contains('delegate_async(agent="qa-lab"'));

        // Removed/revoked before dispatch -> throws FormatException to pause.
        allowed = const [];
        await expectLater(
          preparation.prepare(
            'Please ask @qa-lab to inspect node-1.',
            selected: const [ref],
            cwd: null,
            contextLimit: null,
            requireCurrent: () {},
          ),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('@qa-lab'),
            ),
          ),
        );
      },
    );

    test('quote-only follow-up prompt without @ bypasses reference preparation', () async {
      final host = ReferenceHost();
      var remoteLoads = 0;
      final preparation = ComposerReferencePreparation(
        ComposerReferenceRepository(
          read: host.read,
          call: (method, params) async => {},
          loadRemoteAgents: () async {
            remoteLoads++;
            return const [];
          },
        ),
      );
      const followUp = 'Yes, go ahead and restart pod-3 in staging.';
      final prepared = await preparation.prepare(
        followUp,
        selected: const [],
        cwd: null,
        contextLimit: null,
        requireCurrent: () {},
      );
      expect(prepared, followUp);
      expect(host.reads, isEmpty);
      expect(remoteLoads, 0);
    });
  });

  group('Workspace references, drafts, outbox & quote-only follow-ups', () {
    late _RemoteMentionWorkspaceHost host;
    late ProfileWorkspaceController controller;
    late AppPreferences preferences;
    late SharedPreferences rawPreferences;
    late ProfileChat chat;
    late BotsSession bots;
    late BotsFixture botFixture;
    late BotsRepository botRepository;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      rawPreferences = await SharedPreferences.getInstance();
      preferences = AppPreferences(rawPreferences);
      host = _RemoteMentionWorkspaceHost()..running = false;
      controller = ProfileWorkspaceController(
        connectionIdentity: 'remote-mentions',
        access: ConnectionAccess(
          connection: SavedConnection(
            id: 'host',
            label: 'Host',
            host: 'localhost',
            port: 1,
            apiKey: '',
          ),
          dashboardOAuth: null,
        ),
        preferences: rawPreferences,
        appPreferences: preferences,
        gatewayFactory: host.gateway,
      );
      await controller.initialize();
      chat = await controller.createChat(canDispatch: () => true);
      botFixture = BotsFixture();
      botFixture.profiles
        ..clear()
        ..addAll([
          BotsFixture.profile('hermes', 'Hermes'),
          BotsFixture.profile('butler', 'Butler'),
        ]);
      botRepository = BotsRepository(
        groupObservations: GroupObservations(
          WorkspaceScope(
            connectionId: chat.key.workspace.connectionId,
            connectionIdentity: chat.key.workspace.connectionIdentity,
            profileName: 'default',
          ),
        ),
        scope: WorkspaceScope(
          connectionId: chat.key.workspace.connectionId,
          connectionIdentity: chat.key.workspace.connectionIdentity,
          profileName: 'default',
        ),
        instance: 'Host',
        read: botFixture.read,
        command: botFixture.command,
      );
      bots = BotsSession((_) async => [botRepository]);
    });

    tearDown(() {
      bots.dispose();
      controller.dispose();
      preferences.dispose();
    });

    Future<void> until(bool Function() ready) async {
      for (var i = 0; i < 200 && !ready(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      expect(ready(), isTrue);
    }

    Map<String, dynamic> lastCall(String method) =>
        host.calls.lastWhere((c) => c.$2 == method).$3;

    test(
      'completeMention returns only profile-allowed remote agents and preserves remoteAppearance/avatarBytes alongside local bots',
      () async {
        final avatarBytes = base64Decode(_tinyPngBase64);
        final completion = await controller.completeMention(
          chat,
          MentionQuery.at('@', 1)!,
          bots: bots,
          canRead: () => true,
          remoteAvatarBytesForAgent: (agent) =>
              agent == 'qa-lab' ? avatarBytes : null,
        );

        final remoteItems = completion.items
            .where((i) => i.reference.kind == ComposerReferenceKind.remoteAgent)
            .toList();
        expect(remoteItems.map((i) => i.reference.target), ['ops.bot', 'qa-lab']);
        // Agent restricted to another profile is never offered.
        expect(
          remoteItems.any((i) => i.reference.target == 'restricted-agent'),
          isFalse,
        );
        final qaLab = remoteItems.singleWhere(
          (i) => i.reference.target == 'qa-lab',
        );
        expect(qaLab.label, 'QA Lab');
        expect(qaLab.detail, '@qa-lab · Remote agent');
        expect(qaLab.remoteAppearance?.color, 'teal');
        expect(qaLab.remoteAvatarBytes, avatarBytes);
        expect(qaLab.appearance, isNull);

        // Local bots remain present with their own BotRecord appearance.
        final localItems = completion.items
            .where((i) => i.reference.kind == ComposerReferenceKind.agent)
            .toList();
        expect(localItems, hasLength(2));
        expect(localItems.every((i) => i.appearance != null), isTrue);
      },
    );

    test(
      'draft and queue persistence preserve remoteAgent kind and never treat it as a filesystem path',
      () async {
        const remoteRef = ComposerReference(
          kind: ComposerReferenceKind.remoteAgent,
          token: '@ops.bot',
          target: 'ops.bot',
        );
        final store = ComposerDraftStore(
          rawPreferences,
          connectionIdentity: 'remote-mentions',
        );
        const followUp = RemoteFollowUpContext(
          agent: 'ops.bot',
          requestId: 'req-42',
          preview: 'Need cluster namespace confirmation',
        );
        await store.writeSnapshot(
          profileName: chat.key.workspace.profileName,
          sessionId: chat.key.sessionId,
          snapshot: ComposerDraftSnapshot(
            text: 'Check staging with @ops.bot.',
            references: const [remoteRef],
            attachments: const [],
            submissionUncertain: false,
            queuedPrompts: [
              QueuedPromptDraft(
                submissionId: 'sub-1',
                text: 'Follow up with @ops.bot.',
                references: const [remoteRef],
              ),
            ],
            remoteFollowUp: followUp,
          ),
        );

        final restored = await store.read(
          profileName: chat.key.workspace.profileName,
          sessionId: chat.key.sessionId,
        );
        expect(restored, isNotNull);
        expect(restored!.references.single.kind, ComposerReferenceKind.remoteAgent);
        expect(restored.references.single.target, 'ops.bot');
        expect(
          restored.queuedPrompts.single.references.single.kind,
          ComposerReferenceKind.remoteAgent,
        );
        expect(restored.remoteFollowUp, followUp);

        // Sending a remote-agent mention never reads files or calls context_breakdown.
        final contextCallsBefore = host.calls
            .where((c) => c.$2 == 'session.context_breakdown')
            .length;
        await controller.updateDraft(
          chat,
          'Ask @ops.bot. to check status',
          reference: remoteRef,
        );
        expect(
          chat.composer.observation.references.single.kind,
          ComposerReferenceKind.remoteAgent,
        );
        await controller.send(chat);
        final submitted = lastCall('prompt.submit');
        final prepared = PreparedComposerMessage.parse(submitted['text'])!;
        expect(prepared.message, 'Ask @ops.bot. to check status');
        expect(
          prepared.references.single.kind,
          ComposerReferenceKind.remoteAgent,
        );
        expect(prepared.references.single.target, 'ops.bot');
        expect(prepared.context, contains('Remote agent reference: ops.bot'));
        expect(prepared.context, contains('delegate_async(agent="ops.bot"'));
        expect(
          host.references.reads.where((r) => r.startsWith('files')),
          isEmpty,
        );
        expect(
          host.calls.where((c) => c.$2 == 'session.context_breakdown').length,
          contextCallsBefore,
        );
      },
    );

    test(
      'dispatch pauses queued prompt for correction when remote agent is revoked from profile',
      () async {
        const remoteRef = ComposerReference(
          kind: ComposerReferenceKind.remoteAgent,
          token: '@qa-lab',
          target: 'qa-lab',
        );
        host.event('a', 'message.start');
        await controller.updateDraft(
          chat,
          'Ask @qa-lab to check pod health',
          reference: remoteRef,
        );
        // Revoke `default` profile's access before queuing/dispatch.
        host.remoteAgentsPayload = [
          {
            'agent': 'qa-lab',
            'url': 'http://qa-lab:9000',
            'has_secret': true,
            'allowed_profiles': ['other-profile'],
          },
        ];

        await controller.queuePrompt(chat, chat.composer.observation.text);
        await until(
          () =>
              chat.composer.observation.paused &&
              !chat.composer.observation.draining,
        );

        expect(host.calls.where((c) => c.$2 == 'prompt.submit'), isEmpty);
        final failed = chat.composer.observation.queue.single;
        expect(failed.text, 'Ask @qa-lab to check pod health');
        expect(failed.references.single.kind, ComposerReferenceKind.remoteAgent);
        expect(failed.references.single.target, 'qa-lab');
        expect(chat.composer.observation.error, contains('@qa-lab'));
      },
    );

    test(
      'quote-only follow-up prompt without @ sends cleanly without querying remote agents',
      () async {
        host.a2aFailure = const DashboardHttpException(
          404,
          ComposerReferenceRepository.remoteAgentsConfigEndpoint,
        );
        await controller.updateDraft(
          chat,
          'Yes, proceed with restarting worker-2 in staging.',
        );
        await controller.send(chat);

        final submitted = lastCall('prompt.submit');
        expect(
          submitted['text'],
          'Yes, proceed with restarting worker-2 in staging.',
        );
        expect(host.a2aReads, 0);
      },
    );
  });

  group('MentionSuggestions widget rendering', () {
    for (final brightness in const [Brightness.light, Brightness.dark]) {
      for (final scale in const [1.0, 2.0]) {
        testWidgets(
          'renders RemoteAgentAvatar with persistent remote badge (${brightness.name} ${scale}x)',
          (tester) async {
            final composer = TextEditingController.fromValue(
              const TextEditingValue(
                text: '@',
                selection: TextSelection.collapsed(offset: 1),
              ),
            );
            final focus = FocusNode();
            addTearDown(() {
              composer.dispose();
              focus.dispose();
            });
            final avatarBytes = base64Decode(_tinyPngBase64);
            final candidates = [
              MentionCandidate(
                reference: const ComposerReference(
                  kind: ComposerReferenceKind.remoteAgent,
                  token: '@qa-lab',
                  target: 'qa-lab',
                ),
                label: 'QA Lab',
                detail: '@qa-lab · Remote agent',
                remoteAppearance: const RemoteAgentAppearance(
                  shape: 'hexagon',
                  color: 'teal',
                ),
                remoteAvatarBytes: avatarBytes,
              ),
              const MentionCandidate(
                reference: ComposerReference(
                  kind: ComposerReferenceKind.remoteAgent,
                  token: '@ops.bot',
                  target: 'ops.bot',
                ),
                label: 'ops.bot',
                detail: '@ops.bot · Remote agent',
                remoteAppearance: RemoteAgentAppearance(
                  shape: 'circle',
                  color: 'amber',
                ),
              ),
              const MentionCandidate(
                reference: ComposerReference(
                  kind: ComposerReferenceKind.agent,
                  token: '@hermes',
                  target: 'hermes',
                ),
                label: 'Hermes',
                detail: '@hermes',
              ),
            ];
            ComposerReference? selected;

            tester.view.physicalSize = Size(scale > 1 ? 320 : 390, 844);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);

            await tester.pumpWidget(
              MaterialApp(
                theme: wingTheme(brightness),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: child!,
                ),
                home: Scaffold(
                  body: Column(
                    children: [
                      MentionSuggestions(
                        composer: composer,
                        composerFocus: focus,
                        load: (query, directory, canRead) async =>
                            MentionCompletion(query: query, items: candidates),
                        select: (text, ref) async {
                          selected = ref;
                        },
                      ),
                      TextField(controller: composer, focusNode: focus),
                    ],
                  ),
                ),
              ),
            );

            await tester.pump(const Duration(milliseconds: 300));
            await tester.pumpAndSettle();

            final remoteAvatars = tester
                .widgetList<RemoteAgentAvatar>(find.byType(RemoteAgentAvatar))
                .toList();
            expect(remoteAvatars, hasLength(2));
            expect(remoteAvatars[0].name, 'qa-lab');
            expect(remoteAvatars[0].size, inInclusiveRange(28, 30));
            expect(remoteAvatars[0].imageBytes, avatarBytes);
            expect(remoteAvatars[1].name, 'ops.bot');
            expect(remoteAvatars[1].size, inInclusiveRange(28, 30));
            // Both remote agents show the persistent remote badge icon.
            expect(
              find.byKey(const ValueKey('remote-agent-avatar-badge')),
              findsNWidgets(2),
            );
            expect(find.byIcon(Icons.public), findsNWidgets(2));
            expect(find.text('@qa-lab · Remote agent'), findsOneWidget);
            expect(find.text('@ops.bot · Remote agent'), findsOneWidget);

            // Tapping the dotted remote agent inserts @ops.bot cleanly.
            await tester.ensureVisible(find.text('ops.bot'));
            await tester.pumpAndSettle();
            // Scroll to check the local bot row still uses the local bot icon.
            final listScrollable = find.descendant(
              of: find.byType(MentionSuggestions),
              matching: find.byType(Scrollable),
            );
            await tester.scrollUntilVisible(
              find.text('Hermes'),
              80,
              scrollable: listScrollable,
            );
            expect(find.byIcon(Icons.smart_toy_outlined), findsOneWidget);
            await tester.scrollUntilVisible(
              find.text('ops.bot'),
              -80,
              scrollable: listScrollable,
            );
            await tester.tap(find.text('ops.bot'));
            await tester.pumpAndSettle();
            expect(selected?.kind, ComposerReferenceKind.remoteAgent);
            expect(selected?.token, '@ops.bot');
            expect(selected?.target, 'ops.bot');
            expect(composer.text, '@ops.bot ');
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });
}

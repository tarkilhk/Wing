import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wing/core/models/remote_agent.dart';
import 'package:wing/core/models/transcript_timeline.dart';
import 'package:wing/core/services/attachment_image_preflight.dart';
import 'package:wing/core/services/bot_avatar_io.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/remote_agents_repository.dart';
import 'package:wing/core/services/remote_agents_session.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/profile_tool_activity.dart';
import 'package:wing/core/widgets/remote_agent_avatar.dart';
import 'package:wing/core/widgets/remote_delegations_panel.dart';
import 'package:wing/core/widgets/remote_report_card.dart';

// 1x1 transparent PNG bytes for custom avatar rendering tests.
class _FakeBotAvatarIo extends BotAvatarIo {
  _FakeBotAvatarIo(this._onPick);
  final Future<Uint8List?> Function() _onPick;

  @override
  Future<Uint8List?> pick({int maxBytes = 2000000}) => _onPick();
}

final Uint8List _testPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8/5+hHgAHggJ/PchI7wAAAABJRU5ErkJggg==',
);

typedef _RecordedCall = ({
  String method,
  String endpoint,
  Map<String, String> query,
  Map<String, dynamic>? body,
});

class _FakeRemoteAgentsTransport implements RemoteAgentsTransport {
  final List<_RecordedCall> calls = [];

  Future<Map<String, dynamic>> Function(
    String endpoint,
    Map<String, String> query,
  )?
  onGetJson;

  Future<Map<String, dynamic>> Function(
    String endpoint,
    Map<String, dynamic> body,
    Map<String, String> query,
  )?
  onPutJson;

  Future<Map<String, dynamic>> Function(
    String endpoint,
    Map<String, dynamic> body,
    Map<String, String> query,
  )?
  onPostJson;

  Future<Map<String, dynamic>> Function(
    String endpoint,
    Map<String, String> query,
  )?
  onDeleteJson;

  Future<Uint8List?> Function(String endpoint, Map<String, String> query)?
  onGetBytes;

  @override
  Future<Map<String, dynamic>> getJson(
    String endpoint, {
    Map<String, String> query = const {},
  }) async {
    calls.add((
      method: 'GET',
      endpoint: endpoint,
      query: Map<String, String>.from(query),
      body: null,
    ));
    return onGetJson!(endpoint, query);
  }

  @override
  Future<Map<String, dynamic>> putJson(
    String endpoint,
    Map<String, dynamic> body, {
    Map<String, String> query = const {},
  }) async {
    calls.add((
      method: 'PUT',
      endpoint: endpoint,
      query: Map<String, String>.from(query),
      body: Map<String, dynamic>.from(body),
    ));
    return onPutJson!(endpoint, body, query);
  }

  @override
  Future<Map<String, dynamic>> postJson(
    String endpoint,
    Map<String, dynamic> body, {
    Map<String, String> query = const {},
  }) async {
    calls.add((
      method: 'POST',
      endpoint: endpoint,
      query: Map<String, String>.from(query),
      body: Map<String, dynamic>.from(body),
    ));
    return onPostJson!(endpoint, body, query);
  }

  @override
  Future<Map<String, dynamic>> deleteJson(
    String endpoint, {
    Map<String, String> query = const {},
  }) async {
    calls.add((
      method: 'DELETE',
      endpoint: endpoint,
      query: Map<String, String>.from(query),
      body: null,
    ));
    return onDeleteJson!(endpoint, query);
  }

  @override
  Future<Uint8List?> getBytes(
    String endpoint, {
    Map<String, String> query = const {},
  }) async {
    calls.add((
      method: 'GET_BYTES',
      endpoint: endpoint,
      query: Map<String, String>.from(query),
      body: null,
    ));
    return onGetBytes?.call(endpoint, query);
  }
}

Map<String, dynamic> _configJson({
  String revision = 'rev-1',
  String? avatarHash,
  Map<String, dynamic>? card,
}) => {
  'revision': revision,
  'scope': 'host',
  'profile': 'default',
  'writable': true,
  'callback_base_url': 'https://gateway.example.org',
  'receiver': {'ready': true, 'error': null},
  'profiles': [
    {'profile': 'default', 'wing_installed': true},
    {'profile': 'ops-bot', 'wing_installed': true},
  ],
  'agents': [
    {
      'agent': 'researcher',
      'url': 'https://researcher.example.org',
      'has_secret': true,
      'allowed_profiles': ['default', 'ops-bot'],
      'appearance': {
        'shape': 'hexagon',
        'color': 'teal',
        'avatar_hash': ?avatarHash,
      },
      'card': ?card,
    },
  ],
};

Map<String, dynamic> _delegationRowJson({
  String id = 'req-1',
  String agent = 'researcher',
  String originProfile = 'ops-bot',
  String sessionId = 'sess-42',
  String deliveryStatus = 'accepted',
  String? reportOutcome,
  String? supersededBy,
  String taskPreview = 'Check cluster disk usage',
  String summaryPreview = '',
  String? question,
}) => {
  'id': id,
  'origin_profile': originProfile,
  'agent': agent,
  'session': sessionId,
  'delivery_status': deliveryStatus,
  'report_outcome': ?reportOutcome,
  'superseded_by': ?supersededBy,
  'created_at': 1800000000,
  'updated_at': 1800000060,
  'expires': 1800086400,
  'task_preview': taskPreview,
  'summary_preview': summaryPreview,
  'question': ?question,
};

RemoteReportEnvelope _sampleReport({
  String agent = 'researcher',
  String contextId = 'req-abc-123',
  RemoteReportOutcome outcome = RemoteReportOutcome.completed,
  String summary = 'Disk usage on **node-01** is 64%.\nNo action required.',
  List<String> evidence = const ['/dev/nvme0n1p2 64% used', 'inode usage 12%'],
  String? question,
}) => RemoteReportEnvelope(
  agent: agent,
  contextId: contextId,
  outcome: outcome,
  summary: summary,
  evidence: evidence,
  question: question,
  rawJson: '{"context_id":"$contextId"}',
);

Widget _harness({
  required Widget child,
  Brightness brightness = Brightness.dark,
  double width = 390,
  double textScale = 1.0,
  bool disableAnimations = false,
}) => MaterialApp(
  theme: wingTheme(brightness),
  home: MediaQuery(
    data: MediaQueryData(
      size: Size(width, 844),
      textScaler: TextScaler.linear(textScale),
      disableAnimations: disableAnimations,
    ),
    child: Scaffold(
      body: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: width,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: child,
          ),
        ),
      ),
    ),
  ),
);

void main() {
  group('RemoteAgentsRepository', () {
    test('fetchConfig parses snapshot, returns null on 404, throws on 500', () async {
      final transport = _FakeRemoteAgentsTransport();
      final repo = RemoteAgentsRepository(transport: transport);

      transport.onGetJson = (endpoint, query) async => _configJson();
      final snapshot = await repo.fetchConfig(profile: 'ops-bot');
      expect(snapshot, isNotNull);
      expect(snapshot!.revision, 'rev-1');
      expect(snapshot.agents.single.agent, 'researcher');
      expect(transport.calls.last.endpoint, 'plugins/wing/a2a/v1/config');
      expect(transport.calls.last.query, {'profile': 'ops-bot'});

      transport.onGetJson = (_, _) async =>
          throw const DashboardHttpException(404, 'plugins/wing/a2a/v1/config');
      expect(await repo.fetchConfig(), isNull);

      transport.onGetJson = (_, _) async =>
          throw const DashboardHttpException(500, 'plugins/wing/a2a/v1/config');
      await expectLater(repo.fetchConfig(), throwsA(isA<DashboardHttpException>()));
    });

    test('saveConfig routes PUT to default and testConnection parses Agent Card', () async {
      final transport = _FakeRemoteAgentsTransport();
      final repo = RemoteAgentsRepository(transport: transport);

      transport.onPutJson = (endpoint, body, query) async =>
          _configJson(revision: 'rev-2');
      final updated = await repo.saveConfig(
        revision: 'rev-1',
        callbackBaseUrl: 'https://gateway.example.org',
        agents: const [
          {
            'agent': 'researcher',
            'url': 'https://researcher.example.org',
            'allowed_profiles': ['default'],
          },
        ],
      );
      expect(updated.revision, 'rev-2');
      expect(transport.calls.last.method, 'PUT');
      expect(transport.calls.last.endpoint, 'plugins/wing/a2a/v1/config');
      expect(transport.calls.last.query, {'profile': 'default'});
      expect(transport.calls.last.body?['revision'], 'rev-1');

      transport.onPostJson = (endpoint, body, query) async => {
        'ok': true,
        'message': 'Connected. A2A push supported.',
        'card': {
          'name': 'Researcher',
          'description': 'Cluster triage peer',
          'skills': ['logs', 'metrics'],
          'checked_at': '2026-12-30T04:00:00Z',
        },
      };
      final testResult = await repo.testConnection(
        agent: 'researcher',
        url: 'https://researcher.example.org',
        token: 'secret-token-123456',
      );
      expect(testResult.ok, isTrue);
      expect(testResult.card?.name, 'Researcher');
      expect(testResult.card?.skills, ['logs', 'metrics']);
      expect(transport.calls.last.endpoint, 'plugins/wing/a2a/v1/agents/test');
      expect(transport.calls.last.query, {'profile': 'default'});
    });

    test('fetchRequests uses origin_profile query param and never reserved profile', () async {
      final transport = _FakeRemoteAgentsTransport();
      final repo = RemoteAgentsRepository(transport: transport);

      transport.onGetJson = (endpoint, query) async => {
        'scope': 'host',
        'profile': 'default',
        'requests': [
          _delegationRowJson(
            id: 'req-9',
            originProfile: 'ops-bot',
            sessionId: 'sess-7',
            agent: 'researcher',
            deliveryStatus: 'delivered',
            reportOutcome: 'needs_input',
            question: 'Should I drain node-02?',
          ),
        ],
      };

      final rows = await repo.fetchRequests(
        originProfile: 'ops-bot',
        sessionId: 'sess-7',
        agent: 'researcher',
        activeOnly: true,
        limit: 25,
      );

      expect(rows, hasLength(1));
      expect(rows.single.needsInput, isTrue);
      final call = transport.calls.single;
      expect(call.endpoint, 'plugins/wing/a2a/v1/requests');
      expect(call.query.containsKey('profile'), isFalse);
      expect(call.query, {
        'origin_profile': 'ops-bot',
        'session_id': 'sess-7',
        'agent': 'researcher',
        'active_only': 'true',
        'limit': '25',
      });
    });

    test('fetchAvatar, uploadAvatar, and deleteAvatar follow A2A v1 wire contract', () async {
      final transport = _FakeRemoteAgentsTransport();
      final repo = RemoteAgentsRepository(transport: transport);

      transport.onGetBytes = (endpoint, query) async => _testPngBytes;
      expect(await repo.fetchAvatar('researcher'), _testPngBytes);
      expect(
        transport.calls.last.endpoint,
        'plugins/wing/a2a/v1/agents/researcher/avatar',
      );

      transport.onGetBytes = (_, _) async =>
          throw const DashboardHttpException(404, 'avatar');
      expect(await repo.fetchAvatar('researcher'), isNull);

      transport.onPutJson = (endpoint, body, query) async => {
        'avatar_hash': 'hash-123',
        'revision': 'rev-3',
      };
      final uploaded = await repo.uploadAvatar(
        'researcher',
        contentType: 'image/png',
        bytes: _testPngBytes,
        revision: 'rev-2',
      );
      expect(uploaded.avatarHash, 'hash-123');
      expect(uploaded.revision, 'rev-3');
      expect(transport.calls.last.body, {
        'content_type': 'image/png',
        'data_base64': base64Encode(_testPngBytes),
        'revision': 'rev-2',
      });
      expect(transport.calls.last.query, {'profile': 'default'});

      transport.onDeleteJson = (endpoint, query) async => {'revision': 'rev-4'};
      expect(await repo.deleteAvatar('researcher', revision: 'rev-3'), 'rev-4');
      expect(transport.calls.last.method, 'DELETE');
      expect(transport.calls.last.query, {
        'profile': 'default',
        'revision': 'rev-3',
      });
    });
  });

  group('RemoteAgentsSession', () {
    test('refreshConfig handles loading, avatar hydration, and 404 pluginUnavailable', () async {
      final transport = _FakeRemoteAgentsTransport();
      final configGate = Completer<Map<String, dynamic>>();
      transport.onGetJson = (endpoint, query) => configGate.future;
      transport.onGetBytes = (endpoint, query) async => _testPngBytes;

      final session = RemoteAgentsSession(
        repository: RemoteAgentsRepository(transport: transport),
      );
      addTearDown(session.dispose);

      final pending = session.refreshConfig();
      expect(session.loadingConfig, isTrue);

      configGate.complete(_configJson(avatarHash: 'a' * 64));
      await pending;
      await Future<void>.delayed(Duration.zero);

      expect(session.loadingConfig, isFalse);
      expect(session.pluginUnavailable, isFalse);
      expect(session.config?.agents.single.agent, 'researcher');
      expect(session.avatarFor('researcher'), _testPngBytes);

      transport.onGetJson = (_, _) async =>
          throw const DashboardHttpException(404, 'plugins/wing/a2a/v1/config');
      await session.refreshConfig();
      expect(session.pluginUnavailable, isTrue);
      expect(session.config, isNull);
      expect(session.configError, isNull);
      expect(session.avatars, isEmpty);
    });

    test('quiet polling stops on error, preserves last rows, and recovers on explicit refresh', () async {
      final transport = _FakeRemoteAgentsTransport();
      var pollCount = 0;
      var failNext = false;

      transport.onGetJson = (endpoint, query) async {
        pollCount++;
        if (failNext) {
          throw const DashboardHttpException(503, 'plugins/wing/a2a/v1/requests');
        }
        return {
          'requests': [
            _delegationRowJson(
              id: 'req-$pollCount',
              deliveryStatus: 'accepted',
            ),
          ],
        };
      };

      final session = RemoteAgentsSession(
        repository: RemoteAgentsRepository(transport: transport),
      );
      addTearDown(session.dispose);

      var sawLoadingDuringQuietPoll = false;
      session.addListener(() {
        if (session.loadingDelegations) sawLoadingDuringQuietPoll = true;
      });

      session.startPolling(
        interval: const Duration(milliseconds: 30),
        originProfile: 'ops-bot',
        activeOnly: true,
      );

      // First quiet poll fires asynchronously.
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(pollCount, 1);
      expect(sawLoadingDuringQuietPoll, isFalse);
      expect(session.delegations.single.id, 'req-1');
      expect(session.delegationsError, isNull);

      // Next scheduled poll fails: must preserve req-1 and stop polling.
      failNext = true;
      await Future<void>.delayed(const Duration(milliseconds: 45));
      final countAtFailure = pollCount;
      expect(countAtFailure, greaterThanOrEqualTo(2));
      expect(session.delegations.single.id, 'req-1');
      expect(session.delegationsError, isNotNull);

      // Wait multiple intervals to confirm polling stopped on error.
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(pollCount, countAtFailure);

      // Explicit refresh recovers, clears error, and resumes polling.
      failNext = false;
      await session.refreshDelegations(explicit: true);
      expect(session.delegationsError, isNull);
      expect(session.delegations.single.id, 'req-${countAtFailure + 1}');

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(pollCount, greaterThan(countAtFailure + 1));

      session.stopPolling();
      final countAfterStop = pollCount;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(pollCount, countAfterStop);
    });

    test('generation counters discard stale responses and ignore completions after dispose', () async {
      final transport = _FakeRemoteAgentsTransport();
      final first = Completer<Map<String, dynamic>>();
      final second = Completer<Map<String, dynamic>>();
      var callIndex = 0;

      transport.onGetJson = (_, _) {
        callIndex++;
        return callIndex == 1 ? first.future : second.future;
      };

      final session = RemoteAgentsSession(
        repository: RemoteAgentsRepository(transport: transport),
      );

      final firstFuture = session.refreshDelegations();
      final secondFuture = session.refreshDelegations();

      second.complete({
        'requests': [_delegationRowJson(id: 'req-newer')],
      });
      await secondFuture;
      expect(session.delegations.single.id, 'req-newer');

      // Completing the older request later must NOT overwrite newer data.
      first.complete({
        'requests': [_delegationRowJson(id: 'req-stale')],
      });
      await firstFuture;
      expect(session.delegations.single.id, 'req-newer');

      // Disposing during an in-flight call must not throw or notify.
      final third = Completer<Map<String, dynamic>>();
      transport.onGetJson = (_, _) => third.future;
      var disposed = false;
      var notificationsAfterDispose = 0;
      session.addListener(() {
        if (disposed) notificationsAfterDispose++;
      });
      final thirdFuture = session.refreshDelegations();
      disposed = true;
      session.dispose();
      third.complete({
        'requests': [_delegationRowJson(id: 'req-after-dispose')],
      });
      await thirdFuture;
      expect(notificationsAfterDispose, 0);
      expect(session.delegations.single.id, 'req-newer');
    });

    test('saveConfig, uploadAvatar, and deleteAvatar send CAS revision, refresh config, and surface saveError', () async {
      final transport = _FakeRemoteAgentsTransport();
      var serverRevision = 'rev-1';
      String? serverAvatarHash;
      var configGetCount = 0;

      transport.onGetJson = (_, _) async {
        configGetCount++;
        return _configJson(
          revision: serverRevision,
          avatarHash: serverAvatarHash,
        );
      };
      transport.onPutJson = (endpoint, body, query) async {
        if (endpoint.endsWith('/avatar')) {
          expect(body['revision'], serverRevision);
          serverRevision = 'rev-3';
          serverAvatarHash = 'h' * 64;
          return {'avatar_hash': serverAvatarHash!, 'revision': serverRevision};
        }
        serverRevision = 'rev-2';
        return _configJson(revision: serverRevision);
      };
      transport.onDeleteJson = (endpoint, query) async {
        expect(query['revision'], serverRevision);
        serverRevision = 'rev-4';
        serverAvatarHash = null;
        return {'revision': serverRevision};
      };

      final session = RemoteAgentsSession(
        repository: RemoteAgentsRepository(transport: transport),
      );
      addTearDown(session.dispose);

      await session.refreshConfig();
      expect(configGetCount, 1);

      final saved = await session.saveConfig(
        revision: 'rev-1',
        callbackBaseUrl: 'https://gateway.example.org',
        agents: const [],
      );
      expect(saved?.revision, 'rev-2');
      expect(session.saving, isFalse);
      expect(session.saveError, isNull);

      final uploaded = await session.uploadAvatar(
        'researcher',
        contentType: 'image/png',
        bytes: _testPngBytes,
      );
      expect(uploaded?.revision, 'rev-3');
      expect(session.avatarFor('researcher'), _testPngBytes);
      expect(session.config?.revision, 'rev-3');
      expect(session.config?.agents.single.appearance.avatarHash, 'h' * 64);
      expect(configGetCount, 2);

      final deletedRev = await session.deleteAvatar('researcher');
      expect(deletedRev, 'rev-4');
      expect(session.avatarFor('researcher'), isNull);
      expect(session.config?.revision, 'rev-4');
      expect(session.config?.agents.single.appearance.avatarHash, isNull);
      expect(configGetCount, 3);

      // Conflict failure surfaces server message cleanly without throwing.
      transport.onPutJson = (_, _, _) async => throw const DashboardHttpException(
        409,
        'plugins/wing/a2a/v1/config',
        responseDetail: 'Settings changed. Reload before saving.',
      );
      final failed = await session.saveConfig(
        revision: 'stale',
        callbackBaseUrl: 'https://gateway.example.org',
        agents: const [],
      );
      expect(failed, isNull);
      expect(session.saving, isFalse);
      expect(session.saveError, 'Settings changed. Reload before saving.');
    });

    test('refreshDelegations(agent: ...) updates delegationsForAgent without clobbering other agents in delegations', () async {
      final transport = _FakeRemoteAgentsTransport();
      transport.onGetJson = (endpoint, query) async {
        if (query['agent'] == 'researcher') {
          return {
            'requests': [
              _delegationRowJson(id: 'req-pi-1', agent: 'researcher'),
              _delegationRowJson(id: 'req-pi-2', agent: 'researcher'),
            ],
          };
        }
        return {
          'requests': [
            _delegationRowJson(id: 'req-pi-1', agent: 'researcher'),
            _delegationRowJson(id: 'req-build-1', agent: 'build-bot'),
          ],
        };
      };

      final session = RemoteAgentsSession(
        repository: RemoteAgentsRepository(transport: transport),
      );
      addTearDown(session.dispose);

      // Load unfiltered host delegations for the roster.
      await session.refreshDelegations(explicit: true);
      expect(session.delegations.map((r) => r.id), ['req-pi-1', 'req-build-1']);
      expect(session.delegationsForAgent('build-bot').map((r) => r.id), [
        'req-build-1',
      ]);

      // Agent-scoped refresh must not wipe build-bot from shared delegations.
      await session.refreshDelegations(agent: 'researcher', explicit: true);
      expect(session.delegationsForAgent('researcher').map((r) => r.id), [
        'req-pi-1',
        'req-pi-2',
      ]);
      expect(session.delegations.map((r) => r.id), ['req-pi-1', 'req-build-1']);
      expect(session.delegationsForAgent('build-bot').map((r) => r.id), [
        'req-build-1',
      ]);
    });

    test('pickAvatar and prepareAvatar crop oversized photos to <= 256 px and <= 45 KB', () async {
      final rng = math.Random(42);
      final large = img.Image(width: 640, height: 480);
      for (var y = 0; y < large.height; y++) {
        for (var x = 0; x < large.width; x++) {
          large.setPixelRgb(x, y, rng.nextInt(256), rng.nextInt(256), rng.nextInt(256));
        }
      }
      final largePng = Uint8List.fromList(img.encodePng(large));
      expect(largePng.length, greaterThan(RemoteAgentsSession.maxAvatarBytes));

      Uint8List? nextPick = largePng;
      final session = RemoteAgentsSession(
        repository: RemoteAgentsRepository(
          transport: _FakeRemoteAgentsTransport(),
        ),
        avatarIo: _FakeBotAvatarIo(() async => nextPick),
      );
      addTearDown(session.dispose);

      final picked = await session.pickAvatar();
      expect(picked, isNotNull);
      expect(picked!.bytes.length, lessThanOrEqualTo(RemoteAgentsSession.maxAvatarBytes));
      expect(picked.contentType, anyOf('image/png', 'image/jpeg'));
      final inspected = inspectAttachmentImage(picked.bytes);
      expect(inspected.width, lessThanOrEqualTo(256));
      expect(inspected.height, lessThanOrEqualTo(256));

      // Cancelled picker returns null cleanly.
      nextPick = null;
      expect(await session.pickAvatar(), isNull);
    });
  });

  group('RemoteAgentAvatar', () {
    testWidgets('renders initials tile and persistent remote badge across sizes and themes', (tester) async {
      for (final brightness in [Brightness.dark, Brightness.light]) {
        for (final size in [30.0, 34.0, 38.0, 56.0]) {
          await tester.pumpWidget(
            _harness(
              brightness: brightness,
              child: RemoteAgentAvatar(
                name: 'research-bot',
                appearance: const RemoteAgentAppearance(
                  shape: 'hexagon',
                  color: 'teal',
                ),
                size: size,
              ),
            ),
          );
          expect(find.text('RB'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('remote-agent-avatar-badge')),
            findsOneWidget,
          );
          expect(find.byIcon(Icons.public), findsOneWidget);
          expect(
            find.bySemanticsLabel('research-bot, Remote agent'),
            findsOneWidget,
          );
        }
      }
    });

    testWidgets('renders custom image bytes while preserving persistent remote badge', (tester) async {
      await tester.pumpWidget(
        _harness(
          child: RemoteAgentAvatar(
            name: 'ops.bot',
            imageBytes: _testPngBytes,
            size: 56,
          ),
        ),
      );
      expect(find.byType(Image), findsOneWidget);
      expect(
        find.byKey(const ValueKey('remote-agent-avatar-badge')),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.public), findsOneWidget);
      expect(find.bySemanticsLabel('ops.bot, Remote agent'), findsOneWidget);
    });

    testWidgets('renders separator-only names without throwing Bad state: No element', (tester) async {
      for (final name in ['-', '___', '...', '-_. ']) {
        expect(RemoteAgentAvatar.initialsFor(name), 'RA');
        await tester.pumpWidget(
          _harness(
            child: RemoteAgentAvatar(name: name, size: 38),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.text('RA'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('remote-agent-avatar-badge')),
          findsOneWidget,
        );
      }
    });
  });

  group('RemoteReportCard', () {
    testWidgets('Completed report collapses by default, expands on tap, and matches floating-avatar geometry', (tester) async {
      var followUpCount = 0;
      var copyCount = 0;
      var openAgentCount = 0;
      final report = _sampleReport(
        outcome: RemoteReportOutcome.completed,
        summary: 'All pods healthy on **cluster-a**.',
        evidence: const ['kubectl get pods: 14/14 Running'],
      );

      await tester.pumpWidget(
        _harness(
          brightness: Brightness.dark,
          child: RemoteReportCard(
            report: report,
            timestamp: DateTime(2026, 12, 30, 14, 5),
            appearance: const RemoteAgentAppearance(color: 'teal'),
            onFollowUp: () => followUpCount++,
            onCopy: () => copyCount++,
            onOpenAgent: () => openAgentCount++,
          ),
        ),
      );

      // Collapsed Completed state: header + footer only, no summary/evidence/Request ID.
      expect(find.text('researcher'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('Report'), findsOneWidget);
      expect(find.textContaining('All pods healthy'), findsNothing);
      expect(find.text('Evidence'), findsNothing);
      expect(find.textContaining('Request ID:'), findsNothing);

      // Floating avatar geometry matches BotConversationScope (54x54, start: 13, top: -22).
      final avatarFrame = find.byKey(
        ValueKey(('remote-report-avatar-frame', report.contextId)),
      );
      final bubble = find.byKey(
        ValueKey(('remote-report-bubble', report.contextId)),
      );
      final avatarRect = tester.getRect(avatarFrame);
      final bubbleRect = tester.getRect(bubble);
      expect(avatarRect.width, 54.0);
      expect(avatarRect.height, 54.0);
      expect(avatarRect.left - bubbleRect.left, closeTo(13.0, 0.5));
      expect(avatarRect.top - bubbleRect.top, closeTo(-22.0, 0.5));

      // Tapping floating avatar invokes onOpenAgent.
      await tester.tap(
        find.byKey(ValueKey(('remote-report-avatar-tap', report.contextId))),
      );
      await tester.pump();
      expect(openAgentCount, 1);

      // Footer Reply and Copy actions are icon-only 48dp targets with tooltips.
      final replyFinder = find.byKey(
        ValueKey(('remote-report-reply', report.contextId)),
      );
      final copyFinder = find.byKey(
        ValueKey(('remote-report-copy', report.contextId)),
      );
      expect(find.text('Reply'), findsNothing);
      expect(find.text('Copy'), findsNothing);
      expect(tester.getSize(replyFinder).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(replyFinder).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(copyFinder).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(copyFinder).height, greaterThanOrEqualTo(48));
      expect(find.byTooltip('Follow up with researcher'), findsOneWidget);
      expect(find.byTooltip('Copy report'), findsOneWidget);

      await tester.tap(replyFinder);
      await tester.tap(copyFinder);
      await tester.pump();
      expect(followUpCount, 1);
      expect(copyCount, 1);

      // Tap header to expand.
      await tester.tap(
        find.byKey(ValueKey(('remote-report-header', report.contextId))),
      );
      await tester.pumpAndSettle();

      expect(find.text('Hide'), findsOneWidget);
      expect(find.text('Evidence'), findsOneWidget);
      expect(find.text('kubectl get pods: 14/14 Running'), findsOneWidget);
      expect(find.text('Request ID: req-abc-123'), findsOneWidget);

      // Tap header again to collapse.
      await tester.tap(
        find.byKey(ValueKey(('remote-report-header', report.contextId))),
      );
      await tester.pumpAndSettle();
      expect(find.text('Report'), findsOneWidget);
      expect(find.text('Evidence'), findsNothing);
    });

    testWidgets('Needs input and Failed show compact inline preview collapsed and full details expanded', (tester) async {
      final needsInputReport = _sampleReport(
        contextId: 'req-input-1',
        outcome: RemoteReportOutcome.needsInput,
        summary: 'Prepared rollback plan for deployment **web-api**.',
        question: 'Approve rolling back web-api to v2.4.1?',
        evidence: const ['error rate jumped to 8.4%'],
      );

      await tester.pumpWidget(
        _harness(
          brightness: Brightness.light,
          child: RemoteReportCard(
            report: needsInputReport,
            timestamp: DateTime(2026, 12, 30, 14, 10),
            onFollowUp: () {},
          ),
        ),
      );

      expect(find.text('Needs input'), findsOneWidget);
      expect(
        find.byKey(const ValueKey(('remote-report-preview', 'req-input-1'))),
        findsOneWidget,
      );
      expect(
        find.text('Approve rolling back web-api to v2.4.1?'),
        findsOneWidget,
      );
      expect(find.text('Question from researcher'), findsNothing);

      // Expand reveals Question callout + summary + Evidence + Request ID.
      await tester.tap(
        find.byKey(const ValueKey(('remote-report-header', 'req-input-1'))),
      );
      await tester.pumpAndSettle();

      expect(find.text('Question from researcher'), findsOneWidget);
      expect(
        find.text('Approve rolling back web-api to v2.4.1?'),
        findsOneWidget,
      );
      expect(find.text('Evidence'), findsOneWidget);
      expect(find.text('Request ID: req-input-1'), findsOneWidget);

      // Failed report shows inline preview when collapsed and Details section when expanded.
      final failedReport = _sampleReport(
        contextId: 'req-fail-2',
        outcome: RemoteReportOutcome.failed,
        summary: 'Remote agent reported task failure without an error message.',
        evidence: const [
          'A2A state: TASK_STATE_FAILED',
          'Received via: push callback',
          'Remote task ID: peer-task-42',
        ],
      );

      await tester.pumpWidget(
        _harness(
          brightness: Brightness.dark,
          child: RemoteReportCard(
            report: failedReport,
            onFollowUp: () {},
          ),
        ),
      );

      expect(find.text('Failed'), findsOneWidget);
      expect(
        find.byKey(const ValueKey(('remote-report-preview', 'req-fail-2'))),
        findsOneWidget,
      );
      expect(
        find.text('Remote agent reported task failure without an error message.'),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey(('remote-report-header', 'req-fail-2'))),
      );
      await tester.pumpAndSettle();

      expect(find.text('Details'), findsOneWidget);
      expect(find.text('Evidence'), findsNothing);
      expect(find.text('A2A state: TASK_STATE_FAILED'), findsOneWidget);
      expect(find.text('Received via: push callback'), findsOneWidget);
      expect(find.text('Remote task ID: peer-task-42'), findsOneWidget);
      expect(failedReport.copyText, contains('\n\nDetails:\n- A2A state: TASK_STATE_FAILED'));

      // Uncertain sent card with error_detail stays 'Outcome unknown' (never 'Rejected').
      const uncertainSent = RemoteDelegationSentEnvelope(
        agent: 'researcher',
        task: 'Check backups',
        requestId: 'req-uncertain-detail',
        initialStatus: 'uncertain',
        errorMessage: 'Timed out waiting for remote agent after 300s (ReadTimeout).',
      );
      await tester.pumpWidget(
        _harness(
          brightness: Brightness.dark,
          child: const RemoteDelegationSentCard(sent: uncertainSent),
        ),
      );
      expect(find.text('Outcome unknown'), findsOneWidget);
      expect(find.text('Rejected'), findsNothing);
      expect(
        find.text('Timed out waiting for remote agent after 300s (ReadTimeout).'),
        findsOneWidget,
      );
    });

    testWidgets('RemoteDelegationsPanel surfaces failure reason, error, and last status', (tester) async {
      final transport = _FakeRemoteAgentsTransport()
        ..onGetJson = (endpoint, query) async {
          if (endpoint.endsWith('/requests')) {
            return {
              'requests': [
                {
                  'id': 'req-panel-fail',
                  'origin_profile': 'default',
                  'agent': 'pi-sre',
                  'session_id': 'sess-1',
                  'delivery_status': 'delivered',
                  'report_outcome': 'failed',
                  'created_at': 1798620000,
                  'updated_at': 1798620060,
                  'expires': 1798706400,
                  'task_preview': 'Inspect cluster alerts',
                  'summary_preview': 'Remote agent returned HTTP 502: bad gateway',
                  'status_text': 'Checking node-2 logs',
                  'poll_error': 'GetTask returned HTTP 502',
                },
              ],
            };
          }
          return _configJson();
        };
      final repo = RemoteAgentsRepository(transport: transport);
      final session = RemoteAgentsSession(repository: repo);
      addTearDown(session.dispose);
      await session.refreshDelegations(explicit: true);

      for (final brightness in [Brightness.dark, Brightness.light]) {
        for (final (width, scale) in [(390.0, 1.0), (320.0, 2.0)]) {
          await tester.pumpWidget(
            _harness(
              brightness: brightness,
              width: width,
              textScale: scale,
              child: RemoteDelegationsPanel(session: session),
            ),
          );
          expect(tester.takeException(), isNull);
          expect(
            find.text('Remote agent returned HTTP 502: bad gateway'),
            findsOneWidget,
          );
        }
      }

      // Expanding reveals Task, Failure, Error, and Last status sections.
      await tester.tap(find.text('pi-sre'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Failure'), findsOneWidget);
      expect(find.text('Error'), findsOneWidget);
      expect(find.text('GetTask returned HTTP 502'), findsOneWidget);
      expect(find.text('Last status'), findsOneWidget);
      expect(find.text('Checking node-2 logs'), findsOneWidget);
    });

    testWidgets('renders without overflow in light & dark themes at 100% and 200% text scale', (tester) async {
      final reports = [
        _sampleReport(
          contextId: 'req-scale-1',
          outcome: RemoteReportOutcome.completed,
        ),
        _sampleReport(
          agent: 'storage-ops-peer',
          contextId: 'req-scale-2',
          outcome: RemoteReportOutcome.needsInput,
          question: 'Confirm pruning snapshots older than 14 days on pool-main?',
        ),
      ];

      for (final brightness in [Brightness.dark, Brightness.light]) {
        for (final (width, scale) in [(390.0, 1.0), (320.0, 2.0)]) {
          await tester.pumpWidget(
            _harness(
              brightness: brightness,
              width: width,
              textScale: scale,
              child: RemoteReportBatchView(
                reports: reports,
                timestamp: DateTime(2026, 12, 30, 14, 15),
                initiallyExpanded: true,
                onFollowUp: (_) {},
                onCopy: (_) {},
                onOpenAgent: (_) {},
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(find.text('Question from storage-ops-peer'), findsOneWidget);
          expect(find.text('Request ID: req-scale-1'), findsOneWidget);
          expect(find.text('Request ID: req-scale-2'), findsOneWidget);
        }
      }
    });

    testWidgets('respects reduced motion (disableAnimations: true) for immediate expand/collapse', (tester) async {
      final report = _sampleReport(
        contextId: 'req-rm-1',
        outcome: RemoteReportOutcome.completed,
      );

      await tester.pumpWidget(
        _harness(
          disableAnimations: true,
          child: RemoteReportCard(report: report),
        ),
      );

      expect(find.text('Request ID: req-rm-1'), findsNothing);

      // Single pump (no pumpAndSettle) completes expand immediately under reduced motion.
      await tester.tap(
        find.byKey(const ValueKey(('remote-report-header', 'req-rm-1'))),
      );
      await tester.pump();

      expect(find.text('Hide'), findsOneWidget);
      expect(find.text('Request ID: req-rm-1'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey(('remote-report-header', 'req-rm-1'))),
      );
      await tester.pump();

      expect(find.text('Report'), findsOneWidget);
      expect(find.text('Request ID: req-rm-1'), findsNothing);
    });

    testWidgets(
      'Rejected and failed RemoteDelegationSentCard preserve tool timestamp and expand full failure details',
      (tester) async {
        final rejectedTime = DateTime(2027, 1, 1, 1, 5);
        final rows = <Map<String, dynamic>>[
          {
            'id': 1,
            'role': 'user',
            'content': 'Follow up with pi-sre',
            'timestamp': rejectedTime.millisecondsSinceEpoch / 1000 - 10,
          },
          {
            'id': 2,
            'role': 'tool',
            'tool_call_id': 'call-rej-ts',
            'tool_name': 'delegate_async',
            'args': jsonEncode({
              'agent': 'pi-sre',
              'task': 'Confirm the new limit is active on Grafana.',
              'follow_up_to': 'req-prev-99',
            }),
            'content': jsonEncode({
              'error':
                  "Cannot follow up on request req-prev-99 yet because its status is 'accepted' (wait for delivery, or start a new request).",
            }),
            'timestamp': rejectedTime.millisecondsSinceEpoch / 1000,
          },
          {
            'id': 3,
            'role': 'assistant',
            'content': 'Sending a new request instead.',
            'timestamp': rejectedTime.millisecondsSinceEpoch / 1000 + 5,
          },
        ];
        final timeline = TranscriptTimeline.project(
          rows,
          presentationId: (row) => row['id']!,
        );
        final section = timeline.sections.firstWhere(
          (s) => s.toolCount > 0,
        );

        for (final brightness in [Brightness.dark, Brightness.light]) {
          for (final (width, scale) in [(390.0, 1.0), (320.0, 2.0)]) {
            await tester.pumpWidget(
              _harness(
                brightness: brightness,
                width: width,
                textScale: scale,
                child: ProfileToolActivitySection(
                  key: ValueKey((brightness, width, scale)),
                  section: section,
                  expandedMessageId: null,
                  focusedMessageKey: null,
                  outcomes: const {},
                  currentActivity: const [],
                  tabs: const [],
                  liveToolCount: 0,
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            // Collapsed rejected card shows timestamp in footer, error icon (not sync), Info cue, and inline preview.
            final cardFinder = find.byType(RemoteDelegationSentCard);
            expect(cardFinder, findsOneWidget);
            expect(find.text('Rejected'), findsOneWidget);
            expect(find.text('Info'), findsOneWidget);
            expect(
              find.descendant(
                of: cardFinder,
                matching: find.byIcon(Icons.error_outline),
              ),
              findsOneWidget,
            );
            expect(
              find.descendant(
                of: cardFinder,
                matching: find.byIcon(Icons.sync_outlined),
              ),
              findsNothing,
            );
            expect(
              find.descendant(
                of: cardFinder,
                matching: find.textContaining('1:05'),
              ),
              findsOneWidget,
            );

            // Expand reveals full Rejection reason callout, Sent task, Follow-up ID, and Sent timestamp.
            await tester.tap(
              find.descendant(of: cardFinder, matching: find.text('Info')),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(find.text('Rejection reason'), findsOneWidget);
            expect(
              find.textContaining("status is 'accepted'"),
              findsOneWidget,
            );
            expect(find.text('Sent task'), findsOneWidget);
            expect(find.text('Follow-up to: req-prev-99'), findsOneWidget);
            expect(find.textContaining('Sent: '), findsOneWidget);
          }
        }

        // Delivered failed delegation also keeps error preview collapsed and full diagnostics expanded.
        final createdAt = DateTime(2027, 1, 1, 1, 2);
        final updatedAt = DateTime(2027, 1, 1, 1, 4);
        final failedDelegation = RemoteDelegation(
          id: 'req-fail-delivered',
          originProfile: 'default',
          agent: 'pi-sre',
          sessionId: 'sess-1',
          deliveryStatus: RemoteDelegationDeliveryStatus.delivered,
          reportOutcome: RemoteReportOutcome.failed,
          createdAt: createdAt,
          updatedAt: updatedAt,
          expiresAt: createdAt.add(const Duration(hours: 24)),
          taskPreview: 'Verify live Grafana alert access',
          summaryPreview: 'Grafana API returned HTTP 401: invalid bearer token',
          statusText: 'Authenticating to Grafana',
          deliveryMode: 'polling',
          pollState: 'stopped',
          lastCheckedAt: updatedAt,
          pollError: 'GetTask returned HTTP 502 once before completion',
          remoteTaskId: 'peer-job-55',
        );
        const failedSent = RemoteDelegationSentEnvelope(
          agent: 'pi-sre',
          task: 'Verify live Grafana alert access',
          requestId: 'req-fail-delivered',
          initialStatus: 'accepted',
        );

        await tester.pumpWidget(
          _harness(
            brightness: Brightness.dark,
            width: 320,
            textScale: 2.0,
            child: RemoteDelegationSentCard(
              sent: failedSent,
              delegation: failedDelegation,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Failed'), findsOneWidget);
        expect(find.byIcon(Icons.error_outline), findsOneWidget);
        expect(
          find.text('Grafana API returned HTTP 401: invalid bearer token'),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey(('remote-sent-header', 'req-fail-delivered'))),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Failure details'), findsOneWidget);
        expect(
          find.text('Grafana API returned HTTP 401: invalid bearer token'),
          findsOneWidget,
        );
        expect(
          find.text('Poll error: GetTask returned HTTP 502 once before completion'),
          findsOneWidget,
        );
        expect(
          find.text('Last status: Authenticating to Grafana'),
          findsOneWidget,
        );
        expect(find.textContaining('Remote task ID: peer-job-55'), findsOneWidget);
        expect(
          find.textContaining('Delivery: delivered · failed · polling'),
          findsOneWidget,
        );
      },
    );
  });
}

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/agent_marketplace.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/services/administration_repository.dart';
import 'package:wing/core/services/agent_marketplace_session.dart';
import 'package:wing/core/services/connection_manager.dart'
    show DashboardHttpException;
import 'package:wing/core/services/profile_gateway.dart';

const _shaA = '0123456789abcdef0123456789abcdef01234567';
const _shaB = 'fedcba9876543210fedcba9876543210fedcba98';

AdministrationRepository _fakeRepo(
  Future<Map<String, dynamic>> Function(
    String method,
    String path,
    Map<String, String> query,
    Map<String, dynamic>? body,
  )
  onRequest, {
  String connectionIdentity = 'https://hermes.example',
}) => AdministrationRepository(
  connectionId: 'conn-1',
  connectionIdentity: connectionIdentity,
  connectionLabel: 'Home Hermes',
  request: onRequest,
  settingsWrite: (_, _, _, _) async => const {'ok': true},
  ownedMutation: (_, _, _, _, _, _) async => const {},
  gateway: (name) => ProfileGateway(
    scope: WorkspaceScope(
      connectionId: 'conn-1',
      connectionIdentity: connectionIdentity,
      profileName: name,
    ),
    get: (_, _) async => const {},
    discover: () async => throw UnimplementedError(),
    rpc: (_, _) async => const {},
  ),
);

Map<String, dynamic> _sampleCatalogResponse({
  List<Map<String, dynamic>> installed = const [],
  Map<String, dynamic>? modelKey,
}) => {
  'entries': [
    {
      'name': 'pr-reviewer',
      'title': 'PR Reviewer',
      'description': 'Reviews pull requests for correctness and regressions.',
      'tier': 'official',
      'category': 'engineering',
      'maintainer': 'Nous Research',
      'version': '1.2.0',
      'sha': _shaA,
      'featured': 1,
      'toolsets': ['github', 'file'],
      'tags': ['code-review', 'git'],
      'skills': [
        {'name': 'pr-checklist', 'description': 'Structured diff review.'},
      ],
      'plugins': [
        {'name': 'gh-helper', 'title': 'GitHub Helper', 'required': true},
      ],
      'routines': [
        {
          'name': 'morning-pr-digest',
          'schedule': '0 9 * * 1-5',
          'deliver': 'inbox',
        },
      ],
      'starters': [
        {
          'label': 'Review latest PR',
          'prompt': 'Review the open PRs in this repository.',
        },
      ],
    },
    {
      'name': 'daily-brief',
      'title': 'Daily Brief',
      'description': 'Morning summary agent.',
      'tier': 'community',
      'category': 'productivity',
      'maintainer': 'Community',
      'version': '0.9.1',
    },
  ],
  'installed': installed,
  'model_key': ?modelKey,
};

void main() {
  test('slug, display name, and version comparison match stock Hermes rules', () {
    expect(normalizeCatalogProfileSlug('PR Reviewer!'), 'pr-reviewer');
    expect(normalizeCatalogProfileSlug('   '), 'agent');
    expect(normalizeCatalogProfileSlug('hermes'), 'agent');
    expect(normalizeCatalogProfileSlug('a' * 90).length, lessThanOrEqualTo(64));

    expect(validateCatalogProfileName(''), isNotNull);
    expect(validateCatalogProfileName('default'), isNotNull);
    expect(validateCatalogProfileName('Default'), isNotNull);
    expect(validateCatalogProfileName('hermes'), isNotNull);
    expect(validateCatalogProfileName('chat'), isNotNull);
    expect(validateCatalogProfileName('my.bot'), isNotNull); // dots forbidden
    expect(validateCatalogProfileName('-bad'), isNotNull);
    expect(validateCatalogProfileName('a' * 65), isNotNull);
    expect(validateCatalogProfileName('pr-reviewer_2'), isNull);

    expect(validateCatalogDisplayName(null), isNull);
    expect(validateCatalogDisplayName('PR Reviewer'), isNull);
    expect(validateCatalogDisplayName('a' * 65), isNotNull);
    expect(validateCatalogDisplayName('Line 1\nLine 2'), isNotNull);

    expect(isCatalogVersionNewer(candidate: '1.2.0', installed: '1.1.0'), isTrue);
    expect(isCatalogVersionNewer(candidate: '1.2.0', installed: '1.2'), isFalse);
    expect(isCatalogVersionNewer(candidate: '1.1.0', installed: '1.2.0'), isFalse);
    expect(isCatalogVersionNewer(candidate: '1.2.0', installed: '1.2.0-rc1'), isTrue);
  });

  test('suggestedCopyName bounds generated slugs to 64 chars including suffix', () {
    final longId = 'a' * 64;
    final snapshot = AgentCatalogSnapshot.decode(
      _sampleCatalogResponse(
        installed: [
          {'id': 'pr-reviewer', 'name': 'pr-reviewer', 'version': '1.2.0'},
          {'id': longId, 'name': longId, 'version': '1.0.0'},
        ],
      ),
    );
    expect(
      snapshot.suggestedCopyName(
        'pr-reviewer',
        existingProfileNames: const {'pr-reviewer-2'},
      ),
      'pr-reviewer-3',
    );
    final longCandidate = snapshot.suggestedCopyName(longId);
    expect(longCandidate.length, lessThanOrEqualTo(64));
    expect(validateCatalogProfileName(longCandidate), isNull);
  });

  test('refresh loads catalog with strictly empty query params', () async {
    final calls = <(String, String, Map<String, String>)>[];
    final repo = _fakeRepo((method, path, query, body) async {
      calls.add((method, path, Map.of(query)));
      return _sampleCatalogResponse(modelKey: {'name': 'OPENAI_API_KEY'});
    });
    final session = AgentMarketplaceSession(repo);
    addTearDown(session.dispose);

    await session.refresh();
    expect(calls.length, 1);
    expect(calls.single.$1, 'GET');
    expect(calls.single.$2, 'profiles/catalog');
    expect(calls.single.$3, isEmpty);
    expect(session.state.unsupported, isFalse);
    expect(session.state.hasObservation, isTrue);
    expect(session.state.snapshot!.entries.length, 2);
    expect(session.state.snapshot!.modelKey?.envName, 'OPENAI_API_KEY');
  });

  test('HTTP 404 marks catalog unsupported without faking empty catalog', () async {
    final repo = _fakeRepo((method, path, query, body) async {
      throw DashboardHttpException(404, 'Not Found');
    });
    final session = AgentMarketplaceSession(repo);
    addTearDown(session.dispose);

    await session.refresh();
    expect(session.state.unsupported, isTrue);
    expect(session.state.hasObservation, isTrue);
    expect(session.state.snapshot, isNull);
    expect(session.state.error, contains('v1.1.3'));
  });

  test('install validates inputs, omits use_model_key by default, and guards disposal before onProfileChanged', () async {
    final requests =
        <(String, String, Map<String, String>, Map<String, dynamic>?)>[];
    final changed = <String>[];
    final refreshGate = Completer<Map<String, dynamic>>();
    var holdRefresh = false;

    final repo = _fakeRepo((method, path, query, body) async {
      requests.add((method, path, Map.of(query), body));
      if (method == 'POST' && path == 'profiles/catalog') {
        return {
          'name': body!['name'],
          'warnings': ['Routines stay paused until enabled.'],
        };
      }
      if (holdRefresh) return refreshGate.future;
      return _sampleCatalogResponse(
        installed: [
          {'id': 'pr-reviewer', 'name': 'reviewer-1', 'version': '1.2.0'},
        ],
      );
    });
    final session = AgentMarketplaceSession(
      repo,
      onProfileChanged: (name) async => changed.add(name),
    );

    // Rejects default, dots, and bad display names before network.
    await expectLater(
      () => session.install(catalogId: 'pr-reviewer', profileName: 'default'),
      throwsA(isA<AdministrationFailure>()),
    );
    await expectLater(
      () => session.install(catalogId: 'pr-reviewer', profileName: 'bad.name'),
      throwsA(isA<AdministrationFailure>()),
    );
    await expectLater(
      () => session.install(
        catalogId: 'pr-reviewer',
        profileName: 'reviewer-1',
        displayName: 'Line1\nLine2',
      ),
      throwsA(isA<AdministrationFailure>()),
    );
    expect(requests, isEmpty);

    // Default useModelKey = false omits use_model_key completely.
    final result1 = await session.install(
      catalogId: 'pr-reviewer',
      profileName: 'reviewer-1',
      displayName: 'PR Reviewer',
      expectedVersion: '1.2.0',
      expectedSha: _shaA,
    );
    expect(result1.name, 'reviewer-1');
    expect(changed, ['reviewer-1']);
    final post1 = requests.first;
    expect(post1.$3, isEmpty);
    expect(post1.$4!.containsKey('use_model_key'), isFalse);
    expect(post1.$4!['expected_version'], '1.2.0');
    expect(post1.$4!['expected_sha'], _shaA);

    // Disposing while post-install refresh is in flight suppresses late onProfileChanged.
    holdRefresh = true;
    final pendingInstall = session.install(
      catalogId: 'pr-reviewer',
      profileName: 'reviewer-2',
      useModelKey: true,
    );
    await Future<void>.delayed(Duration.zero);
    session.dispose();
    refreshGate.complete(_sampleCatalogResponse());
    await pendingInstall;
    expect(changed, ['reviewer-1']); // reviewer-2 NOT fired after dispose
  });

  test('checkPlugin enforces 40-hex refs, separates installed vs candidate tokens, and handles restart_required/409', () async {
    final bodies = <Map<String, dynamic>>[];
    var setupGets = 0;
    final repo = _fakeRepo((method, path, query, body) async {
      if (method == 'GET' && path == 'profiles/catalog/setup') {
        setupGets++;
        expect(query, {'id': 'pr-reviewer', 'name': 'reviewer-1'});
        return {
          'id': 'pr-reviewer',
          'name': 'reviewer-1',
          'version': '1.2.0',
          'plugins': [
            {
              'profile': 'reviewer-1',
              'name': 'gh-helper',
              'ref': _shaA,
              'installed_ref': _shaA,
              'required': true,
              'status': 'needs_consent',
              'action': 'review_capabilities',
              'catalog_ref': _shaA,
              'identifier': 'gh-helper',
              'installed': true,
              'enabled': false,
              'ready': false,
              'pending_capabilities': ['network'],
              'pending_capability_descriptions': {
                'network': 'Access GitHub REST API',
              },
            },
          ],
          'requirements': const [],
        };
      }
      if (method == 'POST' && path == 'profiles/catalog/setup') {
        expect(query, isEmpty);
        bodies.add(Map.of(body!));
        if (body['phase'] == 'verify' && body['outcome'] == 'uncertain') {
          throw DashboardHttpException(409, 'Conflict');
        }
        return {
          'plugin': {
            'profile': 'reviewer-1',
            'name': 'gh-helper',
            'ref': body['ref'],
            'installed_ref': _shaA,
            'required': true,
            'status': body['phase'] == 'approve' ? 'ready' : 'needs_consent',
            'action': body['phase'] == 'approve' ? null : 'review_capabilities',
            'attempt': body['outcome'],
            'catalog_ref': body['ref'],
            'identifier': 'gh-helper',
            'installed': true,
            'enabled': body['phase'] == 'approve',
            'ready': body['phase'] == 'approve',
            'pending_capabilities': body['phase'] == 'approve'
                ? const []
                : ['network'],
          },
        };
      }
      return _sampleCatalogResponse();
    });
    final session = AgentMarketplaceSession(repo);
    addTearDown(session.dispose);

    // Rejects short non-40-hex ref locally.
    await expectLater(
      () => session.checkPlugin(
        catalogId: 'pr-reviewer',
        profileName: 'reviewer-1',
        plugin: 'gh-helper',
        ref: 'shortref',
        phase: 'prepare',
      ),
      throwsA(isA<AdministrationFailure>()),
    );

    // Rejects approve without valid 40-hex installed_ref.
    await expectLater(
      () => session.checkPlugin(
        catalogId: 'pr-reviewer',
        profileName: 'reviewer-1',
        plugin: 'gh-helper',
        ref: _shaA,
        phase: 'approve',
        capabilities: const ['network'],
      ),
      throwsA(isA<AdministrationFailure>()),
    );

    // Installed dependency prepare omits expected_token and approval fields.
    await session.checkPlugin(
      catalogId: 'pr-reviewer',
      profileName: 'reviewer-1',
      plugin: 'gh-helper',
      ref: _shaA,
      phase: 'prepare',
      reloadSetupAfter: false,
    );
    expect(bodies.last.containsKey('expected_token'), isFalse);
    expect(bodies.last.containsKey('capabilities'), isFalse);
    expect(bodies.last.containsKey('installed_ref'), isFalse);

    // Verify with restart_required outcome forwards exact outcome.
    final verified = await session.checkPlugin(
      catalogId: 'pr-reviewer',
      profileName: 'reviewer-1',
      plugin: 'gh-helper',
      ref: _shaA,
      phase: 'verify',
      outcome: 'restart_required',
    );
    expect(verified.needsRestart, isTrue);
    expect(bodies.last['outcome'], 'restart_required');

    // Candidate update plugin approval includes expected_token + installed_ref.
    await session.checkPlugin(
      catalogId: 'pr-reviewer',
      profileName: 'reviewer-1',
      plugin: 'gh-helper',
      ref: _shaB,
      phase: 'approve',
      expectedToken: 'candidate-tok-1',
      capabilities: const ['network'],
      installedRef: _shaA,
    );
    expect(bodies.last['expected_token'], 'candidate-tok-1');
    expect(bodies.last['installed_ref'], _shaA);
    expect(bodies.last['capabilities'], ['network']);

    // HTTP 409 triggers setup reload.
    final before409Gets = setupGets;
    await expectLater(
      () => session.checkPlugin(
        catalogId: 'pr-reviewer',
        profileName: 'reviewer-1',
        plugin: 'gh-helper',
        ref: _shaA,
        phase: 'verify',
        outcome: 'uncertain',
      ),
      throwsA(isA<AdministrationFailure>()),
    );
    await Future<void>.delayed(Duration.zero);
    expect(setupGets, greaterThan(before409Gets));
  });

  test('applyUpdate sends optional keep_running/accept_source and suppresses onProfileChanged after dispose', () async {
    final updateBodies = <Map<String, dynamic>>[];
    final changed = <String>[];
    final repo = _fakeRepo((method, path, query, body) async {
      if (method == 'POST' && path == 'profiles/catalog/update') {
        expect(query, isEmpty);
        updateBodies.add(Map.of(body!));
        return {
          'name': 'reviewer-1',
          'version': '1.3.0',
          'warnings': const [],
        };
      }
      if (path == 'profiles/catalog/setup') {
        return {
          'id': 'pr-reviewer',
          'name': 'reviewer-1',
          'version': '1.3.0',
          'plugins': const [],
          'requirements': const [],
        };
      }
      return _sampleCatalogResponse();
    });
    final session = AgentMarketplaceSession(
      repo,
      onProfileChanged: (name) async => changed.add(name),
    );
    addTearDown(session.dispose);

    await session.applyUpdate(
      catalogId: 'pr-reviewer',
      profileName: 'reviewer-1',
      expectedToken: 'tok-1',
    );
    expect(updateBodies.last, {
      'id': 'pr-reviewer',
      'name': 'reviewer-1',
      'expected_token': 'tok-1',
    });
    expect(changed, ['reviewer-1']);

    await session.applyUpdate(
      catalogId: 'pr-reviewer',
      profileName: 'reviewer-1',
      expectedToken: 'tok-2',
      keepRunning: const ['morning-digest'],
      acceptSource: true,
    );
    expect(updateBodies.last, {
      'id': 'pr-reviewer',
      'name': 'reviewer-1',
      'expected_token': 'tok-2',
      'keep_running': ['morning-digest'],
      'accept_source': true,
    });
  });

  test('applyUpdate disposes safely mid-refresh and clears rejected 409 plan when reload fails', () async {
    final setupCompleter = Completer<Map<String, dynamic>>();
    final changed = <String>[];
    final disposeRepo = _fakeRepo((method, path, query, body) async {
      if (method == 'POST' && path == 'profiles/catalog/update') {
        return {'name': 'reviewer-1', 'version': '1.3.0', 'warnings': const []};
      }
      if (path == 'profiles/catalog/setup') {
        return setupCompleter.future;
      }
      return _sampleCatalogResponse();
    });
    final disposeSession = AgentMarketplaceSession(
      disposeRepo,
      onProfileChanged: (name) async => changed.add(name),
    );
    var notifications = 0;
    disposeSession.addListener(() => notifications++);

    final future = disposeSession.applyUpdate(
      catalogId: 'pr-reviewer',
      profileName: 'reviewer-1',
      expectedToken: 'tok-dispose',
    );
    await Future<void>.delayed(Duration.zero);
    disposeSession.dispose();
    final afterDisposeCount = notifications;
    setupCompleter.complete({
      'id': 'pr-reviewer',
      'name': 'reviewer-1',
      'version': '1.3.0',
      'plugins': const [],
      'requirements': const [],
    });
    await future;
    expect(notifications, afterDisposeCount);
    expect(changed, isEmpty);

    // HTTP 409 invalidates cached update plan even if replacement loadSetup fails.
    var failReload = false;
    final conflictRepo = _fakeRepo((method, path, query, body) async {
      if (method == 'GET' && path == 'profiles/catalog/setup') {
        if (failReload) {
          throw const DashboardHttpException(503, 'Temporarily unavailable');
        }
        return {
          'id': 'pr-reviewer',
          'name': 'reviewer-1',
          'version': '1.2.0',
          'plugins': const [],
          'requirements': const [],
          'update': {
            'installed_version': '1.1.0',
            'version': '1.2.0',
            'token': 'stale-tok',
            'can_apply': true,
          },
        };
      }
      if (method == 'POST' && path == 'profiles/catalog/update') {
        throw const DashboardHttpException(409, 'Token expired');
      }
      return _sampleCatalogResponse();
    });
    final conflictSession = AgentMarketplaceSession(conflictRepo);
    addTearDown(conflictSession.dispose);
    await conflictSession.loadSetup(
      catalogId: 'pr-reviewer',
      profileName: 'reviewer-1',
    );
    expect(conflictSession.state.setup?.update?.token, 'stale-tok');
    failReload = true;
    await expectLater(
      () => conflictSession.applyUpdate(
        catalogId: 'pr-reviewer',
        profileName: 'reviewer-1',
        expectedToken: 'stale-tok',
      ),
      throwsA(isA<AdministrationFailure>()),
    );
    await Future<void>.delayed(Duration.zero);
    expect(conflictSession.state.setup?.update, isNull);
  });

  test('PEP 440/semver comparisons and Unicode display-name validation handle edge cases', () {
    expect(
      isCatalogVersionNewer(candidate: '1.2.post1', installed: '1.2.0'),
      isTrue,
    );
    expect(
      isCatalogVersionNewer(candidate: '1.2.0', installed: '1.2.post1'),
      isFalse,
    );
    expect(
      isCatalogVersionNewer(candidate: '1.2.0', installed: '1.2.dev1'),
      isTrue,
    );
    expect(
      isCatalogVersionNewer(candidate: '1.2.0-rc.2', installed: '1.2.0-rc.1'),
      isTrue,
    );
    expect(
      isCatalogVersionNewer(candidate: '1.2.0', installed: '1.2.0-rc.1'),
      isTrue,
    );
    expect(
      isCatalogVersionNewer(candidate: '1.2.0-rc.1', installed: '1.2.0'),
      isFalse,
    );
    expect(validateCatalogDisplayName('🚀' * 64), isNull);
    expect(validateCatalogDisplayName('🚀' * 65), isNotNull);
    expect(validateCatalogDisplayName('Line1\u2028Line2'), isNotNull);
    expect(validateCatalogDisplayName('Line1\u2029Line2'), isNotNull);
    expect(validateCatalogDisplayName('Line1\u0085Line2'), isNotNull);
  });
}

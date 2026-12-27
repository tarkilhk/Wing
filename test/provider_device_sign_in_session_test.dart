import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/provider_access.dart';
import 'package:wing/core/models/provider_inventory.dart';
import 'package:wing/core/models/provider_device_sign_in.dart';
import 'package:wing/core/services/administration_repository.dart';
import 'package:wing/core/services/oauth_loopback.dart';
import 'package:wing/core/services/provider_device_sign_in_session.dart';
import 'support/provider_edit_fixture.dart';

void main() {
  ProviderDeviceSignInSession owner(ProviderEditFixture f) =>
      ProviderDeviceSignInSession(
        f.server.profile('personal'),
        const ProviderSignInTarget(id: 'provider', name: 'Provider'),
      );
  test('retired membership preflight cannot start device sign-in', () async {
    final f = ProviderEditFixture()..membershipGate = Completer<void>();
    final edit = owner(f);
    final work = edit.start();
    await f.membershipEntered.future;
    edit.dispose();
    f.membershipGate!.complete();
    await work;
    expect(f.starts, 0);
    expect(edit.session, isNull);
  });
  test(
    'settled authentication-like timeout revokes live command before delayed start',
    () async {
      final f = ProviderEditFixture()
        ..mutationGate = Completer<void>()
        ..timeoutMutation = true;
      final edit = owner(f);
      await edit.start();
      expect(edit.unknownStart, false);
      expect(edit.canStart, true);
      f.mutationGate!.complete();
      await f.mutationExited.future;
      expect(f.starts, 0);
      edit.dispose();
    },
  );
  test(
    'late successful start releases exact session without publishing after retirement',
    () async {
      final f = ProviderEditFixture()..startGate = Completer<void>();
      final edit = owner(f);
      var notifications = 0;
      edit.addListener(() => notifications++);
      final work = edit.start();
      await f.startEntered.future;
      edit.dispose();
      f.server.close();
      final before = notifications;
      f.startGate!.complete();
      await work;
      expect(f.cancelled, ['owned-session']);
      expect(edit.session, isNull);
      expect(notifications, before);
    },
  );
  test('wrong session poll cannot approve or retarget owned sign-in', () async {
    final f = ProviderEditFixture();
    final edit = owner(f);
    await edit.start();
    f.pollResponse = {'session_id': 'other-session', 'status': 'approved'};
    await edit.poll();
    expect(edit.pending, true);
    expect(edit.status, ProviderDeviceStatus.pending);
    expect(edit.canRecover, false);
    expect(edit.error, isNotNull);
    edit.dispose();
    await edit.cleanup;
  });
  test(
    'overlapping manual polls are coalesced and disposal cleans pending exact session',
    () async {
      final f = ProviderEditFixture()
        ..pollGate = Completer<Map<String, dynamic>>();
      final edit = owner(f);
      await edit.start();
      final old = edit.poll();
      await f.pollEntered.future;
      await edit.poll();
      expect(f.polls, 1);
      edit.dispose();
      await edit.cleanup;
      expect(f.cancelled, ['owned-session']);
      f.pollGate!.complete({
        'session_id': 'owned-session',
        'status': 'approved',
      });
      await old;
      expect(edit.status, ProviderDeviceStatus.pending);
    },
  );
  test(
    'cancellation requires stock exact acknowledgement and permits explicit retry',
    () async {
      final f = ProviderEditFixture();
      final edit = owner(f);
      await edit.start();
      f.acknowledge = false;
      expect(await edit.cancel(), false);
      expect(edit.pending, true);
      expect(edit.error, contains('not be confirmed'));
      f.acknowledge = true;
      expect(await edit.cancel(), true);
      expect(edit.status, ProviderDeviceStatus.cancelled);
      expect(f.cancelled, ['owned-session', 'owned-session']);
      edit.dispose();
      await edit.cleanup;
      expect(f.cancelled, hasLength(2));
    },
  );
  test(
    'malformed display response cancels known current identity without permitting replay',
    () async {
      final f = ProviderEditFixture();
      f.startResponse.remove('user_code');
      final edit = owner(f);
      await edit.start();
      expect(f.cancelled, ['owned-session']);
      expect(edit.session, isNull);
      expect(edit.unknownStart, true);
      expect(edit.canStart, false);
      await edit.start();
      expect(f.starts, 1);
      expect(edit.error, contains('not be confirmed'));
      edit.dispose();
      await edit.cleanup;
      expect(f.cancelled, ['owned-session']);
    },
  );
  test(
    'late malformed display response still cleans exact returned identity after retirement',
    () async {
      final f = ProviderEditFixture()..startGate = Completer<void>();
      f.startResponse.remove('verification_url');
      final edit = owner(f);
      var notifications = 0;
      edit.addListener(() => notifications++);
      final work = edit.start();
      await f.startEntered.future;
      edit.dispose();
      f.server.close();
      final before = notifications;
      f.startGate!.complete();
      await work;
      expect(f.cancelled, ['owned-session']);
      expect(edit.session, isNull);
      expect(notifications, before);
    },
  );
  for (final invalidIdentity in <Object?>[
    null,
    7,
    '',
    '   ',
    ['owned-session'],
  ]) {
    test(
      'malformed current cleanup identity cannot produce a guessed cancellation: $invalidIdentity',
      () async {
        final f = ProviderEditFixture();
        f.startResponse['session_id'] = invalidIdentity;
        f.startResponse.remove('user_code');
        final edit = owner(f);
        await edit.start();
        expect(edit.session, isNull);
        expect(edit.unknownStart, true);
        expect(edit.canStart, false);
        expect(f.cancelled, isEmpty);
        await edit.start();
        expect(f.starts, 1);
        edit.dispose();
        await edit.cleanup;
        expect(f.cancelled, isEmpty);
      },
    );
  }
  test(
    'retirement during accepted cancellation drains its captured cleanup lease',
    () async {
      final f = ProviderEditFixture();
      final edit = owner(f);
      await edit.start();
      f.mutationGate = Completer<void>();
      f.heldMutationEntered = Completer<void>();
      final cancel = edit.cancel();
      await f.heldMutationEntered!.future;
      edit.dispose();
      f.server.close();
      f.mutationGate!.complete();
      expect(await cancel, false);
      expect(f.cancelled, ['owned-session']);
      expect(edit.status, ProviderDeviceStatus.pending);
    },
  );
  test('unknown delivered start cannot be automatically replayed', () async {
    final f = ProviderEditFixture();
    f.startResponse = {'session_id': 'owned-session', 'flow': 'unsupported'};
    final edit = owner(f);
    await edit.start();
    expect(edit.unknownStart, true);
    expect(edit.canStart, false);
    await edit.start();
    expect(f.starts, 1);
    expect(edit.error, contains('not be confirmed'));
    edit.dispose();
  });
  test(
    'approved status stops polling and restart without fabricating credential observation',
    () async {
      final f = ProviderEditFixture();
      final edit = owner(f);
      await edit.start();
      f.pollResponse = {'session_id': 'owned-session', 'status': 'approved'};
      await edit.poll();
      expect(edit.pending, false);
      expect(edit.canStart, false);
      expect(edit.canRecover, false);
      await edit.poll();
      expect(f.polls, 1);
      edit.dispose();
      await edit.cleanup;
      expect(f.cancelled, isEmpty);
    },
  );
  testWidgets(
    'absolute deadline cannot be overridden by held pending poll or spawn another request',
    (tester) async {
      final f = ProviderEditFixture()
        ..pollGate = Completer<Map<String, dynamic>>();
      final edit = owner(f);
      await edit.start();
      final poll = edit.poll();
      await f.pollEntered.future;
      await tester.pump(const Duration(minutes: 16));
      expect(edit.status, ProviderDeviceStatus.expired);
      expect(edit.busy, true);
      expect(edit.canStart, false);
      await edit.poll();
      expect(f.polls, 1);
      f.pollGate!.complete({
        'session_id': 'owned-session',
        'status': 'pending',
      });
      await poll;
      await edit.cleanup;
      expect(f.cancelled, ['owned-session']);
      expect(edit.status, ProviderDeviceStatus.expired);
      expect(edit.busy, false);
      expect(edit.canStart, true);
      edit.dispose();
    },
  );
  testWidgets('unconfirmed deadline cleanup cannot authorize another sign-in', (
    tester,
  ) async {
    final f = ProviderEditFixture();
    final edit = owner(f);
    await edit.start();
    f.acknowledge = false;
    await tester.pump(const Duration(minutes: 16));
    await edit.cleanup;
    expect(edit.status, ProviderDeviceStatus.expired);
    expect(edit.unknownStart, true);
    expect(edit.canStart, false);
    await edit.start();
    expect(f.starts, 1);
    expect(f.cancelled, ['owned-session']);
    edit.dispose();
  });
  for (final acknowledged in [true, false]) {
    testWidgets(
      'deadline shares held manual cancellation and settles occupancy: $acknowledged',
      (tester) async {
        final f = ProviderEditFixture();
        final edit = owner(f);
        await edit.start();
        f.acknowledge = acknowledged;
        f.mutationGate = Completer<void>();
        f.heldMutationEntered = Completer<void>();
        final cancellation = edit.cancel();
        await f.heldMutationEntered!.future;
        await tester.pump(const Duration(minutes: 16));
        expect(edit.status, ProviderDeviceStatus.expired);
        expect(edit.busy, true);
        expect(edit.canStart, false);
        f.mutationGate!.complete();
        await cancellation;
        await edit.cleanup;
        expect(f.cancelled, ['owned-session']);
        expect(edit.status, ProviderDeviceStatus.expired);
        expect(edit.busy, false);
        expect(edit.canClose, true);
        expect(edit.unknownStart, !acknowledged);
        expect(edit.canStart, acknowledged);
        edit.dispose();
        await edit.cleanup;
        expect(f.cancelled, ['owned-session']);
      },
    );
  }

  group('PKCE provider sign-in', () {
    const googleTarget = ProviderSignInTarget(
      id: 'google-ai-ultra',
      name: 'Google AI Ultra plan',
      flow: ProviderSignInFlow.pkce,
    );
    const redirectUri = 'http://127.0.0.1:43210/oauth2callback';
    const stateToken = 'state-token-123';
    final pkceStartResponse = {
      'session_id': 'pkce-session-1',
      'flow': 'pkce',
      'auth_url':
          'https://accounts.google.com/o/oauth2/v2/auth?client_id=cid&redirect_uri=${Uri.encodeQueryComponent(redirectUri)}&state=$stateToken&code_challenge=abc&code_challenge_method=S256',
      'expires_in': 600,
      'poll_interval': 2,
    };

    test('ProviderSignInTarget admits device_code and pkce and rejects external', () {
      final pkce = ProviderSignInTarget.tryFromAccess(
        ProviderAccess({
          'id': 'google-ai-ultra',
          'name': 'Google AI Ultra plan',
          'flow': 'pkce',
          'status': {'logged_in': false},
        }),
      );
      expect(pkce?.id, 'google-ai-ultra');
      expect(pkce?.flow, ProviderSignInFlow.pkce);
      expect(pkce?.isPkce, true);

      final genericPkce = ProviderSignInTarget.tryFromAccess(
        ProviderAccess({
          'id': 'custom-oauth-plugin',
          'name': 'Custom OAuth',
          'flow': 'pkce',
          'status': {'logged_in': false},
        }),
      );
      expect(genericPkce?.flow, ProviderSignInFlow.pkce);

      final external = ProviderSignInTarget.tryFromAccess(
        ProviderAccess({
          'id': 'anthropic',
          'name': 'Anthropic',
          'flow': 'external',
          'status': {'logged_in': false},
        }),
      );
      expect(external, isNull);
    });

    test('loopback capture submits callback, approves, closes socket and notifies profile', () async {
      final f = ProviderEditFixture()..startResponse = {...pkceStartResponse};
      Uri? boundRedirect;
      Future<bool> Function(Uri)? receive;
      var closed = false;
      final mutations = <(String, Set<ProfileHealthMutation>)>[];
      f.server.addProfileMutationListener(
        (profile, kinds) => mutations.add((profile, kinds)),
      );
      final edit = ProviderDeviceSignInSession(
        f.server.profile('personal'),
        googleTarget,
        bindLoopback: (redirect, onReceive) async {
          boundRedirect = redirect;
          receive = onReceive;
          return OAuthLoopback(close: () async => closed = true);
        },
      );
      addTearDown(edit.dispose);

      await edit.start();
      expect(edit.pending, true);
      expect(edit.manualOnly, false);
      expect(boundRedirect, Uri.parse(redirectUri));
      expect(closed, false);

      final accepted = await receive!(
        Uri.parse('$redirectUri?code=auth-code-42&state=$stateToken'),
      );
      expect(accepted, true);
      expect(edit.status, ProviderDeviceStatus.approved);
      expect(edit.accountEmail, 'owner@example.com');
      expect(edit.pending, false);
      expect(closed, true);
      expect(f.submits, hasLength(1));
      expect(f.submits.single.$1, 'providers/oauth/google-ai-ultra/submit');
      expect(f.submits.single.$2, {'profile': 'personal'});
      expect(f.submits.single.$3, {
        'session_id': 'pkce-session-1',
        'code': '$redirectUri?code=auth-code-42&state=$stateToken',
      });
      expect(mutations, hasLength(1));
      expect(mutations.single.$1, 'personal');
      expect(mutations.single.$2, {ProfileHealthMutation.providerAccess});
      expect(f.cancelled, isEmpty);
    });

    test('loopback callback arriving during an in-flight poll is not dropped', () async {
      final f = ProviderEditFixture()
        ..startResponse = {...pkceStartResponse}
        ..pollGate = Completer<Map<String, dynamic>>();
      Future<bool> Function(Uri)? receive;
      final edit = ProviderDeviceSignInSession(
        f.server.profile('personal'),
        googleTarget,
        bindLoopback: (_, onReceive) async {
          receive = onReceive;
          return OAuthLoopback(close: () async {});
        },
      );
      addTearDown(edit.dispose);

      await edit.start();
      final pendingPoll = edit.poll();
      await f.pollEntered.future;
      expect(edit.polling, true);

      final accepted = await receive!(
        Uri.parse('$redirectUri?code=race-code&state=$stateToken'),
      );
      expect(accepted, true);
      expect(edit.status, ProviderDeviceStatus.approved);

      f.pollGate!.complete({
        'session_id': 'pkce-session-1',
        'status': 'pending',
      });
      await pendingPoll;
      expect(edit.status, ProviderDeviceStatus.approved);
    });

    test(
      'terminal poll approval prevents concurrent submit error payload from clobbering status',
      () async {
        final f = ProviderEditFixture()
          ..startResponse = {...pkceStartResponse}
          ..pollGate = Completer<Map<String, dynamic>>()
          ..submitGate = Completer<void>()
          ..submitResponse = {
            'ok': false,
            'status': 'error',
            'message': 'Session already finalized',
          };
        final edit = ProviderDeviceSignInSession(
          f.server.profile('personal'),
          googleTarget,
          bindLoopback: (_, _) async => OAuthLoopback(close: () async {}),
        );
        addTearDown(edit.dispose);

        await edit.start();
        final pendingPoll = edit.poll();
        await f.pollEntered.future;
        final pendingSubmit = edit.submitCallback(
          '$redirectUri?code=late-code&state=$stateToken',
        );
        await f.submitEntered.future;
        expect(edit.polling, isTrue);
        expect(edit.submitting, isTrue);

        f.pollGate!.complete({
          'session_id': 'pkce-session-1',
          'status': 'approved',
          'account_email': 'poll@example.com',
        });
        await pendingPoll;
        expect(edit.status, ProviderDeviceStatus.approved);
        expect(edit.accountEmail, 'poll@example.com');
        expect(edit.error, isNull);

        f.submitGate!.complete();
        expect(await pendingSubmit, isFalse);
        expect(edit.status, ProviderDeviceStatus.approved);
        expect(edit.accountEmail, 'poll@example.com');
        expect(edit.error, isNull);
        expect(edit.submitting, isFalse);
        expect(edit.busy, isFalse);
      },
    );

    test(
      'terminal poll approval prevents concurrent submit exception from clobbering error',
      () async {
        final f = ProviderEditFixture()
          ..startResponse = {...pkceStartResponse}
          ..pollGate = Completer<Map<String, dynamic>>()
          ..submitGate = Completer<void>();
        final edit = ProviderDeviceSignInSession(
          f.server.profile('personal'),
          googleTarget,
          bindLoopback: (_, _) async => OAuthLoopback(close: () async {}),
        );
        addTearDown(edit.dispose);

        await edit.start();
        final pendingPoll = edit.poll();
        await f.pollEntered.future;
        final pendingSubmit = edit.submitCallback(
          '$redirectUri?code=late-code&state=$stateToken',
        );
        await f.submitEntered.future;

        f.pollGate!.complete({
          'session_id': 'pkce-session-1',
          'status': 'approved',
          'account_email': 'poll@example.com',
        });
        await pendingPoll;
        expect(edit.status, ProviderDeviceStatus.approved);
        expect(edit.error, isNull);

        f.submitGate!.completeError(
          const AdministrationFailure('HTTP 404 session closed'),
        );
        expect(await pendingSubmit, isFalse);
        expect(edit.status, ProviderDeviceStatus.approved);
        expect(edit.error, isNull);
        expect(edit.submitting, isFalse);
        expect(edit.busy, isFalse);
      },
    );

    test('loopback bind failure degrades cleanly to manual callback URL paste', () async {
      final f = ProviderEditFixture()..startResponse = {...pkceStartResponse};
      final edit = ProviderDeviceSignInSession(
        f.server.profile('personal'),
        googleTarget,
        bindLoopback: (_, _) async => throw const SocketException('Address in use'),
      );
      addTearDown(edit.dispose);

      await edit.start();
      expect(edit.pending, true);
      expect(edit.manualOnly, true);
      expect(edit.error, isNull);

      expect(
        await edit.submitCallback(
          '<$redirectUri?code=manual-code&state=$stateToken#>',
        ),
        true,
      );
      expect(edit.status, ProviderDeviceStatus.approved);
      expect(f.submits.single.$3!['code'], '$redirectUri?code=manual-code&state=$stateToken');
    });

    test('non-loopback PKCE provider skips loopback bind and accepts registered callback URL', () async {
      const remoteRedirect = 'https://portal.example.com/oauth/callback';
      final f = ProviderEditFixture()
        ..startResponse = {
          'session_id': 'remote-pkce-1',
          'flow': 'pkce',
          'auth_url':
              'https://idp.example.com/authorize?redirect_uri=${Uri.encodeQueryComponent(remoteRedirect)}&state=st-99',
          'expires_in': 600,
          'poll_interval': 2,
        };
      var bindCalls = 0;
      final edit = ProviderDeviceSignInSession(
        f.server.profile('personal'),
        const ProviderSignInTarget(
          id: 'acme-pkce',
          name: 'Acme PKCE',
          flow: ProviderSignInFlow.pkce,
        ),
        bindLoopback: (_, _) async {
          bindCalls++;
          return OAuthLoopback(close: () async {});
        },
      );
      addTearDown(edit.dispose);

      await edit.start();
      expect(bindCalls, 0);
      expect(edit.manualOnly, true);
      expect(edit.pending, true);
      expect(
        await edit.submitCallback('$remoteRedirect?code=xyz&state=st-99'),
        true,
      );
      expect(edit.status, ProviderDeviceStatus.approved);
    });

    test('invalid callback inputs are rejected locally without burning the server session', () async {
      final f = ProviderEditFixture()..startResponse = {...pkceStartResponse};
      final edit = ProviderDeviceSignInSession(
        f.server.profile('personal'),
        googleTarget,
        bindLoopback: (_, _) async => OAuthLoopback(close: () async {}),
      );
      addTearDown(edit.dispose);

      await edit.start();
      for (final bad in [
        '',
        '   ',
        'not-a-url',
        'http://127.0.0.1:9999/oauth2callback?code=c&state=$stateToken',
        'http://127.0.0.1:43210/wrongpath?code=c&state=$stateToken',
        '$redirectUri?code=c&state=wrong-state',
        '$redirectUri?state=$stateToken',
        '$redirectUri?code=c&error=access_denied&state=$stateToken',
        '$redirectUri?code=c1&code=c2&state=$stateToken',
        '$redirectUri?code=c&state=$stateToken#frag',
      ]) {
        expect(await edit.submitCallback(bad), false, reason: 'input: $bad');
        expect(edit.pending, true);
        expect(edit.error, isNotNull);
      }
      expect(f.submits, isEmpty);

      expect(
        await edit.submitCallback('$redirectUri?code=good-code&state=$stateToken'),
        true,
      );
      expect(edit.status, ProviderDeviceStatus.approved);
    });

    test('mismatched flow on /start cancels server session without binding loopback', () async {
      final f = ProviderEditFixture(); // returns flow: device_code
      var bindCalls = 0;
      final edit = ProviderDeviceSignInSession(
        f.server.profile('personal'),
        googleTarget,
        bindLoopback: (_, _) async {
          bindCalls++;
          return OAuthLoopback(close: () async {});
        },
      );
      addTearDown(edit.dispose);

      await edit.start();
      expect(bindCalls, 0);
      expect(edit.session, isNull);
      expect(edit.unknownStart, true);
      expect(edit.canStart, false);
      expect(f.cancelled, ['owned-session']);
    });

    test('disposal while binding loopback closes listener and cancels server session', () async {
      final f = ProviderEditFixture()..startResponse = {...pkceStartResponse};
      final bindEntered = Completer<void>();
      final bindGate = Completer<void>();
      var closed = false;
      final edit = ProviderDeviceSignInSession(
        f.server.profile('personal'),
        googleTarget,
        bindLoopback: (_, _) async {
          bindEntered.complete();
          await bindGate.future;
          return OAuthLoopback(close: () async => closed = true);
        },
      );

      final work = edit.start();
      await bindEntered.future;
      edit.dispose();
      f.server.close();
      bindGate.complete();
      await work;
      expect(closed, true);
      expect(f.cancelled, ['pkce-session-1']);
    });

    test('submit returning error settles session, closes loopback and permits restart', () async {
      final f = ProviderEditFixture()
        ..startResponse = {...pkceStartResponse}
        ..submitResponse = {
          'ok': false,
          'status': 'error',
          'message': 'Google AI Ultra plan sign-in was canceled.',
        };
      var closed = false;
      final edit = ProviderDeviceSignInSession(
        f.server.profile('personal'),
        googleTarget,
        bindLoopback: (_, _) async =>
            OAuthLoopback(close: () async => closed = true),
      );
      addTearDown(edit.dispose);

      await edit.start();
      expect(
        await edit.submitCallback(
          '$redirectUri?error=access_denied&state=$stateToken',
        ),
        true,
      );
      expect(edit.status, ProviderDeviceStatus.error);
      expect(edit.error, 'Google AI Ultra plan sign-in was canceled.');
      expect(closed, true);
      expect(edit.canStart, true);
    });

    test('real OAuthLoopback socket captures browser callback and sends no-store HTML', () async {
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final target = Uri.parse('http://127.0.0.1:$port/oauth2callback');
      Uri? received;
      final loopback = await OAuthLoopback.bind(target, (uri) async {
        received = uri;
        return true;
      });
      addTearDown(loopback.close);

      final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
      addTearDown(socket.destroy);
      socket.write(
        'GET /oauth2callback?code=real-1&state=s1 HTTP/1.1\r\n'
        'Host: 127.0.0.1:$port\r\n'
        'Connection: close\r\n\r\n',
      );
      await socket.flush();
      final raw = await socket
          .cast<List<int>>()
          .transform(const SystemEncoding().decoder)
          .join();
      expect(raw, startsWith('HTTP/1.1 200'));
      expect(raw.toLowerCase(), contains('cache-control: no-store'));
      expect(raw.toLowerCase(), contains('referrer-policy: no-referrer'));
      expect(raw, contains('Authorization received'));
      expect(received?.queryParameters['code'], 'real-1');
    });
  });

  group('U23: CLI-backed provider sign-in (cli_login)', () {
    test(
      'ProviderAccess & ProviderSignInTarget parse cli_missing and cli_login metadata',
      () {
        final missingAccess = ProviderAccess({
          'id': 'claude-code',
          'name': 'Claude Code',
          'flow': 'external',
          'cli_missing': 'Install the Claude Code CLI on the server first.',
          'cli_login': {'accounts': true},
          'status': {'logged_in': false},
        });
        expect(
          missingAccess.cliMissing,
          'Install the Claude Code CLI on the server first.',
        );
        expect(missingAccess.supportsCliLogin, isFalse);
        expect(ProviderSignInTarget.tryFromAccess(missingAccess), isNull);
        final missingEntry = ProviderInventoryEntry(missingAccess);
        expect(missingEntry.cliMissing, missingAccess.cliMissing);
        expect(missingEntry.statusLabel, 'CLI not installed');

        final cliAccess = ProviderAccess({
          'id': 'claude-code',
          'name': 'Claude Code',
          'flow': 'external',
          'cli_login': {'accounts': true},
          'status': {'logged_in': false},
        });
        expect(cliAccess.supportsCliLogin, isTrue);
        expect(cliAccess.supportsCliLoginAccounts, isTrue);
        final target = ProviderSignInTarget.tryFromAccess(cliAccess);
        expect(target, isNotNull);
        expect(target!.flow, ProviderSignInFlow.cliLogin);
        expect(target.isCliLogin, isTrue);
        expect(target.supportsAccounts, isTrue);
        expect(target.account, 'primary');
        expect(target.withAccount('new').account, 'new');
      },
    );

    test(
      'ProviderDeviceSignInSession runs cli_login start, polls URLs, submits pending code, and approves',
      () async {
        final f = ProviderEditFixture()
          ..startResponse = {
            'session_id': 'cli-session-1',
            'flow': 'cli_login',
            'account': 'new',
            'expires_in': 900,
            'poll_interval': 1,
          }
          ..pollResponse = {
            'session_id': 'cli-session-1',
            'status': 'pending',
            'account': 'new',
            'auth_url': 'https://claude.ai/oauth/authorize?code=1',
            'callback_url': 'http://127.0.0.1:41234/callback',
            'cli_message': 'Paste code from browser',
          }
          ..submitResponse = {'ok': true, 'status': 'pending'};
        final mutations = <(String, Set<ProfileHealthMutation>)>[];
        f.server.addProfileMutationListener(
          (profile, kinds) => mutations.add((profile, kinds)),
        );
        final session = ProviderDeviceSignInSession(
          f.server.profile('personal'),
          const ProviderSignInTarget(
            id: 'claude-code',
            name: 'Claude Code',
            flow: ProviderSignInFlow.cliLogin,
            supportsAccounts: true,
            account: 'new',
          ),
        );
        addTearDown(session.dispose);

        await session.start();
        expect(session.pending, isTrue);
        expect(session.account, 'new');
        expect(session.authUrl, isNull);
        final startReq = f.requests.singleWhere(
          (r) => r.$1 == 'POST' && r.$2 == 'providers/oauth/claude-code/start',
        );
        expect(startReq.$4, {'profile': 'personal', 'account': 'new'});

        await session.poll();
        expect(
          session.authUrl,
          Uri.parse('https://claude.ai/oauth/authorize?code=1'),
        );
        expect(
          session.callbackUrl,
          Uri.parse('http://127.0.0.1:41234/callback'),
        );
        expect(session.cliMessage, 'Paste code from browser');

        // Submit code returns ok:true + status:pending for cli_login.
        expect(await session.submitCallback('paste-code-99'), isTrue);
        expect(session.pending, isTrue);
        expect(session.canSubmit, isTrue);
        expect(f.submits.single.$3, {
          'session_id': 'cli-session-1',
          'code': 'paste-code-99',
        });

        // Next poll approves and notifies providerAccess health mutation.
        f.pollResponse = {
          'session_id': 'cli-session-1',
          'status': 'approved',
          'account': 'new',
        };
        await session.poll();
        expect(session.status, ProviderDeviceStatus.approved);
        expect(session.pending, isFalse);
        expect(mutations, hasLength(1));
        expect(mutations.single.$2, {ProfileHealthMutation.providerAccess});
      },
    );

    test(
      'cli_login rejects mismatched start flow and cancels returned session',
      () async {
        final f = ProviderEditFixture(); // returns flow: device_code
        final session = ProviderDeviceSignInSession(
          f.server.profile('personal'),
          const ProviderSignInTarget(
            id: 'claude-code',
            name: 'Claude Code',
            flow: ProviderSignInFlow.cliLogin,
          ),
        );
        addTearDown(session.dispose);

        await session.start();
        expect(session.session, isNull);
        expect(session.unknownStart, isTrue);
        expect(f.cancelled, ['owned-session']);
      },
    );

    testWidgets(
      'H3: cli_login automatically resumes polling after submit returns pending without manual poll()',
      (tester) async {
        final f = ProviderEditFixture()
          ..startResponse = {
            'session_id': 'cli-session-auto',
            'flow': 'cli_login',
            'account': 'primary',
            'expires_in': 900,
            'poll_interval': 2,
          }
          ..pollResponse = {
            'session_id': 'cli-session-auto',
            'status': 'pending',
            'account': 'primary',
            'cli_message': 'Paste code from browser',
          }
          ..submitResponse = {'ok': true, 'status': 'pending'};
        final mutations = <(String, Set<ProfileHealthMutation>)>[];
        f.server.addProfileMutationListener(
          (profile, kinds) => mutations.add((profile, kinds)),
        );
        final session = ProviderDeviceSignInSession(
          f.server.profile('personal'),
          const ProviderSignInTarget(
            id: 'claude-code',
            name: 'Claude Code',
            flow: ProviderSignInFlow.cliLogin,
          ),
        );
        addTearDown(session.dispose);

        await session.start();
        expect(session.pending, isTrue);

        // Submit CLI code -> stock Hermes returns pending. Do NOT call poll() manually.
        expect(await session.submitCallback('cli-code-42'), isTrue);
        expect(session.pending, isTrue);
        expect(session.submitting, isFalse);
        final pollsBeforeTimer = f.polls;

        // Next automatic poll tick approves the session.
        f.pollResponse = {
          'session_id': 'cli-session-auto',
          'status': 'approved',
          'account': 'primary',
        };
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();

        expect(f.polls, greaterThan(pollsBeforeTimer));
        expect(session.status, ProviderDeviceStatus.approved);
        expect(session.pending, isFalse);
        expect(mutations, hasLength(1));
        expect(mutations.single.$2, {ProfileHealthMutation.providerAccess});
      },
    );
  });
}

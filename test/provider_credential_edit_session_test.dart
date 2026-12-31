import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/provider_inventory.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/provider_credential_edit_session.dart';
import 'support/provider_edit_fixture.dart';

void main() {
  ProviderCredentialEditSession owner(
    ProviderEditFixture f, {
    bool isSet = false,
    DateTime Function()? clock,
  }) => ProviderCredentialEditSession(
    f.server.profile('personal'),
    key: 'EXAMPLE_API_KEY',
    isSet: isSet,
    clock: clock,
  );
  for (final hold in ['membership', 'physical mutation']) {
    test(
      'retirement during held $hold preserves zero credential writes',
      () async {
        final f = ProviderEditFixture();
        final gate = Completer<void>();
        if (hold == 'membership') {
          f.membershipGate = gate;
        } else {
          f.mutationGate = gate;
        }
        final edit = owner(f)..setDraft('synthetic-new-key');
        final result = edit.save(remove: false);
        await (hold == 'membership'
            ? f.membershipEntered.future
            : f.mutationEntered.future);
        edit.dispose();
        gate.complete();
        expect(await result, ProviderCredentialOutcome.retired);
        expect(f.envWrites, 0);
        expect(edit.draft, isEmpty);
      },
    );
  }
  test(
    'settled mutation timeout revokes same live command before delayed send',
    () async {
      final f = ProviderEditFixture()
        ..mutationGate = Completer<void>()
        ..timeoutMutation = true;
      final edit = owner(f)..setDraft('synthetic-new-key');
      addTearDown(edit.dispose);
      expect(await edit.save(remove: false), ProviderCredentialOutcome.failed);
      f.mutationGate!.complete();
      await f.mutationExited.future;
      expect(f.envWrites, 0);
      expect(edit.dirty, true);
    },
  );
  test(
    'dispatched save finishes after retirement without callback authority',
    () async {
      final f = ProviderEditFixture()..envWriteGate = Completer<void>();
      final edit = owner(f)..setDraft('synthetic-new-key');
      var notifications = 0;
      edit.addListener(() => notifications++);
      final result = edit.save(remove: false);
      await f.writeEntered.future;
      edit.dispose();
      final count = notifications;
      f.envWriteGate!.complete();
      expect(await result, ProviderCredentialOutcome.retired);
      expect((f.env['EXAMPLE_API_KEY'] as Map)['is_set'], true);
      expect(notifications, count);
    },
  );
  test(
    'unknown readback keeps draft and requires explicit fresh review before resend',
    () async {
      final f = ProviderEditFixture()..apply = false;
      final edit = owner(f)..setDraft('synthetic-new-key');
      addTearDown(edit.dispose);
      expect(
        await edit.save(remove: false),
        ProviderCredentialOutcome.uncertain,
      );
      expect(await edit.save(remove: false), ProviderCredentialOutcome.blocked);
      expect(f.envWrites, 1);
      await edit.review();
      expect(f.envWrites, 1);
      expect(edit.draft, 'synthetic-new-key');
      f.apply = true;
      expect(await edit.save(remove: false), ProviderCredentialOutcome.saved);
      expect(f.envWrites, 2);
    },
  );
  test(
    'fresh changed ownership and stored-state conflicts never mutate',
    () async {
      final f = ProviderEditFixture();
      final edit = owner(f)..setDraft('synthetic-new-key');
      addTearDown(edit.dispose);
      (f.env['EXAMPLE_API_KEY'] as Map)['is_set'] = true;
      expect(await edit.save(remove: false), ProviderCredentialOutcome.failed);
      expect(edit.reviewRequired, true);
      expect(f.envWrites, 0);
      await edit.review();
      (f.env['EXAMPLE_API_KEY'] as Map)['channel_managed'] = true;
      expect(await edit.save(remove: false), ProviderCredentialOutcome.failed);
      expect(f.envWrites, 0);
    },
  );
  test(
    'removal uses strict DELETE body and requires exact key acknowledgement',
    () async {
      final f = ProviderEditFixture();
      (f.env['EXAMPLE_API_KEY'] as Map)['is_set'] = true;
      final edit = owner(f, isSet: true);
      addTearDown(edit.dispose);
      expect(await edit.save(remove: true), ProviderCredentialOutcome.removed);
      final wire = f.requests.singleWhere((r) => r.$1 == 'DELETE');
      expect(wire.$3, {'profile': 'personal'});
      expect(wire.$4, {'key': 'EXAMPLE_API_KEY', 'profile': 'personal'});
      expect(edit.isSet, false);
    },
  );
  test('wrong key acknowledgement cannot confirm a credential save', () async {
    final f = ProviderEditFixture()..wrongKey = true;
    final edit = owner(f)..setDraft('synthetic-new-key');
    addTearDown(edit.dispose);
    expect(await edit.save(remove: false), ProviderCredentialOutcome.uncertain);
    expect(edit.dirty, true);
  });

  test('environment field decodes whitelisted metadata and discards previews', () {
    final field = ProviderEnvironmentField.fromWire('OPENAI_API_KEY', {
      'is_set': true,
      'channel_managed': false,
      'category': 'provider',
      'provider_label': 'OpenAI',
      'description': '  OpenAI API key for GPT models  ',
      'url': 'https://platform.openai.com/api-keys',
      'is_password': true,
      'redacted_value': 'sk-***1234',
    });
    expect(field.label, 'OpenAI');
    expect(field.description, 'OpenAI API key for GPT models');
    expect(field.url, Uri.parse('https://platform.openai.com/api-keys'));
    expect(field.isPassword, isTrue);

    final invalidUrl = ProviderEnvironmentField.fromWire('OPENAI_BASE_URL', {
      'is_set': false,
      'channel_managed': false,
      'category': 'provider',
      'provider_label': 'OpenAI',
      'url': 'javascript:alert(1)',
      'is_password': false,
    });
    expect(invalidUrl.url, isNull);
    expect(invalidUrl.isPassword, isFalse);
  });

  test('testDraft classifies valid, invalid, unreachable, unsupported and malformed responses', () async {
    final f = ProviderEditFixture();
    Map<String, dynamic> response = {
      'ok': true,
      'reachable': true,
      'message': '',
    };
    f.validateOverride = (method, path, query, body) async {
      expect(method, 'POST');
      expect(query, {'profile': 'personal'});
      expect(body, {
        'key': 'EXAMPLE_API_KEY',
        'value': 'sk-test-value',
        'profile': 'personal',
      });
      return response;
    };
    final now = DateTime.utc(2026, 12, 31, 6, 30, 15);
    final edit = owner(f, clock: () => now)..setDraft('  sk-test-value  ');
    addTearDown(edit.dispose);

    final valid = await edit.testDraft();
    expect(valid?.status, ProviderCredentialVerificationStatus.valid);
    expect(valid?.checkedAt, now);
    expect(edit.verification?.status, ProviderCredentialVerificationStatus.valid);

    response = {
      'ok': false,
      'reachable': true,
      'message': 'That API key was rejected.',
    };
    final invalid = await edit.testDraft();
    expect(invalid?.status, ProviderCredentialVerificationStatus.invalid);
    expect(invalid?.message, 'That API key was rejected.');

    response = {
      'ok': false,
      'reachable': false,
      'message': 'Could not reach the provider to verify the key.',
    };
    final unreachable = await edit.testDraft();
    expect(unreachable?.status, ProviderCredentialVerificationStatus.unreachable);

    response = {'ok': true, 'reachable': false, 'message': ''};
    final unsupported = await edit.testDraft();
    expect(unsupported?.status, ProviderCredentialVerificationStatus.unsupported);

    response = {'ok': 'yes'};
    final malformed = await edit.testDraft();
    expect(malformed?.status, ProviderCredentialVerificationStatus.failed);
  });

  test('testDraft maps HTTP 404/405 to unsupported, network errors to unreachable, and never echoes secret', () async {
    final f = ProviderEditFixture();
    Object? nextError;
    f.validateOverride = (method, path, query, body) async {
      if (nextError case final error?) throw error;
      return {
        'ok': false,
        'reachable': true,
        'message': 'Rejected secret sk-sensitive-token-999',
      };
    };
    final edit = owner(f)..setDraft('sk-sensitive-token-999');
    addTearDown(edit.dispose);

    final sanitized = await edit.testDraft();
    expect(sanitized?.status, ProviderCredentialVerificationStatus.invalid);
    expect(sanitized?.message, isNot(contains('sk-sensitive-token-999')));

    nextError = const DashboardHttpException(404, 'providers/validate');
    expect(
      (await edit.testDraft())?.status,
      ProviderCredentialVerificationStatus.unsupported,
    );

    nextError = const SocketException('Network down');
    expect(
      (await edit.testDraft())?.status,
      ProviderCredentialVerificationStatus.unreachable,
    );
  });

  test('editing draft, saving, or disposing retires an in-flight verification', () async {
    final f = ProviderEditFixture();
    var gate = Completer<Map<String, dynamic>>();
    f.validateOverride = (method, path, query, body) => gate.future;
    final edit = owner(f)..setDraft('first-draft');
    addTearDown(edit.dispose);

    // Editing the draft invalidates an in-flight verification.
    final first = edit.testDraft();
    expect(edit.testing, isTrue);
    expect(edit.canTest, isFalse);
    edit.setDraft('second-draft');
    expect(edit.testing, isFalse);
    expect(edit.verification, isNull);
    gate.complete({'ok': true, 'reachable': true, 'message': ''});
    expect(await first, isNull);
    expect(edit.verification, isNull);

    // Saving retires an in-flight verification without blocking save.
    gate = Completer<Map<String, dynamic>>();
    final second = edit.testDraft();
    expect(edit.testing, isTrue);
    expect(edit.canSave, isTrue);
    final saveResult = await edit.save(remove: false);
    expect(saveResult, ProviderCredentialOutcome.saved);
    gate.complete({'ok': false, 'reachable': true, 'message': 'Late error'});
    expect(await second, isNull);
    expect(edit.verification, isNull);

    // Disposing retires an in-flight verification without notifying listeners.
    final edit2 = owner(f)..setDraft('third-draft');
    gate = Completer<Map<String, dynamic>>();
    var notifications = 0;
    edit2.addListener(() => notifications++);
    final third = edit2.testDraft();
    final beforeDispose = notifications;
    edit2.dispose();
    gate.complete({'ok': true, 'reachable': true, 'message': ''});
    expect(await third, isNull);
    expect(notifications, beforeDispose);
  });
}

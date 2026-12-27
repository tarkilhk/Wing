import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:wing/core/models/model_choice.dart';
import 'package:wing/core/models/model_selection_preferences.dart';
import 'package:wing/core/services/app_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Storage platform;
  late AppPreferences owner;
  late SharedPreferences prefs;

  Future<void> open(Map<String, Object> initial) async {
    SharedPreferences.resetStatic();
    platform = _Storage(initial);
    SharedPreferencesStorePlatform.instance = platform;
    prefs = await SharedPreferences.getInstance();
    owner = AppPreferences(prefs);
  }

  tearDown(() {
    owner.dispose();
    SharedPreferences.setMockInitialValues({});
  });

  test('absent storage initializes empty and supports favorite/recent/reset FIFO', () async {
    await open({});
    final channel = owner.modelSelectionPreferences;
    expect(channel.value.validity, ModelSelectionPreferencesValidity.valid);
    expect(channel.value.canEdit, isTrue);
    expect(channel.value.display, ModelSelectionPreferences.empty());
    expect(channel.value.error, isNull);

    expect(
      await owner.resetModelSelectionPreferences(),
      ModelSelectionPreferencesSaveOutcome.unchanged,
    );

    expect(
      await owner.toggleFavoriteModel('openai-codex', 'gpt-6-astra'),
      ModelSelectionPreferencesSaveOutcome.saved,
    );
    expect(
      await owner.recordRecentModel('openrouter', 'claude-sonnet'),
      ModelSelectionPreferencesSaveOutcome.saved,
    );
    expect(
      await owner.recordRecentModel('openrouter', 'claude-sonnet'),
      ModelSelectionPreferencesSaveOutcome.unchanged,
    );

    const targetChoice = ModelChoice(
      provider: 'openai-codex',
      model: 'gpt-6-astra',
    );
    final confirmed = channel.value.confirmed!;
    expect(confirmed.favorites.any((r) => r.matches(targetChoice)), isTrue);
    expect(confirmed.recents, [
      const ModelRouteKey(provider: 'openrouter', model: 'claude-sonnet'),
    ]);
    expect(
      prefs.containsKey(ModelSelectionPreferencesCodec.storageKey),
      isTrue,
    );

    expect(
      await owner.toggleFavoriteModel('openai-codex', 'gpt-6-astra'),
      ModelSelectionPreferencesSaveOutcome.saved,
    );
    expect(
      channel.value.confirmed!.favorites.any((r) => r.matches(targetChoice)),
      isFalse,
    );

    expect(
      await owner.resetModelSelectionPreferences(),
      ModelSelectionPreferencesSaveOutcome.saved,
    );
    expect(channel.value.confirmed, ModelSelectionPreferences.empty());
  });

  test('concurrent intents apply optimistically and settle in FIFO order', () async {
    await open({});
    final channel = owner.modelSelectionPreferences;
    platform.holdNextWrite = Completer<void>();

    final first = owner.toggleFavoriteModel('alpha', 'one');
    final second = owner.toggleFavoriteModel('beta', 'two');
    final third = owner.recordRecentModel('beta', 'two');

    expect(channel.value.busy, isTrue);
    expect(channel.value.display!.favorites, const [
      ModelRouteKey(provider: 'alpha', model: 'one'),
      ModelRouteKey(provider: 'beta', model: 'two'),
    ]);
    expect(channel.value.display!.recents, const [
      ModelRouteKey(provider: 'beta', model: 'two'),
    ]);

    platform.holdNextWrite!.complete();
    expect(await Future.wait([first, second, third]), [
      ModelSelectionPreferencesSaveOutcome.saved,
      ModelSelectionPreferencesSaveOutcome.saved,
      ModelSelectionPreferencesSaveOutcome.saved,
    ]);
    expect(channel.value.busy, isFalse);
    expect(channel.value.confirmed!.favorites, const [
      ModelRouteKey(provider: 'alpha', model: 'one'),
      ModelRouteKey(provider: 'beta', model: 'two'),
    ]);
    expect(channel.value.confirmed!.recents, const [
      ModelRouteKey(provider: 'beta', model: 'two'),
    ]);
  });

  test('failed write restores previous value and reports retryable error', () async {
    await open({});
    await owner.toggleFavoriteModel('alpha', 'one');
    platform.failWrites = true;

    final outcome = await owner.toggleFavoriteModel('beta', 'two');
    expect(outcome, ModelSelectionPreferencesSaveOutcome.failedRestored);
    final fact = owner.modelSelectionPreferences.value;
    expect(fact.validity, ModelSelectionPreferencesValidity.valid);
    expect(fact.canEdit, isTrue);
    expect(fact.confirmed!.favorites, const [
      ModelRouteKey(provider: 'alpha', model: 'one'),
    ]);
    expect(fact.error, isNotNull);
  });

  test('unverified rollback blocks writes until reload succeeds', () async {
    await open({});
    await owner.toggleFavoriteModel('alpha', 'one');
    platform.failWrites = true;
    platform.failRestoration = true;

    final outcome = await owner.toggleFavoriteModel('beta', 'two');
    expect(outcome, ModelSelectionPreferencesSaveOutcome.failedUnverified);
    expect(
      owner.modelSelectionPreferences.value.validity,
      ModelSelectionPreferencesValidity.unverified,
    );
    expect(owner.modelSelectionPreferences.value.canEdit, isFalse);

    expect(
      await owner.recordRecentModel('alpha', 'one'),
      ModelSelectionPreferencesSaveOutcome.blocked,
    );

    platform.failWrites = false;
    platform.failRestoration = false;
    await owner.reload();
    expect(
      owner.modelSelectionPreferences.value.validity,
      ModelSelectionPreferencesValidity.valid,
    );
    expect(owner.modelSelectionPreferences.value.canEdit, isTrue);
    expect(owner.modelSelectionPreferences.value.error, isNull);
  });

  test('malformed storage blocks edits until explicit reset repairs it', () async {
    await open({ModelSelectionPreferencesCodec.storageKey: '{"bad": true}'});
    final fact = owner.modelSelectionPreferences.value;
    expect(fact.validity, ModelSelectionPreferencesValidity.invalid);
    expect(fact.canEdit, isFalse);
    expect(fact.display, isNull);
    expect(fact.error, isNotNull);

    expect(
      await owner.toggleFavoriteModel('alpha', 'one'),
      ModelSelectionPreferencesSaveOutcome.blocked,
    );
    expect(
      await owner.recordRecentModel('alpha', 'one'),
      ModelSelectionPreferencesSaveOutcome.blocked,
    );
    expect(
      await owner.resetModelSelectionPreferences(),
      ModelSelectionPreferencesSaveOutcome.saved,
    );
    expect(
      owner.modelSelectionPreferences.value.validity,
      ModelSelectionPreferencesValidity.valid,
    );
    expect(
      owner.modelSelectionPreferences.value.confirmed,
      ModelSelectionPreferences.empty(),
    );
  });

  test('disposed owner retires writes and excludes preferences from backup snapshot', () async {
    await open({});
    await owner.toggleFavoriteModel('alpha', 'one');
    final snapshot = await owner.exportBackupSnapshot(connectionIds: const []);
    expect(snapshot.explicitlyPresent, isEmpty);

    owner.dispose();
    expect(
      await owner.toggleFavoriteModel('alpha', 'one'),
      ModelSelectionPreferencesSaveOutcome.retired,
    );
    expect(
      await owner.recordRecentModel('alpha', 'one'),
      ModelSelectionPreferencesSaveOutcome.retired,
    );
    expect(
      await owner.resetModelSelectionPreferences(),
      ModelSelectionPreferencesSaveOutcome.retired,
    );
  });
}

class _Storage extends InMemorySharedPreferencesStore {
  _Storage(Map<String, Object> initial)
    : super.withData({
        for (final entry in initial.entries)
          'flutter.${entry.key}': entry.value,
      });

  bool failWrites = false;
  bool failRestoration = false;
  Completer<void>? holdNextWrite;
  var _failedOnce = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (holdNextWrite case final gate?) {
      holdNextWrite = null;
      await gate.future;
    }
    if (failWrites && !_failedOnce) {
      _failedOnce = true;
      return false;
    }
    if (failRestoration && _failedOnce) {
      return false;
    }
    return super.setValue(valueType, key, value);
  }

  @override
  Future<bool> remove(String key) {
    if (failRestoration) return Future.value(false);
    return super.remove(key);
  }
}

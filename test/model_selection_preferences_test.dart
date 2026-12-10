import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/model_choice.dart';
import 'package:wing/core/models/model_selection_preferences.dart';

void main() {
  const routeA = ModelRouteKey(provider: 'openai-codex', model: 'gpt-6-astra');
  const routeB = ModelRouteKey(provider: 'openrouter', model: 'gpt-6-astra');
  const choiceA = ModelChoice(provider: 'openai-codex', model: 'gpt-6-astra');
  const choiceB = ModelChoice(provider: 'openrouter', model: 'gpt-6-astra');

  group('ModelRouteKey', () {
    test('preserves exact provider and model identity', () {
      expect(ModelRouteKey.fromChoice(choiceA), routeA);
      expect(ModelRouteKey.fromChoice(choiceA).hashCode, routeA.hashCode);
      expect(routeA.matches(choiceA), isTrue);
      expect(routeA.matches(choiceB), isFalse);
      expect(routeA, isNot(routeB));
      expect(ModelRouteKey.fromJson(routeA.toJson()), routeA);
    });

    test('rejects malformed or blank route JSON', () {
      for (final bad in <Object?>[
        null,
        'openai/gpt-6',
        <String, Object?>{},
        {'provider': 'openai'},
        {'provider': 'openai', 'model': 'gpt-6', 'extra': true},
        {'provider': '', 'model': 'gpt-6'},
        {'provider': '   ', 'model': 'gpt-6'},
        {'provider': 'openai', 'model': ' '},
        {'provider': 1, 'model': 'gpt-6'},
        {'provider': 'openai', 'model': true},
      ]) {
        expect(
          () => ModelRouteKey.fromJson(bad),
          throwsFormatException,
          reason: 'Expected FormatException for $bad',
        );
      }
    });
  });

  group('ModelSelectionPreferences', () {
    test('empty defaults are immutable and detached', () {
      final prefs = ModelSelectionPreferences.empty();
      expect(prefs.favorites, isEmpty);
      expect(prefs.recents, isEmpty);
      expect(prefs.isFavorite('openai-codex', 'gpt-6-astra'), isFalse);
      expect(() => prefs.favorites.add(routeA), throwsUnsupportedError);
      expect(() => prefs.recents.add(routeA), throwsUnsupportedError);
    });

    test('toggleFavorite adds, removes, preserves route identity, and caps at 50', () {
      var prefs = ModelSelectionPreferences.empty();
      prefs = prefs.apply(ModelSelectionPreferenceIntent.toggleFavorite(routeA));
      expect(prefs.isFavorite(routeA.provider, routeA.model), isTrue);
      expect(prefs.isFavorite(routeB.provider, routeB.model), isFalse);

      prefs = prefs.apply(ModelSelectionPreferenceIntent.toggleFavorite(routeB));
      expect(prefs.favorites, [routeA, routeB]);

      prefs = prefs.apply(ModelSelectionPreferenceIntent.toggleFavorite(routeA));
      expect(prefs.favorites, [routeB]);

      for (var i = 0; i < ModelSelectionPreferences.maxFavorites + 5; i++) {
        prefs = prefs.apply(
          ModelSelectionPreferenceIntent.toggleFavorite(
            ModelRouteKey(provider: 'p', model: 'm-$i'),
          ),
        );
      }
      expect(prefs.favorites, hasLength(ModelSelectionPreferences.maxFavorites));
      expect(
        prefs.favorites.last,
        const ModelRouteKey(provider: 'p', model: 'm-54'),
      );
    });

    test('recordRecent keeps MRU order, deduplicates, and caps at 5', () {
      var prefs = ModelSelectionPreferences.empty();
      for (var i = 0; i < 7; i++) {
        prefs = prefs.apply(
          ModelSelectionPreferenceIntent.recordRecent(
            ModelRouteKey(provider: 'p', model: 'm-$i'),
          ),
        );
      }
      expect(prefs.recents, [
        const ModelRouteKey(provider: 'p', model: 'm-6'),
        const ModelRouteKey(provider: 'p', model: 'm-5'),
        const ModelRouteKey(provider: 'p', model: 'm-4'),
        const ModelRouteKey(provider: 'p', model: 'm-3'),
        const ModelRouteKey(provider: 'p', model: 'm-2'),
      ]);

      prefs = prefs.apply(
        ModelSelectionPreferenceIntent.recordRecent(
          const ModelRouteKey(provider: 'p', model: 'm-3'),
        ),
      );
      expect(prefs.recents.first, const ModelRouteKey(provider: 'p', model: 'm-3'));
      expect(prefs.recents, hasLength(ModelSelectionPreferences.maxRecents));
    });

    test('reset clears both favorites and recents', () {
      final populated = ModelSelectionPreferences(
        favorites: const [routeA],
        recents: const [routeB],
      );
      expect(
        populated.apply(const ModelSelectionPreferenceIntent.reset()),
        ModelSelectionPreferences.empty(),
      );
    });

    test('rejects invalid intent routes and invalid constructor inputs', () {
      expect(
        () => ModelSelectionPreferenceIntent.toggleFavorite(
          const ModelRouteKey(provider: '', model: 'm'),
        ),
        throwsFormatException,
      );
      expect(
        () => ModelSelectionPreferenceIntent.recordRecent(
          const ModelRouteKey(provider: 'p', model: '  '),
        ),
        throwsFormatException,
      );
      expect(
        () => ModelSelectionPreferences(
          favorites: const [routeA, routeA],
          recents: const [],
        ),
        throwsFormatException,
      );
      expect(
        () => ModelSelectionPreferences(
          favorites: const [],
          recents: [
            for (var i = 0; i < ModelSelectionPreferences.maxRecents + 1; i++)
              ModelRouteKey(provider: 'p', model: 'm-$i'),
          ],
        ),
        throwsFormatException,
      );
    });
  });

  group('ModelSelectionPreferencesCodec', () {
    test('uses canonical storage key and round-trips valid payloads', () {
      expect(
        ModelSelectionPreferencesCodec.storageKey,
        'model_selection_preferences_v1',
      );
      expect(
        ModelSelectionPreferencesCodec.decode(null),
        ModelSelectionPreferences.empty(),
      );
      final prefs = ModelSelectionPreferences(
        favorites: const [routeA, routeB],
        recents: const [routeB],
      );
      final decoded = ModelSelectionPreferencesCodec.decode(
        jsonEncode(prefs.toJson()),
      );
      expect(decoded, prefs);
      expect(decoded.hashCode, prefs.hashCode);
    });

    test('rejects malformed, duplicate, and oversized payloads', () {
      final tooManyFavorites = jsonEncode({
        'favorites': [
          for (var i = 0; i < ModelSelectionPreferences.maxFavorites + 1; i++)
            {'provider': 'p', 'model': 'm-$i'},
        ],
        'recents': const <Object>[],
      });
      final tooManyRecents = jsonEncode({
        'favorites': const <Object>[],
        'recents': [
          for (var i = 0; i < ModelSelectionPreferences.maxRecents + 1; i++)
            {'provider': 'p', 'model': 'm-$i'},
        ],
      });
      final duplicateFavorites = jsonEncode({
        'favorites': [routeA.toJson(), routeA.toJson()],
        'recents': const <Object>[],
      });
      final duplicateRecents = jsonEncode({
        'favorites': const <Object>[],
        'recents': [routeB.toJson(), routeB.toJson()],
      });
      final oversizedPayload = jsonEncode({
        'favorites': [
          {'provider': 'p', 'model': 'x' * (ModelSelectionPreferencesCodec.maxPayloadBytes + 1)},
        ],
        'recents': const <Object>[],
      });

      for (final bad in <Object>[
        42,
        true,
        'not json',
        '{}',
        '{"favorites": []}',
        '{"favorites": [], "recents": [], "extra": []}',
        '{"favorites": "nope", "recents": []}',
        '{"favorites": [{"provider": "", "model": "m"}], "recents": []}',
        tooManyFavorites,
        tooManyRecents,
        duplicateFavorites,
        duplicateRecents,
        oversizedPayload,
      ]) {
        expect(
          () => ModelSelectionPreferencesCodec.decode(bad),
          throwsFormatException,
          reason: 'Expected FormatException for $bad',
        );
      }
    });
  });

  test('ModelSelectionPreferencesFact exposes canEdit and value equality', () {
    final valid = ModelSelectionPreferencesFact(
      validity: ModelSelectionPreferencesValidity.valid,
      confirmed: ModelSelectionPreferences.empty(),
      display: ModelSelectionPreferences.empty(),
      busy: false,
      error: null,
    );
    final same = ModelSelectionPreferencesFact(
      validity: ModelSelectionPreferencesValidity.valid,
      confirmed: ModelSelectionPreferences.empty(),
      display: ModelSelectionPreferences.empty(),
      busy: false,
      error: null,
    );
    const invalid = ModelSelectionPreferencesFact(
      validity: ModelSelectionPreferencesValidity.invalid,
      confirmed: null,
      display: null,
      busy: false,
      error: 'Invalid',
    );
    expect(valid, same);
    expect(valid.hashCode, same.hashCode);
    expect(valid.canEdit, isTrue);
    expect(invalid.canEdit, isFalse);
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/model_choice.dart';
import 'package:wing/core/models/model_selection_preferences.dart';

void main() {
  const routeA = ModelRouteKey(provider: 'openai-codex', model: 'gpt-6-astra');
  const routeB = ModelRouteKey(provider: 'openrouter', model: 'gpt-6-astra');

  group('ModelRouteKey', () {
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
    test('toggleFavorite adds, removes, preserves route identity, and caps at 50', () {
      var prefs = ModelSelectionPreferences.empty();
      prefs = prefs.apply(ModelSelectionPreferenceIntent.toggleFavorite(routeA));
      final choiceA = ModelChoice(
        provider: routeA.provider,
        model: routeA.model,
      );
      final choiceB = ModelChoice(
        provider: routeB.provider,
        model: routeB.model,
      );
      expect(prefs.favorites.any((r) => r.matches(choiceA)), isTrue);
      expect(prefs.favorites.any((r) => r.matches(choiceB)), isFalse);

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
}

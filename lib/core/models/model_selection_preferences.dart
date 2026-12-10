import 'dart:convert';

import 'model_choice.dart';

/// Canonical provider+model route identity for device-local quick access.
class ModelRouteKey {
  const ModelRouteKey({required this.provider, required this.model});

  factory ModelRouteKey.fromChoice(ModelChoice choice) =>
      ModelRouteKey(provider: choice.provider, model: choice.model);

  factory ModelRouteKey.fromJson(Object? raw) {
    const keys = {'provider', 'model'};
    if (raw is! Map ||
        raw.length != keys.length ||
        raw.keys.any((key) => !keys.contains(key))) {
      throw const FormatException('Invalid model route key');
    }
    final provider = raw['provider'];
    final model = raw['model'];
    if (provider is! String ||
        provider.trim().isEmpty ||
        model is! String ||
        model.trim().isEmpty) {
      throw const FormatException('Invalid model route key values');
    }
    return ModelRouteKey(provider: provider, model: model);
  }

  final String provider;
  final String model;

  bool get isValid => provider.trim().isNotEmpty && model.trim().isNotEmpty;

  bool matches(ModelChoice choice) =>
      choice.provider == provider && choice.model == model;

  Map<String, Object> toJson() => {'provider': provider, 'model': model};

  @override
  bool operator ==(Object other) =>
      other is ModelRouteKey &&
      provider == other.provider &&
      model == other.model;

  @override
  int get hashCode => Object.hash(provider, model);

  @override
  String toString() => 'ModelRouteKey($provider, $model)';
}

enum ModelSelectionPreferenceOperation { toggleFavorite, recordRecent, reset }

enum ModelSelectionPreferencesValidity { valid, invalid, unverified }

enum ModelSelectionPreferencesSaveOutcome {
  saved,
  unchanged,
  failedRestored,
  failedUnverified,
  blocked,
  retired,
}

/// Typed command family for device-local model favorites and recents.
class ModelSelectionPreferenceIntent {
  ModelSelectionPreferenceIntent.toggleFavorite(ModelRouteKey route)
    : operation = ModelSelectionPreferenceOperation.toggleFavorite,
      route = route {
    if (!route.isValid) {
      throw const FormatException('Invalid model route key');
    }
  }

  ModelSelectionPreferenceIntent.recordRecent(ModelRouteKey route)
    : operation = ModelSelectionPreferenceOperation.recordRecent,
      route = route {
    if (!route.isValid) {
      throw const FormatException('Invalid model route key');
    }
  }

  const ModelSelectionPreferenceIntent.reset()
    : operation = ModelSelectionPreferenceOperation.reset,
      route = null;

  final ModelSelectionPreferenceOperation operation;
  final ModelRouteKey? route;
}

/// Immutable device-local favorites and recents for model pickers.
class ModelSelectionPreferences {
  static const int maxRecents = 5;
  static const int maxFavorites = 50;

  ModelSelectionPreferences({
    required Iterable<ModelRouteKey> favorites,
    required Iterable<ModelRouteKey> recents,
  }) : favorites = List.unmodifiable(favorites),
       recents = List.unmodifiable(recents) {
    if (this.favorites.length > maxFavorites ||
        this.recents.length > maxRecents) {
      throw const FormatException('Model selection preferences exceed limit');
    }
    if (this.favorites.any((route) => !route.isValid) ||
        this.recents.any((route) => !route.isValid)) {
      throw const FormatException('Invalid model route in preferences');
    }
    if (this.favorites.toSet().length != this.favorites.length ||
        this.recents.toSet().length != this.recents.length) {
      throw const FormatException('Duplicate model route in preferences');
    }
  }

  factory ModelSelectionPreferences.empty() =>
      ModelSelectionPreferences(favorites: const [], recents: const []);

  final List<ModelRouteKey> favorites;
  final List<ModelRouteKey> recents;

  bool isFavorite(String provider, String model) => favorites.any(
    (route) => route.provider == provider && route.model == model,
  );

  ModelSelectionPreferences apply(ModelSelectionPreferenceIntent intent) {
    switch (intent.operation) {
      case ModelSelectionPreferenceOperation.reset:
        return ModelSelectionPreferences.empty();
      case ModelSelectionPreferenceOperation.toggleFavorite:
        final target = intent.route!;
        final next = List<ModelRouteKey>.of(favorites);
        if (!next.remove(target)) {
          next.add(target);
          if (next.length > maxFavorites) {
            next.removeRange(0, next.length - maxFavorites);
          }
        }
        return ModelSelectionPreferences(favorites: next, recents: recents);
      case ModelSelectionPreferenceOperation.recordRecent:
        final target = intent.route!;
        final next = List<ModelRouteKey>.of(recents)
          ..remove(target)
          ..insert(0, target);
        if (next.length > maxRecents) {
          next.removeRange(maxRecents, next.length);
        }
        return ModelSelectionPreferences(favorites: favorites, recents: next);
    }
  }

  Map<String, Object> toJson() => {
    'favorites': favorites.map((route) => route.toJson()).toList(),
    'recents': recents.map((route) => route.toJson()).toList(),
  };

  @override
  bool operator ==(Object other) =>
      other is ModelSelectionPreferences &&
      _sameList(favorites, other.favorites) &&
      _sameList(recents, other.recents);

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(favorites), Object.hashAll(recents));

  static bool _sameList<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Strict codec for device-local model selection preferences.
class ModelSelectionPreferencesCodec {
  static const String storageKey = 'model_selection_preferences_v1';
  static const int maxPayloadBytes = 64 * 1024;

  static ModelSelectionPreferences decode(Object? raw) {
    if (raw == null) return ModelSelectionPreferences.empty();
    if (raw is! String) {
      throw const FormatException('Model selection preferences must be JSON');
    }
    if (raw.length > maxPayloadBytes) {
      throw const FormatException(
        'Model selection preferences payload is too large',
      );
    }
    final Object? value;
    try {
      value = jsonDecode(raw);
    } catch (_) {
      throw const FormatException('Model selection preferences is invalid');
    }
    const keys = {'favorites', 'recents'};
    if (value is! Map ||
        value.length != keys.length ||
        value.keys.any((key) => !keys.contains(key))) {
      throw const FormatException('Invalid model selection preferences schema');
    }
    final map = value;
    List<ModelRouteKey> routes(String key, int limit) {
      final list = map[key];
      if (list is! List || list.length > limit) {
        throw const FormatException('Invalid model selection route list');
      }
      final decoded = [for (final item in list) ModelRouteKey.fromJson(item)];
      if (decoded.toSet().length != decoded.length) {
        throw const FormatException('Duplicate model route in preferences');
      }
      return decoded;
    }

    return ModelSelectionPreferences(
      favorites: routes('favorites', ModelSelectionPreferences.maxFavorites),
      recents: routes('recents', ModelSelectionPreferences.maxRecents),
    );
  }
}

class ModelSelectionPreferencesFact {
  const ModelSelectionPreferencesFact({
    required this.validity,
    required this.confirmed,
    required this.display,
    required this.busy,
    required this.error,
  });

  final ModelSelectionPreferencesValidity validity;
  final ModelSelectionPreferences? confirmed;
  final ModelSelectionPreferences? display;
  final bool busy;
  final String? error;

  bool get canEdit => validity == ModelSelectionPreferencesValidity.valid;

  @override
  bool operator ==(Object other) =>
      other is ModelSelectionPreferencesFact &&
      validity == other.validity &&
      confirmed == other.confirmed &&
      display == other.display &&
      busy == other.busy &&
      error == other.error;

  @override
  int get hashCode => Object.hash(validity, confirmed, display, busy, error);
}

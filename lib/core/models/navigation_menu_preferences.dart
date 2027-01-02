import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Device-owned customization for Wing's primary navigation drawer and rail.
///
/// Pure model using canonical destination IDs (`AppDestination.name`) so
/// `AppPreferences` and portable backups stay decoupled from widgets.
///
/// Essential destinations ([pinnedIds]: `chats`, `connections`, `settings`)
/// always remain visible so the user can never lock themselves out of chatting,
/// switching servers, or restoring hidden menu entries. Hiding a destination
/// only hides its menu shortcut; deep links, notifications, and approvals still
/// route normally.
@immutable
class NavigationMenuConfig {
  const NavigationMenuConfig._({
    required this.order,
    required this.hidden,
  });

  factory NavigationMenuConfig({
    Iterable<String> order = defaultOrder,
    Iterable<String> hidden = const {},
  }) {
    final normalizedOrder = _normalizeOrder(order);
    final normalizedHidden = Set<String>.unmodifiable({
      for (final id in hidden)
        if (knownIds.contains(id) && !pinnedIds.contains(id)) id,
    });
    return NavigationMenuConfig._(
      order: normalizedOrder,
      hidden: normalizedHidden,
    );
  }

  factory NavigationMenuConfig.defaults() => const NavigationMenuConfig._(
    order: defaultOrder,
    hidden: <String>{},
  );

  static const int schemaVersion = 1;
  static const Set<String> _allowedKeys = {'v', 'order', 'hidden'};

  static const List<String> defaultOrder = [
    'chats',
    'activity',
    'library',
    'routines',
    'bots',
    'groups',
    'connections',
    'settings',
    'administration',
    'health',
    'analytics',
  ];

  static const Set<String> knownIds = {
    'chats',
    'activity',
    'library',
    'routines',
    'bots',
    'groups',
    'connections',
    'settings',
    'administration',
    'health',
    'analytics',
  };

  /// Essential destinations that cannot be hidden.
  static const Set<String> pinnedIds = {'chats', 'connections', 'settings'};

  static int sectionOfId(String id) => switch (id) {
    'chats' ||
    'activity' ||
    'library' ||
    'routines' ||
    'bots' ||
    'groups' => 0,
    'connections' || 'settings' => 1,
    _ => 2,
  };

  static bool isPinnedId(String id) => pinnedIds.contains(id);

  final List<String> order;
  final Set<String> hidden;

  bool isHidden(String id) => !pinnedIds.contains(id) && hidden.contains(id);

  bool isVisible(String id) => !isHidden(id);

  bool get isDefault => hidden.isEmpty && listEquals(order, defaultOrder);

  List<String> idsInSection(int section) => [
    for (final id in order)
      if (sectionOfId(id) == section) id,
  ];

  List<T> orderedAll<T>(Iterable<T> items, String Function(T) idOf) {
    final byId = <String, T>{for (final item in items) idOf(item): item};
    final result = <T>[];
    for (final id in order) {
      final item = byId.remove(id);
      if (item != null) result.add(item);
    }
    for (final item in items) {
      final id = idOf(item);
      if (byId.remove(id) != null) result.add(item);
    }
    return result;
  }

  List<T> visibleOrdered<T>(Iterable<T> items, String Function(T) idOf) => [
    for (final item in orderedAll(items, idOf))
      if (isVisible(idOf(item))) item,
  ];

  NavigationMenuConfig withVisible(String id, bool visible) {
    if (!knownIds.contains(id) || pinnedIds.contains(id)) return this;
    final nextHidden = Set<String>.of(hidden);
    if (visible) {
      nextHidden.remove(id);
    } else {
      nextHidden.add(id);
    }
    return NavigationMenuConfig(order: order, hidden: nextHidden);
  }

  /// Moves the item at [oldIndex] within [section] to final index [targetIndex].
  NavigationMenuConfig moveInSection(
    int section,
    int oldIndex,
    int targetIndex,
  ) {
    final sectionIds = idsInSection(section);
    if (oldIndex < 0 ||
        oldIndex >= sectionIds.length ||
        targetIndex < 0 ||
        targetIndex >= sectionIds.length ||
        targetIndex == oldIndex) {
      return this;
    }
    final moved = sectionIds.removeAt(oldIndex);
    sectionIds.insert(targetIndex, moved);
    final nextOrder = <String>[
      for (var s = 0; s <= 2; s++)
        ...(s == section ? sectionIds : idsInSection(s)),
    ];
    return NavigationMenuConfig(order: nextOrder, hidden: hidden);
  }

  /// Empty string encodes the default layout cleanly for storage & backups.
  String encode() {
    if (isDefault) return '';
    return jsonEncode({
      'v': schemaVersion,
      'order': order,
      'hidden': [
        for (final id in order)
          if (hidden.contains(id)) id,
      ],
    });
  }

  /// Strict schema validator used by `AppPreferencesSchema`.
  /// Accepts only `''` (defaults) or a canonical v1 JSON payload containing
  /// exact keys `{v, order, hidden}`, all known destination IDs in valid
  /// section order, and no unknown or pinned hidden entries.
  static bool isValidEncoded(Object? raw) {
    if (raw is! String) return false;
    if (raw.isEmpty) return true;
    return tryDecode(raw) != null;
  }

  static NavigationMenuConfig? tryDecode(String raw) {
    if (raw.isEmpty) return NavigationMenuConfig.defaults();
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    final keys = decoded.keys.map((k) => k.toString()).toSet();
    if (!setEquals(keys, _allowedKeys)) return null;
    if (decoded['v'] != schemaVersion) return null;
    final rawOrder = decoded['order'];
    final rawHidden = decoded['hidden'];
    if (rawOrder is! List || rawHidden is! List) return null;
    if (rawOrder.length != knownIds.length) return null;

    final orderList = <String>[];
    final seenOrder = <String>{};
    var maxSection = 0;
    for (final item in rawOrder) {
      if (item is! String || !knownIds.contains(item) || !seenOrder.add(item)) {
        return null;
      }
      final section = sectionOfId(item);
      if (section < maxSection) return null;
      maxSection = section;
      orderList.add(item);
    }
    if (seenOrder.length != knownIds.length) return null;

    final hiddenSet = <String>{};
    for (final item in rawHidden) {
      if (item is! String ||
          !knownIds.contains(item) ||
          pinnedIds.contains(item) ||
          !hiddenSet.add(item)) {
        return null;
      }
    }
    return NavigationMenuConfig._(
      order: List<String>.unmodifiable(orderList),
      hidden: Set<String>.unmodifiable(hiddenSet),
    );
  }

  static List<String> _normalizeOrder(Iterable<String> input) {
    final buckets = <int, List<String>>{0: [], 1: [], 2: []};
    final seen = <String>{};
    for (final id in input) {
      if (!knownIds.contains(id) || !seen.add(id)) continue;
      buckets[sectionOfId(id)]!.add(id);
    }
    for (final id in defaultOrder) {
      if (seen.add(id)) {
        buckets[sectionOfId(id)]!.add(id);
      }
    }
    return List<String>.unmodifiable([
      ...buckets[0]!,
      ...buckets[1]!,
      ...buckets[2]!,
    ]);
  }

  @override
  bool operator ==(Object other) =>
      other is NavigationMenuConfig &&
      listEquals(order, other.order) &&
      setEquals(hidden, other.hidden);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(order),
    Object.hashAll(hidden.toList()..sort()),
  );
}

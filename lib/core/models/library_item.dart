import 'chat_output.dart';

enum LibraryFilter { all, image, file, link }

/// Immutable summary of a known recent chat eligible for library indexing.
final class LibraryChatSummary {
  const LibraryChatSummary({
    required this.profileName,
    required this.sessionId,
    required this.title,
    required this.updatedAt,
    this.isDefaultProfile = false,
  });

  final String profileName;
  final String sessionId;
  final String title;
  final DateTime updatedAt;
  final bool isDefaultProfile;

  (String, String) get chatKey => (profileName, sessionId);
}

/// Immutable agent profile entry exposed for library filtering.
final class LibraryProfileSummary {
  const LibraryProfileSummary({
    required this.profileName,
    this.isDefaultProfile = false,
  });

  final String profileName;
  final bool isDefaultProfile;
}

/// Immutable cross-chat library item extracted from a saved or cached chat.
final class LibraryItem {
  const LibraryItem({
    required this.output,
    required this.profileName,
    required this.sessionId,
    required this.chatTitle,
    required this.updatedAt,
    this.isDefaultProfile = false,
  });

  final ChatOutput output;
  final String profileName;
  final String sessionId;
  final String chatTitle;
  final DateTime updatedAt;
  final bool isDefaultProfile;

  /// Stable identity key across refreshes.
  (String, String, String) get identityKey =>
      (profileName, sessionId, output.target);

  /// Short uppercase extension/type badge for Studio file and link rows.
  String get extensionBadge {
    if (output.kind == ChatOutputKind.link) return 'URL';
    final candidate = output.path ?? output.label;
    final clean = candidate.split(RegExp(r'[?#]')).first;
    final leaf =
        clean.split(RegExp(r'[\\/]')).where((part) => part.isNotEmpty).lastOrNull ??
        '';
    final dot = leaf.lastIndexOf('.');
    if (dot > 0 && dot < leaf.length - 1) {
      final extension = leaf.substring(dot + 1).toUpperCase();
      return extension.length <= 5 ? extension : extension.substring(0, 5);
    }
    return output.kind == ChatOutputKind.image ? 'IMG' : 'FILE';
  }
}

/// Counts by library filter category.
final class LibraryCounts {
  const LibraryCounts({
    required this.all,
    required this.image,
    required this.file,
    required this.link,
  });

  final int all;
  final int image;
  final int file;
  final int link;

  int forFilter(LibraryFilter filter) => switch (filter) {
    LibraryFilter.all => all,
    LibraryFilter.image => image,
    LibraryFilter.file => file,
    LibraryFilter.link => link,
  };
}

/// Immutable observation published by `WorkspaceLibrarySession`.
final class WorkspaceLibraryObservation {
  WorkspaceLibraryObservation({
    required Iterable<LibraryItem> items,
    required this.indexedChatCount,
    required this.totalKnownChatCount,
    required this.profileCount,
    required this.loading,
    required this.refreshing,
    required this.failedChatCount,
    this.error,
    Iterable<LibraryProfileSummary> profiles = const [],
  }) : items = List.unmodifiable(items),
       profiles = List.unmodifiable(profiles);

  final List<LibraryItem> items;
  final int indexedChatCount;
  final int totalKnownChatCount;
  final int profileCount;
  final bool loading;
  final bool refreshing;
  final int failedChatCount;
  final String? error;
  final List<LibraryProfileSummary> profiles;

  LibraryCounts get counts => countsFor(items);

  static LibraryCounts countsFor(Iterable<LibraryItem> items) {
    var image = 0;
    var file = 0;
    var link = 0;
    for (final item in items) {
      switch (item.output.kind) {
        case ChatOutputKind.image:
          image++;
        case ChatOutputKind.file:
          file++;
        case ChatOutputKind.link:
          link++;
      }
    }
    return LibraryCounts(
      all: image + file + link,
      image: image,
      file: file,
      link: link,
    );
  }

  List<LibraryItem> filtered({
    LibraryFilter filter = LibraryFilter.all,
    String? profileName,
    String query = '',
  }) {
    final normalizedProfile = profileName?.trim();
    final hasProfile =
        normalizedProfile != null && normalizedProfile.isNotEmpty;
    final normalizedQuery = query.trim().toLowerCase();
    final hasQuery = normalizedQuery.isNotEmpty;

    return items.where((item) {
      if (hasProfile && item.profileName != normalizedProfile) {
        return false;
      }
      if (filter != LibraryFilter.all) {
        final expected = switch (filter) {
          LibraryFilter.all => null,
          LibraryFilter.image => ChatOutputKind.image,
          LibraryFilter.file => ChatOutputKind.file,
          LibraryFilter.link => ChatOutputKind.link,
        };
        if (item.output.kind != expected) return false;
      }
      if (hasQuery) {
        final matchesLabel = item.output.label.toLowerCase().contains(
          normalizedQuery,
        );
        final matchesTarget = item.output.target.toLowerCase().contains(
          normalizedQuery,
        );
        final matchesChat = item.chatTitle.toLowerCase().contains(
          normalizedQuery,
        );
        final matchesProfile = item.profileName.toLowerCase().contains(
          normalizedQuery,
        );
        if (!matchesLabel && !matchesTarget && !matchesChat && !matchesProfile) {
          return false;
        }
      }
      return true;
    }).toList();
  }
}

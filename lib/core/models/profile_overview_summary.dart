import 'package:flutter/foundation.dart';

import 'app_connections.dart';

/// Destinations are identities; their display labels never select wire reads.
enum ProfileOverviewDestination {
  models('Models and reasoning'),
  identity('Identity'),
  memory('Memory'),
  behavior('Behavior'),
  skills('Skills and tools'),
  skillHub('Skill Hub'),
  plugins('Agent plugins'),
  access('Connections'),
  connectors('MCP connectors');

  const ProfileOverviewDestination(this.label);
  final String label;
}

/// Passive brand identity projected for the Connections showcase on
/// Administration. The view renders it with `ConnectionBrandMark` without
/// touching wire or cache records.
@immutable
class ProfileOverviewConnectionBadge {
  const ProfileOverviewConnectionBadge({
    required this.id,
    required this.label,
    required this.kind,
  });

  final String id;
  final String label;
  final AppConnectionKind kind;
}

sealed class OverviewTextPart {
  const OverviewTextPart();
}

final class OverviewLiteral extends OverviewTextPart {
  const OverviewLiteral(this.value);
  final String value;
}

final class OverviewInteger extends OverviewTextPart {
  const OverviewInteger(this.value);
  final int value;
}

final class OverviewCheckedTime extends OverviewTextPart {
  const OverviewCheckedTime(this.value);
  final DateTime value;
}

/// Passive text with localization inputs preserved until rendering. No wire
/// records, mutable observations or controller state escape through this DTO.
class OverviewText {
  OverviewText.parts(Iterable<OverviewTextPart> parts)
    : parts = List.unmodifiable(parts);
  OverviewText(String value)
    : parts = List.unmodifiable([OverviewLiteral(value)]);
  final List<OverviewTextPart> parts;

  OverviewText followedBy(OverviewText other) =>
      OverviewText.parts([...parts, ...other.parts]);

  String render({
    required String Function(int) integer,
    required String Function(DateTime) checkedTime,
  }) => parts
      .map(
        (part) => switch (part) {
          OverviewLiteral(:final value) => value,
          OverviewInteger(:final value) => integer(value),
          OverviewCheckedTime(:final value) => checkedTime(value),
        },
      )
      .join();
}

class ProfileOverviewRow {
  const ProfileOverviewRow({
    required this.destination,
    required this.summary,
    this.attention,
    this.loading = false,
  });
  final ProfileOverviewDestination destination;
  final OverviewText summary;
  final String? attention;
  final bool loading;
}

class ProfileOverviewSummary {
  ProfileOverviewSummary({
    required this.modelTitle,
    required this.modelMetadata,
    required this.modelAttention,
    required Map<ProfileOverviewDestination, ProfileOverviewRow> rows,
    Iterable<ProfileOverviewConnectionBadge> connectionBadges = const [],
    this.modelLoading = false,
    this.modelMetadataLoading = false,
  }) : rows = Map.unmodifiable(rows),
       connectionBadges = List.unmodifiable(connectionBadges);
  final String modelTitle;
  final OverviewText modelMetadata;
  final String? modelAttention;
  final Map<ProfileOverviewDestination, ProfileOverviewRow> rows;
  final List<ProfileOverviewConnectionBadge> connectionBadges;
  final bool modelLoading;
  final bool modelMetadataLoading;
}

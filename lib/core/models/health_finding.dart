import 'hermes_profile.dart';

enum AdministrationHealthStatus { healthy, warning, failure, unknown }

class AdministrationHealthFinding {
  const AdministrationHealthFinding({
    required this.title,
    required this.detail,
    required this.status,
    this.destination,
    this.checkedAt,
    this.readFailed = false,
  });
  final String title, detail;
  final AdministrationHealthStatus status;
  final String? destination;
  final DateTime? checkedAt;
  final bool readFailed;
}

/// An explicit access check remains attached to its captured workspace.
class AdministrationProfileHealthObservation {
  const AdministrationProfileHealthObservation(this.scope, this.finding);
  final WorkspaceScope scope;
  final AdministrationHealthFinding? finding;
}

enum AdministrationConfigurationSeverity { error, warning }

class AdministrationConfigurationIssue {
  const AdministrationConfigurationIssue._(
    this.severity,
    this.message,
    this.hint,
  );

  final AdministrationConfigurationSeverity severity;
  final String message, hint;

  static List<AdministrationConfigurationIssue> readList(Object? rows) {
    if (rows is! List) {
      throw const FormatException('Missing configuration issues');
    }
    return List.unmodifiable(
      rows.map((row) {
        if (row case {
          'severity': final String severity,
          'message': final String message,
          'hint': final String hint,
        } when message.trim().isNotEmpty) {
          final level = switch (severity) {
            'error' => AdministrationConfigurationSeverity.error,
            'warning' => AdministrationConfigurationSeverity.warning,
            _ => throw const FormatException('Invalid configuration severity'),
          };
          return AdministrationConfigurationIssue._(level, message, hint);
        }
        throw const FormatException('Invalid configuration issue');
      }),
    );
  }
}

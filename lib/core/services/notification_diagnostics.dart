import 'completion_diagnostics.dart';
import 'connection_diagnostics.dart';

enum NotificationOperation { startup, open, openChat, openRoom }

enum NotificationPhase {
  nativeInitialization,
  decode,
  loadConnections,
  resolveOwner,
  restoreJournal,
  openAttempt,
  routeHandoff,
}

enum NotificationSettlementPhase {
  journalRead,
  updateNative,
  journalNative,
  journalDismissal,
  acknowledgeDismissal,
}

enum NotificationSettlementOutcome { failed, recovered }

/// Times one boundary in an opt-in capture. Returning from a handoff or
/// attempt is deliberately distinct from rendering a route or loading history.
Future<T> measureNotificationPhase<T>(
  NotificationOperation operation,
  NotificationPhase phase,
  Future<T> Function() work, {
  int? attempt,
}) async {
  final started = CompletionDiagnostics.start();
  try {
    final result = await work();
    if (CompletionDiagnostics.enabled) {
      CompletionDiagnostics.finish(
        'notification.${operation.name}.${phase.name}.returned',
        started,
      );
    }
    return result;
  } catch (_) {
    if (CompletionDiagnostics.enabled) {
      CompletionDiagnostics.finish(
        'notification.${operation.name}.${phase.name}.failed',
        started,
      );
    }
    recordNotificationFailure(operation, phase, attempt: attempt);
    rethrow;
  }
}

void recordNotificationFailure(
  NotificationOperation operation,
  NotificationPhase phase, {
  int? attempt,
}) => logConnectionDiagnostic(
  'notification.workflow',
  details: {
    'operation': operation.name,
    'stage': phase.name,
    'outcome': 'failed',
    'attempt': ?attempt,
  },
);

void recordNotificationSettlement(
  NotificationSettlementPhase phase,
  NotificationSettlementOutcome outcome,
) => logConnectionDiagnostic(
  'notification.settlement',
  details: {'stage': phase.name, 'outcome': outcome.name},
);

Future<void> measureNotificationSettlement(
  NotificationSettlementPhase phase,
  Future<void> Function() work,
) => measureNotificationSettlementPhases({phase}, work);

Future<T> measureNotificationSettlementPhases<T>(
  Set<NotificationSettlementPhase> phases,
  Future<T> Function() work,
) async {
  if (!CompletionDiagnostics.enabled || phases.isEmpty) return work();
  final started = CompletionDiagnostics.start();
  var outcome = 'failed';
  try {
    final result = await work();
    outcome = 'returned';
    return result;
  } finally {
    for (final phase in phases) {
      CompletionDiagnostics.finish(
        'notification.settlement.${phase.name}.$outcome',
        started,
      );
    }
  }
}

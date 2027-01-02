import 'model_choice.dart';

enum ChatFastMode {
  normal,
  fast,
  ultrafast;

  bool get enabled => this != normal;
  static ChatFastMode fromValue(Object? value) {
    for (final mode in values) {
      if (mode.name == value) return mode;
    }
    throw const FormatException('Invalid stock fast-mode observation');
  }
}

/// The per-chat model, reasoning and fast values chosen in the picker.
class ChatIntelligenceSelection {
  final ModelChoice choice;
  final String reasoningEffort;
  final ChatFastMode fastMode;
  final bool useProfileDefault;
  final bool effortExplicitlyEdited;

  /// Carry the staged reasoning level (or adopt [next]'s configured effort when
  /// effort has not been explicitly edited) and constrain Fast to the new route.
  ChatIntelligenceSelection withChoice(ModelChoice next) =>
      ChatIntelligenceSelection(
        choice: next,
        reasoningEffort:
            !effortExplicitlyEdited &&
                next.controls?.configuredEffort != null &&
                (next.controls?.reasoningChoices.contains(
                      next.controls!.configuredEffort,
                    ) ??
                    true)
            ? next.controls!.configuredEffort!
            : reasoningEffort,
        fastMode: next.controls?.fast != true
            ? ChatFastMode.normal
            : fastMode == ChatFastMode.ultrafast &&
                  next.controls?.ultrafast != true
            ? ChatFastMode.fast
            : fastMode,
        effortExplicitlyEdited: effortExplicitlyEdited,
      );

  const ChatIntelligenceSelection({
    required this.choice,
    required this.reasoningEffort,
    required this.fastMode,
    this.useProfileDefault = false,
    this.effortExplicitlyEdited = false,
  });
}

/// A deferred model switch that tripped a server selection guard at the turn
/// boundary and needs explicit user confirmation with its bound token.
class PendingIntelligenceConfirmation {
  final String runtimeId;
  final String token;
  final String message;
  final Map<String, dynamic> payload;
  final String targetModel;
  final String targetProvider;
  final String? reasoningEffort;
  final String? committedModel;
  final String? committedProvider;

  PendingIntelligenceConfirmation({
    required this.runtimeId,
    required this.token,
    required this.message,
    required Map<String, dynamic> payload,
    required this.targetModel,
    required this.targetProvider,
    this.reasoningEffort,
    this.committedModel,
    this.committedProvider,
  }) : payload = Map<String, dynamic>.unmodifiable(payload);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PendingIntelligenceConfirmation &&
          other.runtimeId == runtimeId &&
          other.token == token &&
          other.message == message &&
          other.targetModel == targetModel &&
          other.targetProvider == targetProvider &&
          other.reasoningEffort == reasoningEffort &&
          other.committedModel == committedModel &&
          other.committedProvider == committedProvider;

  @override
  int get hashCode => Object.hash(
    runtimeId,
    token,
    message,
    targetModel,
    targetProvider,
    reasoningEffort,
    committedModel,
    committedProvider,
  );
}

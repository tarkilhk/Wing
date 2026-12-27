final Stopwatch _clarifyMonotonicStopwatch = Stopwatch()..start();

/// Monotonic clock used to anchor clarify countdowns without wall-clock skew.
Duration clarifyMonotonicNow() => _clarifyMonotonicStopwatch.elapsed;

/// A clarification prompt keyed by Hermes' server-owned JSON-RPC request ID.
///
/// The `clarify` server request accepts these params, plus `session_id`:
///
/// * Single: `{"question": ..., "choices": [...], "multi_select": ...}`
/// * Batch: `{"questions": [{"qid": ..., "question": ..., "choices": [...], "multi_select": ...}]}`
/// The socket attaches the frame's `id` as `request_id` for the UI.
///
/// Batch responses must echo the per-question `qid` back as `question_id` so
/// `clarify.lock` can lock each answer independently.
class GatewayClarifyRequest {
  final String requestId;

  /// The per-question id inside a batch `questions[]` payload. Null for the
  /// flat single-question shape.
  final String? questionId;
  final String question;
  final List<String> choices;
  final bool multiSelect;

  /// Server epoch seconds when the prompt opened and when it expires.
  final double? createdAt;
  final double? deadlineAt;

  /// Seconds remaining as of snapshot receipt, anchored to [receivedAt].
  final double? remainingS;

  /// Total gateway wait timeout in seconds, if advertised.
  final int? timeoutS;

  /// True when an earlier owner asked this clarify question before a restart.
  final bool restored;

  /// Local monotonic timestamp captured on receipt to avoid wall-clock skew.
  final Duration? receivedAt;

  const GatewayClarifyRequest({
    required this.requestId,
    required this.question,
    required this.choices,
    required this.multiSelect,
    this.questionId,
    this.createdAt,
    this.deadlineAt,
    this.remainingS,
    this.timeoutS,
    this.restored = false,
    this.receivedAt,
  });

  bool get hasChoices => choices.isNotEmpty;

  /// Remaining time until the prompt's deadline, anchored to the monotonic
  /// receipt timestamp [receivedAt] whenever [remainingS] or [timeoutS] is
  /// present. Returns `null` when the prompt carries no deadline metadata.
  Duration? remainingDuration({Duration? now}) {
    final anchorSeconds = remainingS ?? timeoutS?.toDouble();
    if (anchorSeconds != null) {
      final elapsed = receivedAt == null
          ? Duration.zero
          : (now ?? clarifyMonotonicNow()) - receivedAt!;
      final leftMs = (anchorSeconds * 1000).round() - elapsed.inMilliseconds;
      return leftMs <= 0 ? Duration.zero : Duration(milliseconds: leftMs);
    }
    if (deadlineAt != null) {
      final nowEpochS = DateTime.now().millisecondsSinceEpoch / 1000.0;
      final leftMs = ((deadlineAt! - nowEpochS) * 1000).round();
      return leftMs <= 0 ? Duration.zero : Duration(milliseconds: leftMs);
    }
    return null;
  }

  /// Encodes a staged answer in Hermes' choice order, with custom text last.
  /// For a single choice, nonempty custom text takes precedence.
  String answer({
    required int? selectedIndex,
    required Iterable<int> selectedIndices,
    required String customText,
  }) {
    final custom = customText.trim();
    if (!multiSelect) {
      if (custom.isNotEmpty) return custom;
      return selectedIndex == null ? '' : choices[selectedIndex];
    }

    final ordered = selectedIndices.toList()..sort();
    final parts = [
      for (final index in ordered) choices[index],
      if (custom.isNotEmpty) custom,
    ];
    return parts.join(', ');
  }

  /// Parses a normalized `clarify` request into zero or more prompts.
  ///
  /// Batch payloads expand to one prompt per question (each carrying its own
  /// `questionId`); flat payloads expand to a single prompt with no
  /// `questionId`. Questions missing a usable `qid` in a batch are dropped,
  /// since the gateway cannot correlate an answer without one.
  static List<GatewayClarifyRequest> fromEventDataList(
    Map<String, dynamic> data, {
    Duration? receivedAt,
  }) {
    final requestId = data['request_id']?.toString().trim() ?? '';
    if (requestId.isEmpty) return const [];

    final rawQuestions = data['questions'];
    if (rawQuestions is List) {
      final meta = _extractMetadata(data, receivedAt: receivedAt);
      final requests = <GatewayClarifyRequest>[];
      for (final rawQuestion in rawQuestions) {
        if (rawQuestion is! Map) continue;
        final qid = rawQuestion['qid']?.toString().trim() ?? '';
        if (qid.isEmpty) continue;
        final choices = _normalizeChoices(rawQuestion['choices']);
        requests.add(
          GatewayClarifyRequest(
            requestId: requestId,
            questionId: qid,
            question: _normalizeQuestion(rawQuestion['question']?.toString()),
            choices: choices,
            multiSelect:
                rawQuestion['multi_select'] == true && choices.isNotEmpty,
            createdAt: meta.createdAt,
            deadlineAt: meta.deadlineAt,
            remainingS: meta.remainingS,
            timeoutS: meta.timeoutS,
            restored: meta.restored,
            receivedAt: meta.receivedAt,
          ),
        );
      }
      return requests;
    }

    final flat = fromEventData(data, receivedAt: receivedAt);
    return flat == null ? const [] : [flat];
  }

  /// Parses the single-question request params with their attached request ID.
  static GatewayClarifyRequest? fromEventData(
    Map<String, dynamic> data, {
    Duration? receivedAt,
  }) {
    final requestId = data['request_id']?.toString().trim() ?? '';
    if (requestId.isEmpty) return null;

    final choices = _normalizeChoices(data['choices']);
    final question = _normalizeQuestion(data['question']?.toString());
    final meta = _extractMetadata(data, receivedAt: receivedAt);

    return GatewayClarifyRequest(
      requestId: requestId,
      question: question.isEmpty
          ? 'Hermes needs more information to continue.'
          : question,
      choices: choices,
      multiSelect: data['multi_select'] == true && choices.isNotEmpty,
      createdAt: meta.createdAt,
      deadlineAt: meta.deadlineAt,
      remainingS: meta.remainingS,
      timeoutS: meta.timeoutS,
      restored: meta.restored,
      receivedAt: meta.receivedAt,
    );
  }

  static ({
    double? createdAt,
    double? deadlineAt,
    double? remainingS,
    int? timeoutS,
    bool restored,
    Duration? receivedAt,
  })
  _extractMetadata(Map<String, dynamic> data, {Duration? receivedAt}) {
    final createdAt = _optionalDouble(data['created_at']);
    final deadlineAt = _optionalDouble(data['deadline_at']);
    final remainingS = _optionalDouble(data['remaining_s']);
    final timeoutS = _optionalInt(data['timeout_s']);
    final restored = data['restored'] == true;
    final hasTimer =
        remainingS != null || timeoutS != null || deadlineAt != null;
    return (
      createdAt: createdAt,
      deadlineAt: deadlineAt,
      remainingS: remainingS,
      timeoutS: timeoutS,
      restored: restored,
      receivedAt: receivedAt ?? (hasTimer ? clarifyMonotonicNow() : null),
    );
  }

  static double? _optionalDouble(Object? value) {
    if (value is num && value.isFinite) return value.toDouble();
    return null;
  }

  static int? _optionalInt(Object? value) {
    if (value is int && value >= 0) return value;
    if (value is num && value.isFinite && value >= 0) return value.round();
    return null;
  }

  static List<String> _normalizeChoices(Object? rawChoices) {
    if (rawChoices is! List) return const <String>[];
    return rawChoices
        .whereType<String>()
        .where(
          (choice) =>
              choice.trim().isNotEmpty &&
              choice.length <= 200 &&
              !choice.contains('\n') &&
              !choice.contains('\r'),
        )
        .toList(growable: false);
  }

  static String _normalizeQuestion(String? rawQuestion) =>
      rawQuestion?.trim() ?? '';
}

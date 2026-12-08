import 'answer_versions.dart';
import 'review_notice.dart';
import 'transcript_notice.dart';

bool isLocalTranscriptMessage(Map<String, dynamic> message) =>
    isLocalReviewMessage(message) ||
    message['_command_notice'] == true ||
    isLivePluginCard(message);

/// A committed event row without a durable history row ID yet.
bool isLivePluginCard(Map<String, dynamic> row) =>
    row['display_kind'] == TranscriptPluginCard.kind &&
    answerMessageId(row) == null;

/// Local feedback stays between its neighboring transcript rows when
/// authoritative history replaces live rows. It never counts toward pagination.
List<Map<String, dynamic>> retainLocalTranscriptMessages(
  List<Map<String, dynamic>> previous,
  List<Map<String, dynamic>> refreshed,
) {
  final result = refreshed
      .where((row) => !isLocalTranscriptMessage(row))
      .toList();
  int locate(Map<String, dynamic> row) {
    // Retained reply segments remain the same owned rows. Equal prose in two
    // segments must not move a notice to the earlier occurrence.
    final retained = result.indexWhere(
      (candidate) => identical(candidate, row),
    );
    if (retained >= 0) return retained;
    final card = TranscriptPluginCard.fromRow(row);
    if (card != null) {
      return result.indexWhere(
        (candidate) =>
            TranscriptPluginCard.fromRow(candidate)?.identity == card.identity,
      );
    }
    return result.indexWhere((candidate) {
      if (isLocalReviewMessage(row)) {
        return isLocalReviewMessage(candidate)
            ? candidate['_review_notice'] == row['_review_notice']
            : reviewMessageText(candidate) == reviewMessageText(row);
      }
      if (row['id'] != null) return candidate['id'] == row['id'];
      return candidate['role'] == row['role'] &&
          answerMessageText(candidate) == answerMessageText(row);
    });
  }

  for (var i = 0; i < previous.length; i++) {
    final local = previous[i];
    if (!isLocalTranscriptMessage(local)) continue;
    final liveCard = isLivePluginCard(local);
    if (liveCard && locate(local) >= 0) continue;
    if (isLocalReviewMessage(local) &&
        result.any(
          (row) =>
              !isLocalReviewMessage(row) &&
              reviewMessageText(row) == reviewMessageText(local),
        )) {
      continue;
    }
    int? insertion;
    for (var before = i - 1; before >= 0; before--) {
      final index = locate(previous[before]);
      if (index < 0) continue;
      insertion = index + 1;
      break;
    }
    if (insertion == null) {
      for (var after = i + 1; after < previous.length; after++) {
        final index = locate(previous[after]);
        if (index < 0) continue;
        insertion = index;
        break;
      }
    }
    result.insert(insertion ?? (liveCard ? result.length : 0), local);
  }
  return result;
}

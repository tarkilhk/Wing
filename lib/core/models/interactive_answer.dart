const wingCardsRestartMessage =
    'Restart the Hermes gateway to activate the updated cards API.';

class InteractiveAnswerLoadFailure implements Exception {
  const InteractiveAnswerLoadFailure(this.message);
  final String message;
}

/// A Wing plugin card references an immutable, content-addressed surface.
const wingAnswerCatalog = 'https://tarkilhk.github.io/Wing/catalogs/answers/v1';
final _answerId = RegExp(r'^ui_[a-f0-9]{40}$');

String? interactiveAnswerId(Object? attributes, String cardId) =>
    attributes is Map &&
        attributes.length == 1 &&
        attributes['id'] == cardId &&
        _answerId.hasMatch(cardId)
    ? cardId
    : null;

class InteractiveAnswer {
  const InteractiveAnswer(this.document, this.response);
  final Map<String, dynamic> document;
  final Map<String, dynamic>? response;

  factory InteractiveAnswer.fromJson(String id, Map<String, dynamic> data) {
    final document = data['document'];
    if (document is! Map<String, dynamic> ||
        document['version'] != '1.0' ||
        document['createSurface'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid interactive answer');
    }
    final body = document['createSurface'] as Map<String, dynamic>;
    if (body['surfaceId'] != id ||
        body['catalogId'] != wingAnswerCatalog ||
        body['components'] is! List ||
        (body['components'] as List).length > 48) {
      throw const FormatException('Unexpected answer identity or catalog');
    }
    return InteractiveAnswer(
      document,
      data['response'] as Map<String, dynamic>?,
    );
  }
}

/// A Wing plugin card references an immutable, content-addressed surface.
const wingAnswerCatalog = 'https://tarkilhk.github.io/Wing/catalogs/answers/v1';
const wingAnswerCatalogV2 =
    'https://tarkilhk.github.io/Wing/catalogs/answers/v2';
const wingAnswerCatalogs = {wingAnswerCatalog, wingAnswerCatalogV2};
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
        !wingAnswerCatalogs.contains(body['catalogId']) ||
        body['components'] is! List ||
        (body['components'] as List).length > 128) {
      throw const FormatException('Unexpected answer identity or catalog');
    }
    final Object? response = data['response'];
    if (response is! Map<String, dynamic>?) {
      throw const FormatException('Invalid interactive answer response');
    }
    return InteractiveAnswer(document, response);
  }
}

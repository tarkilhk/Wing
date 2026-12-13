import 'dart:async';

import 'package:a2ui_core/a2ui_core.dart';
import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:a2ui_flutter/basic_catalog.dart';
import 'package:flutter/material.dart';

import '../models/app_preferences.dart';
import '../models/interactive_answer.dart';
import '../services/connection_diagnostics.dart' show logConnectionDiagnostic;
import '../services/connection_manager.dart' show DashboardHttpException;
import '../services/web_preview.dart';
import '../theme/wing_theme.dart';
import 'studio_error.dart';
import 'studio_selection_tile.dart';
import 'web_link_scope.dart';

class InteractiveAnswerScope extends InheritedWidget {
  const InteractiveAnswerScope({
    super.key,
    required this.owner,
    required this.enabled,
    required this.read,
    required this.send,
    required super.child,
  });
  final Object owner;
  final bool enabled;
  final Future<InteractiveAnswer> Function(String id) read;
  final Future<void> Function(String id, Map<String, dynamic> event) send;
  static InteractiveAnswerScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<InteractiveAnswerScope>();
  @override
  bool updateShouldNotify(InteractiveAnswerScope oldWidget) =>
      owner != oldWidget.owner || enabled != oldWidget.enabled;
}

String? _checkHint(ComponentProps props) => [
  for (final result in props.validationResults)
    if (result.severity == 'warning' || result.severity == 'info')
      ?result.message,
].firstOrNull;

final _wingChoicePicker = ComponentImplementation(
  name: 'ChoicePicker',
  schema: BasicComponents.choicePicker.schema,
  allowedParents: BasicComponents.choicePicker.allowedParents,
  allowedChildren: BasicComponents.choicePicker.allowedChildren,
  builder: (context, node, props, buildChild) {
    if (props.string('displayStyle') == 'chips' ||
        (props.boolean('filterable') ?? false)) {
      return BasicComponents.choicePicker.builder(
        context,
        node,
        props,
        buildChild,
      );
    }
    final options = props.list('options').whereType<Map>();
    final selected = switch (props.value('value')) {
      final List<Object?> values => values.whereType<String>().toList(),
      final String value => [value],
      _ => const <String>[],
    };
    final binding = props.writable('value');
    final multiple = props.string('variant') == 'multipleSelection';
    final label = props.string('label') ?? '';
    final error = props.validationErrors.firstOrNull;
    final hint = _checkHint(props);
    final theme = Theme.of(context);
    final tiles = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (label.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(label, style: theme.textTheme.titleSmall),
          ),
        for (final option in options)
          if ((option['value'], ComponentProps.asString(option['label'])) case (
            final String id,
            final String optionLabel,
          ))
            if (multiple)
              StudioSelectionTile(
                title: Text(optionLabel),
                value: selected.contains(id),
                onChanged: binding == null
                    ? null
                    : (checked) {
                        binding.set([
                          for (final item in selected)
                            if (item != id) item,
                          if (checked) id,
                        ]);
                      },
              )
            else
              StudioRadioTile<String>(
                title: Text(optionLabel),
                value: id,
                enabled: binding != null,
              ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              error,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          )
        else if (hint != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(hint, style: theme.textTheme.bodySmall),
          ),
      ],
    );
    return multiple
        ? tiles
        : RadioGroup<String>(
            groupValue: selected.firstOrNull,
            onChanged: (id) {
              if (id != null) binding?.set([id]);
            },
            child: tiles,
          );
  },
);

final _answerCatalogV1 = CatalogImplementation(
  id: wingAnswerCatalog,
  protocolVersion: A2uiProtocolVersion.v1_0,
  definitions: BasicComponents.api.definitions,
  components: [BasicComponents.column, BasicComponents.text, _wingChoicePicker],
);

Future<void> _openSurfaceUrl(BuildContext context, Uri uri) async {
  final safe = externalWebLink(uri.toString());
  if (safe == null) {
    throw ArgumentError.value(uri, 'uri', 'Unsupported URL scheme');
  }
  if (context.mounted) {
    final destination = WebLinkScope.destinationOf(context);
    if (destination != null) {
      await openWebLink(safe, destination);
      return;
    }
  }
  await openWebLink(safe, WebLinkDestination.externalBrowser);
}

CatalogImplementation _answerCatalogV2(BuildContext context) =>
    CatalogImplementation(
      id: wingAnswerCatalogV2,
      protocolVersion: A2uiProtocolVersion.v1_0,
      definitions: BasicComponents.api.definitions,
      functions: BasicCatalog.v1_0(
        openUrl: (uri) => _openSurfaceUrl(context, uri),
      ).functions.values.toList(),
      components: [
        BasicComponents.column,
        BasicComponents.row,
        BasicComponents.list,
        BasicComponents.card,
        BasicComponents.tabs,
        BasicComponents.modal,
        BasicComponents.divider,
        BasicComponents.text,
        BasicComponents.icon,
        BasicComponents.image,
        BasicComponents.audioPlayer,
        BasicComponents.video,
        BasicComponents.textField,
        BasicComponents.checkBox,
        BasicComponents.slider,
        BasicComponents.dateTimeInput,
        BasicComponents.button,
        _wingChoicePicker,
      ],
    );

const _nonChoiceInputTypes = {
  'TextField',
  'CheckBox',
  'Slider',
  'DateTimeInput',
};

const _legacyHeadingPrefixes = <String, String>{
  'h1': '#',
  'h2': '##',
  'h3': '###',
  'h4': '####',
  'h5': '#####',
};

Map<String, dynamic> _normalizeDocumentForCatalog(
  Map<String, dynamic> document,
) {
  final copy = _cloneJsonMap(document);
  final createSurface = copy['createSurface'];
  if (createSurface is! Map<String, dynamic>) return copy;
  final components = createSurface['components'];
  if (components is! List) return copy;
  for (final component in components) {
    if (component is! Map<String, dynamic>) continue;
    if (component['component'] != 'Text') continue;
    final variant = component['variant'];
    if (variant is! String) continue;
    final hashes = _legacyHeadingPrefixes[variant];
    if (hashes == null) continue;
    component.remove('variant');
    final text = component['text'];
    if (text is String &&
        !text.contains('\n') &&
        !text.trimLeft().startsWith('#')) {
      component['text'] = '$hashes $text';
    }
  }
  return copy;
}

Map<String, dynamic> _cloneJsonMap(Map<Object?, Object?> source) => {
  for (final entry in source.entries)
    entry.key.toString(): _cloneJsonValue(entry.value),
};

Object? _cloneJsonValue(Object? value) => switch (value) {
  final Map<Object?, Object?> map => _cloneJsonMap(map),
  final List<Object?> list => [for (final item in list) _cloneJsonValue(item)],
  _ => value,
};

bool _hasAnswerInputs(SurfaceModel<ComponentImplementation> surface) {
  final answers = surface.dataModel.get('/answers');
  if (answers is Map && answers.isNotEmpty) return true;
  for (final component in surface.componentsModel.all) {
    final value = component.properties['value'];
    if (value is Map) {
      final path = value['@path'] ?? value['path'];
      if (path is String &&
          (path == '/answers' || path.startsWith('/answers/'))) {
        return true;
      }
    }
  }
  return false;
}

bool _hasSubmitButton(SurfaceModel<ComponentImplementation> surface) {
  for (final component in surface.componentsModel.all) {
    if (component.type != 'Button') continue;
    final action = component.properties['action'];
    if (action is! Map) continue;
    final event = action['event'];
    final name = event is Map ? event['name'] : action['name'];
    if (name == 'submit') return true;
  }
  return false;
}

bool _isChoiceOnlyForm(SurfaceModel<ComponentImplementation> surface) {
  var hasChoice = false;
  for (final component in surface.componentsModel.all) {
    if (_nonChoiceInputTypes.contains(component.type)) return false;
    if (component.type == 'ChoicePicker') hasChoice = true;
  }
  return hasChoice;
}

String? _validateSurface(
  SurfaceModel<ComponentImplementation> surface, {
  String? sourceComponentId,
}) {
  final answers = surface.dataModel.get('/answers');
  if (surface.defaultCatalog?.id == wingAnswerCatalog) {
    if (answers is! Map ||
        answers.isEmpty ||
        answers.values.any((v) => v is! List || v.isEmpty)) {
      return 'Choose an answer for each question.';
    }
    return null;
  }

  for (final component in surface.componentsModel.all) {
    if (component.type == 'Button' && component.id != sourceComponentId) {
      continue;
    }
    final rawChecks =
        component.properties['@checks'] ?? component.properties['checks'];
    if (rawChecks is! List || rawChecks.isEmpty) continue;
    final dataContext = ComponentContext(
      surface,
      component,
      onError: (_) {},
      onMissingData: (_) {},
    ).dataContext;
    for (final rawRule in rawChecks) {
      if (rawRule is! Map) continue;
      final condition = rawRule.containsKey('condition')
          ? rawRule['condition']
          : rawRule;
      final evaluated = dataContext.resolveDynamicValue(condition);
      final result = ValidationResult.fromEvaluation(evaluated);
      if (!result.valid && (result.severity ?? 'error') == 'error') {
        return 'Complete the required fields.';
      }
    }
  }

  if (_isChoiceOnlyForm(surface)) {
    if (answers is! Map ||
        answers.isEmpty ||
        answers.values.any((v) => v is! List || v.isEmpty)) {
      return 'Choose an answer for each question.';
    }
  }
  return null;
}

Map<String, dynamic>? _snapshotAnswers(
  SurfaceModel<ComponentImplementation> surface,
) {
  final raw = surface.dataModel.get('/answers');
  if (raw is! Map || raw.isEmpty) return null;
  return _cloneJsonMap(raw);
}

class InteractiveAnswerCard extends StatefulWidget {
  const InteractiveAnswerCard({
    super.key,
    required this.id,
    required this.summary,
  });
  final String id, summary;
  @override
  State<InteractiveAnswerCard> createState() => _InteractiveAnswerCardState();
}

class _InteractiveAnswerCardState extends State<InteractiveAnswerCard> {
  MessageProcessor<ComponentImplementation>? _processor;
  SurfaceModel<ComponentImplementation>? _surface;
  InteractiveAnswerScope? _scope;
  Map<String, dynamic>? _event;
  String? _error;
  bool _busy = true, _sent = false;
  int _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = InteractiveAnswerScope.maybeOf(context);
    if (scope?.owner != _scope?.owner) {
      _scope = scope;
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _error = null;
      _event = null;
      _sent = false;
      _surface = null;
    });
    _processor?.dispose();
    _processor = null;
    try {
      final answer = await _scope!.read(widget.id);
      if (!mounted || generation != _generation) return;
      final processor = _processor = MessageProcessor<ComponentImplementation>(
        catalogs: [_answerCatalogV1, _answerCatalogV2(context)],
        onAction: _handleSurfaceAction,
      );
      processor.processMessages([
        _normalizeDocumentForCatalog(answer.document),
      ]);
      final surface = processor.model.getSurface(widget.id);
      if (surface == null) {
        throw const FormatException('Missing answer surface');
      }
      final event = answer.response?['event'] as Map<String, dynamic>?;
      if (event != null) {
        final action = event['action'];
        final contextMap = action is Map ? action['context'] : null;
        final restored = contextMap is Map ? contextMap['answers'] : null;
        if (restored is Map) {
          final existing = surface.dataModel.get('/answers');
          surface.dataModel.set('/answers', <String, dynamic>{
            if (existing is Map) ..._cloneJsonMap(existing),
            ..._cloneJsonMap(restored),
          });
        }
      }
      setState(() {
        _surface = surface;
        _event = event;
        _sent = answer.response?['admission_id'] is String;
      });
    } catch (error, stackTrace) {
      logConnectionDiagnostic(
        'interactive_answer_load_failed',
        details: {
          if (error is DashboardHttpException) 'status_code': error.statusCode,
        },
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted && generation == _generation) {
        setState(() => _error = 'Could not load this answer.');
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  void _handleSurfaceAction(A2uiRendererAction action) {
    if (_busy || _sent || _event != null || _surface == null) return;
    if (action.surfaceId != widget.id) return;
    unawaited(_submit(surfaceAction: action));
  }

  Future<void> _submit({A2uiRendererAction? surfaceAction}) async {
    if (_busy || _sent || _surface == null) return;
    final surface = _surface!;
    late final Map<String, dynamic> event;
    if (_event != null) {
      event = _event!;
    } else {
      final actionName = surfaceAction?.name ?? 'submit';
      final sourceComponentId =
          surfaceAction != null && surfaceAction.sourceComponentId.isNotEmpty
          ? surfaceAction.sourceComponentId
          : 'root';
      if (actionName == 'submit') {
        final validationError = _validateSurface(
          surface,
          sourceComponentId: sourceComponentId,
        );
        if (validationError != null) {
          setState(() => _error = validationError);
          return;
        }
      }
      final answers = _snapshotAnswers(surface);
      final mergedContext = <String, dynamic>{
        if (surfaceAction != null) ..._cloneJsonMap(surfaceAction.context),
        if (answers != null)
          'answers': answers
        else if (actionName == 'submit' && _hasAnswerInputs(surface))
          'answers': <String, dynamic>{},
      };
      event = _event = ActionMessage(
        version: '1.0',
        action: A2uiRendererAction(
          name: actionName,
          surfaceId: widget.id,
          sourceComponentId: sourceComponentId,
          timestamp: surfaceAction?.timestamp ?? DateTime.now().toUtc(),
          context: mergedContext,
          userMessage: surfaceAction?.userMessage,
          catalogId: surfaceAction?.catalogId,
          metadata: surfaceAction?.metadata,
        ),
      ).toJson();
    }
    final generation = _generation;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _scope!.send(widget.id, event);
      if (mounted && generation == _generation) setState(() => _sent = true);
    } catch (error) {
      if (mounted && generation == _generation) {
        if (error is DashboardHttpException &&
            (error.statusCode == 400 || error.statusCode == 422)) {
          setState(() {
            _event = null;
            _error = error.serverMessage ?? 'Check your entries and try again.';
          });
        } else {
          setState(
            () => _error =
                'Could not confirm delivery. Retry to send these choices.',
          );
        }
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    ++_generation;
    _processor?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final surface = _surface;
    final showFooter =
        _busy ||
        _sent ||
        surface == null ||
        _event != null ||
        (_hasAnswerInputs(surface) && !_hasSubmitButton(surface));
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.summary,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (surface != null)
              ExcludeFocus(
                excluding: _busy || _event != null,
                child: AbsorbPointer(
                  absorbing: _busy || _event != null,
                  child: A2uiSurface(key: ObjectKey(surface), surface: surface),
                ),
              ),
            if (_error case final error?) StudioError(error),
            if (showFooter)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: _busy
                    ? Padding(
                        padding: const EdgeInsets.all(12),
                        child: SizedBox.square(
                          dimension: 24,
                          child: MediaQuery.disableAnimationsOf(context)
                              ? Icon(
                                  Icons.hourglass_empty,
                                  semanticLabel: surface == null
                                      ? 'Loading interactive answer'
                                      : 'Sending choices',
                                )
                              : CircularProgressIndicator(
                                  strokeWidth: 2,
                                  semanticsLabel: surface == null
                                      ? 'Loading interactive answer'
                                      : 'Sending choices',
                                ),
                        ),
                      )
                    : _sent
                    ? const Tooltip(
                        message: 'Choices sent',
                        child: Icon(Icons.check, semanticLabel: 'Choices sent'),
                      )
                    : StudioButtonPress(
                        child: IconButton(
                          tooltip: surface == null
                              ? 'Retry loading answer'
                              : _event == null
                              ? 'Send choices'
                              : 'Retry sending choices',
                          onPressed: surface == null ? _load : _submit,
                          icon: Icon(
                            surface == null || _event != null
                                ? Icons.refresh
                                : Icons.send_outlined,
                          ),
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}

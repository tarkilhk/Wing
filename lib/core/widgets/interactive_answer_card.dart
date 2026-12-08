import 'package:a2ui_core/a2ui_core.dart';
import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:a2ui_flutter/basic_catalog.dart';
import 'package:flutter/material.dart';

import '../models/interactive_answer.dart';
import 'studio_error.dart';
import 'studio_selection_tile.dart';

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

final _answerCatalog = CatalogImplementation(
  id: wingAnswerCatalog,
  protocolVersion: A2uiProtocolVersion.v1_0,
  definitions: BasicComponents.api.definitions,
  components: [
    BasicComponents.column,
    BasicComponents.text,
    ComponentImplementation(
      name: 'ChoicePicker',
      schema: BasicComponents.choicePicker.schema,
      builder: (context, node, props, buildChild) {
        final options = props.list('options').whereType<Map>();
        final selected = props.list('value').whereType<String>().toList();
        final binding = props.writable('value');
        final multiple = props.string('variant') == 'multipleSelection';
        final tiles = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                props.string('label') ?? '',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            for (final option in options)
              if ((option['value'], ComponentProps.asString(option['label']))
                  case (final String id, final String label))
                if (multiple)
                  StudioSelectionTile(
                    title: Text(label),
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
                    title: Text(label),
                    value: id,
                    enabled: binding != null,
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
    ),
  ],
);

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
        catalogs: [_answerCatalog],
      );
      processor.processMessages([answer.document]);
      final surface = processor.model.getSurface(widget.id);
      if (surface == null) {
        throw const FormatException('Missing answer surface');
      }
      final event = answer.response?['event'] as Map<String, dynamic>?;
      if (event != null) {
        surface.dataModel.set(
          '/answers',
          event['action']['context']['answers'],
        );
      }
      setState(() {
        _surface = surface;
        _event = event;
        _sent = answer.response?['admission_id'] is String;
      });
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(
          () => _error = error is InteractiveAnswerLoadFailure
              ? error.message
              : 'Could not load this answer.',
        );
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (_busy || _sent || _surface == null) return;
    final choices = _surface!.dataModel.get('/answers');
    if (choices is! Map ||
        choices.isEmpty ||
        choices.values.any((v) => v is! List || v.isEmpty)) {
      setState(() => _error = 'Choose an answer for each question.');
      return;
    }
    final event = _event ??= ActionMessage(
      version: '1.0',
      action: A2uiRendererAction(
        name: 'submit',
        surfaceId: widget.id,
        sourceComponentId: 'root',
        timestamp: DateTime.now().toUtc(),
        context: {'answers': choices},
      ),
    ).toJson();
    final generation = _generation;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _scope!.send(widget.id, event);
      if (mounted && generation == _generation) setState(() => _sent = true);
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(
          () => _error =
              'Could not confirm delivery. Retry to send these choices.',
        );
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
                  : IconButton(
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
          ],
        ),
      ),
    );
  }
}

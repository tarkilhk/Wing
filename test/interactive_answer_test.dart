import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/interactive_answer.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/models/transcript_message.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_diagnostics.dart'
    show connectionDiagnosticSink;
import 'package:wing/core/services/connection_manager.dart'
    show DashboardHttpException;
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/interactive_answer_card.dart';

import 'profile_connection_identity_test.dart' show identityTestConnection;
import 'support/composer_fixture.dart';
import 'support/profile_history_fixture.dart';
import 'support/wing_client_identity_fixture.dart';

const id = 'ui_0123456789abcdef0123456789abcdef01234567';

class _TestBrowser extends UrlLauncherPlatform {
  final launched = <(String, LaunchOptions)>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add((url, options));
    return true;
  }
}

Map<String, dynamic> _v2Surface({
  required List<Map<String, dynamic>> components,
  Map<String, dynamic>? dataModel,
}) => <String, dynamic>{
  'version': '1.0',
  'createSurface': {
    'surfaceId': id,
    'catalogId': wingAnswerCatalogV2,
    'components': components,
    'dataModel': ?dataModel,
  },
};

Widget _harness({
  required Future<InteractiveAnswer> Function(String id) read,
  required Future<void> Function(String id, Map<String, dynamic> event) send,
  String summary = 'Interactive card',
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
}) => MaterialApp(
  theme: wingTheme(brightness),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      child: InteractiveAnswerScope(
        owner: id,
        enabled: true,
        read: read,
        send: send,
        child: InteractiveAnswerCard(id: id, summary: summary),
      ),
    ),
  ),
);

final document = <String, dynamic>{
  'version': '1.0',
  'createSurface': {
    'surfaceId': id,
    'catalogId': wingAnswerCatalog,
    'components': [
      {
        'id': 'root',
        'component': 'Column',
        'children': ['cadence'],
      },
      {
        'id': 'cadence',
        'component': 'ChoicePicker',
        'label': 'Report cadence',
        'variant': 'mutuallyExclusive',
        'value': {'@path': '/answers/cadence'},
        'options': [
          {'label': 'Daily', 'value': 'daily'},
          {'label': 'Weekly', 'value': 'weekly'},
        ],
      },
    ],
    'dataModel': {
      'answers': {'cadence': <String>[]},
    },
  },
};

void main() {
  test('Only the matching saved Wing card can open a form', () {
    Map<String, dynamic> row({
      String role = 'user',
      String plugin = 'wing',
      String ref = id,
    }) => {
      'role': role,
      'display_kind': 'plugin_card',
      'display_metadata': {
        'display_text': 'Choose a cadence',
        'plugin_card': {
          'plugin_id': plugin,
          'card_id': id,
          'directive': {
            'name': 'wing-interactive-answer',
            'attrs': {'id': ref},
          },
        },
      },
    };
    expect(TranscriptMessage.fromRow(row()).interactiveAnswerId, id);
    for (final stray in [
      row(role: 'assistant'),
      row(plugin: 'another-plugin'),
      row(ref: 'other'),
      {'role': 'assistant', 'content': document.toString()},
    ]) {
      expect(TranscriptMessage.fromRow(stray).interactiveAnswerId, isNull);
    }
  });

  testWidgets('Multiple choices submit exactly the options still selected', (
    tester,
  ) async {
    final body = Map<String, dynamic>.from(document['createSurface']);
    final question = Map<String, dynamic>.from(
      (body['components'] as List).last,
    );
    question['variant'] = 'multipleSelection';
    body['components'] = [(body['components'] as List).first, question];
    Map<String, dynamic>? received;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InteractiveAnswerScope(
            owner: id,
            enabled: true,
            read: (_) async => InteractiveAnswer({
              'version': '1.0',
              'createSurface': body,
            }, null),
            send: (_, event) async {
              received = event;
            },
            child: const InteractiveAnswerCard(
              id: id,
              summary: 'Select the report schedules',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in ['Daily', 'Weekly', 'Daily']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('Send choices'));
    await tester.pumpAndSettle();
    expect(received?['action']['context']['answers'], {
      'cadence': ['weekly'],
    });
  });

  testWidgets('A confirmed answer restores choices without sending again', (
    tester,
  ) async {
    final response = {
      'admission_id': 'confirmed',
      'event': {
        'version': '1.0',
        'action': {
          'context': {
            'answers': {
              'cadence': ['weekly'],
            },
          },
        },
      },
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InteractiveAnswerScope(
            owner: id,
            enabled: true,
            read: (_) async => InteractiveAnswer(document, response),
            send: (_, _) =>
                throw StateError('Reading a form attempted to submit'),
            child: const InteractiveAnswerCard(
              id: id,
              summary: 'Report settings',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Choices sent'), findsOneWidget);
    expect(find.byTooltip('Send choices'), findsNothing);
    final selected = tester.widget<RadioGroup<String>>(
      find.byType(RadioGroup<String>),
    );
    expect(selected.groupValue, 'weekly');
  });

  testWidgets(
    'Native picker submits its A2UI action and retries the same selection',
    (tester) async {
      final events = <Map<String, dynamic>>[];
      var response = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InteractiveAnswerScope(
              owner: id,
              enabled: true,
              read: (_) async =>
                  InteractiveAnswer.fromJson(id, {'document': document}),
              send: (_, event) {
                events.add(event);
                return response.future;
              },
              child: const InteractiveAnswerCard(
                id: id,
                summary: 'Configure your report',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Report cadence'), findsOneWidget);
      await tester.tap(find.byTooltip('Send choices'));
      await tester.pump();
      expect(find.text('Choose an answer for each question.'), findsOneWidget);
      expect(events, isEmpty);
      await tester.tap(find.text('Weekly'));
      await tester.pump();
      await tester.tap(find.byTooltip('Send choices'));
      await tester.pump();
      expect(events.single['version'], '1.0');
      final action = events.single['action'];
      expect(action['surfaceId'], id);
      expect(action['context'], {
        'answers': {
          'cadence': ['weekly'],
        },
      });
      expect(find.byTooltip('Send choices'), findsNothing);
      response.completeError(StateError('lost receipt'));
      await tester.pump();
      expect(find.byTooltip('Retry sending choices'), findsOneWidget);
      response = Completer<void>();
      await tester.tap(find.byTooltip('Retry sending choices'));
      await tester.pump();
      expect(events.last, events.first);
      response.complete();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Choices sent'), findsOneWidget);
    },
  );

  test('InteractiveAnswer accepts v1 and v2 catalogs up to 128 components', () {
    List<Map<String, dynamic>> makeComponents(int count) => [
      {
        'id': 'root',
        'component': 'Column',
        'children': [for (var i = 1; i < count; i++) 't$i'],
      },
      for (var i = 1; i < count; i++)
        {'id': 't$i', 'component': 'Text', 'text': 'Item $i'},
    ];

    expect(
      InteractiveAnswer.fromJson(id, {'document': document}).document,
      document,
    );
    final v2At128 = _v2Surface(components: makeComponents(128));
    expect(
      InteractiveAnswer.fromJson(id, {'document': v2At128}).document,
      v2At128,
    );
    expect(
      () => InteractiveAnswer.fromJson(id, {
        'document': _v2Surface(components: makeComponents(129)),
      }),
      throwsFormatException,
    );
    expect(
      () => InteractiveAnswer.fromJson(id, {
        'document': {
          'version': '1.0',
          'createSurface': {
            'surfaceId': id,
            'catalogId': 'https://example.com/unknown/v9',
            'components': makeComponents(2),
          },
        },
      }),
      throwsFormatException,
    );
  });

  testWidgets(
    'v2 curtain measurements TextField form validates, submits, and restores',
    (tester) async {
      final curtainDoc = _v2Surface(
        components: [
          {
            'id': 'root',
            'component': 'Column',
            'children': ['width', 'height', 'notes'],
          },
          {
            'id': 'width',
            'component': 'TextField',
            'label': 'Width (cm)',
            'variant': 'number',
            'value': {'@path': '/answers/width'},
          },
          {
            'id': 'height',
            'component': 'TextField',
            'label': 'Height (cm)',
            'variant': 'number',
            'value': {'@path': '/answers/height'},
            '@checks': [
              {
                'condition': {
                  '@call': 'required',
                  'args': {
                    'value': {'@path': '/answers/height'},
                  },
                },
                'message': 'Enter a height.',
              },
            ],
          },
          {
            'id': 'notes',
            'component': 'TextField',
            'label': 'Notes',
            'variant': 'shortText',
            'value': {'@path': '/answers/notes'},
          },
        ],
        dataModel: {
          'answers': {'width': '70.5', 'height': '', 'notes': ''},
        },
      );

      final sent = <Map<String, dynamic>>[];
      await tester.pumpWidget(
        _harness(
          summary: 'Curtain measurements',
          read: (_) async =>
              InteractiveAnswer.fromJson(id, {'document': curtainDoc}),
          send: (_, event) async => sent.add(event),
        ),
      );
      await tester.pumpAndSettle();

      // Prefilled value is visible and required empty field blocks submit.
      expect(find.text('70.5'), findsOneWidget);
      await tester.tap(find.byTooltip('Send choices'));
      await tester.pump();
      expect(find.text('Complete the required fields.'), findsOneWidget);
      expect(sent, isEmpty);

      // Update width to 70.5 (explicit edit) and enter height 240; leave optional notes empty.
      final fields = find.byType(TextField);
      expect(fields, findsNWidgets(3));
      await tester.enterText(fields.at(0), '70.5');
      await tester.enterText(fields.at(1), '240');
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Send choices'));
      await tester.pumpAndSettle();

      expect(sent, hasLength(1));
      expect(sent.single['version'], '1.0');
      expect(sent.single['action']['name'], 'submit');
      expect(sent.single['action']['surfaceId'], id);
      expect(sent.single['action']['context']['answers'], {
        'width': '70.5',
        'height': '240',
        'notes': '',
      });
      expect(find.byTooltip('Choices sent'), findsOneWidget);

      // Reload with confirmed response restores values and locks form.
      final confirmedResponse = {
        'admission_id': 'admit-curtain-1',
        'event': sent.single,
      };
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _harness(
          summary: 'Curtain measurements',
          read: (_) async => InteractiveAnswer.fromJson(id, {
            'document': curtainDoc,
            'response': confirmedResponse,
          }),
          send: (_, _) => throw StateError('Confirmed form must not resend'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Choices sent'), findsOneWidget);
      expect(find.byTooltip('Send choices'), findsNothing);
      final restoredFields = tester
          .widgetList<TextField>(find.byType(TextField))
          .toList();
      expect(restoredFields[0].controller?.text, '70.5');
      expect(restoredFields[1].controller?.text, '240');
      expect(restoredFields[2].controller?.text, '');
      final absorber = tester.widget<AbsorbPointer>(
        find
            .ancestor(
              of: find.byType(TextField).first,
              matching: find.byType(AbsorbPointer),
            )
            .first,
      );
      expect(absorber.absorbing, isTrue);
    },
  );

  testWidgets(
    'v2 CheckBox, Slider, DateTimeInput, and chips/filterable ChoicePicker submit and restore',
    (tester) async {
      final mixedDoc = _v2Surface(
        components: [
          {
            'id': 'root',
            'component': 'Column',
            'children': [
              'blackout',
              'pleats',
              'installDate',
              'fabric',
              'extras',
            ],
          },
          {
            'id': 'blackout',
            'component': 'CheckBox',
            'label': 'Blackout lining',
            'value': {'@path': '/answers/blackout'},
          },
          {
            'id': 'pleats',
            'component': 'Slider',
            'label': 'Pleat fullness',
            'min': 0,
            'max': 10,
            'value': {'@path': '/answers/pleats'},
          },
          {
            'id': 'installDate',
            'component': 'DateTimeInput',
            'label': 'Install date',
            'enableDate': true,
            'value': {'@path': '/answers/installDate'},
          },
          {
            'id': 'fabric',
            'component': 'ChoicePicker',
            'label': 'Fabric',
            'variant': 'mutuallyExclusive',
            'displayStyle': 'chips',
            'value': {'@path': '/answers/fabric'},
            'options': [
              {'label': 'Linen', 'value': 'linen'},
              {'label': 'Velvet', 'value': 'velvet'},
            ],
          },
          {
            'id': 'extras',
            'component': 'ChoicePicker',
            'label': 'Extras',
            'variant': 'multipleSelection',
            'filterable': true,
            'value': {'@path': '/answers/extras'},
            'options': [
              {'label': 'Tie-backs', 'value': 'tiebacks'},
              {'label': 'Track hooks', 'value': 'hooks'},
            ],
          },
        ],
        dataModel: {
          'answers': {
            'blackout': false,
            'pleats': 2,
            'installDate': '2026-12-15',
            'fabric': <String>[],
            'extras': <String>[],
          },
        },
      );

      final sent = <Map<String, dynamic>>[];
      await tester.pumpWidget(
        _harness(
          summary: 'Curtain options',
          read: (_) async =>
              InteractiveAnswer.fromJson(id, {'document': mixedDoc}),
          send: (_, event) async => sent.add(event),
        ),
      );
      await tester.pumpAndSettle();

      // Toggle CheckBox
      await tester.tap(find.text('Blackout lining'));
      await tester.pumpAndSettle();

      // Interact with Slider
      final slider = find.byType(Slider);
      expect(slider, findsOneWidget);
      await tester.drag(slider, const Offset(120, 0));
      await tester.pumpAndSettle();

      // DateTimeInput renders formatted date and label
      expect(find.text('Install date'), findsOneWidget);

      // Select chip in ChoicePicker(displayStyle: 'chips')
      expect(find.byType(ChoiceChip), findsNWidgets(2));
      await tester.tap(find.widgetWithText(ChoiceChip, 'Linen'));
      await tester.pumpAndSettle();

      // Filter and select in filterable ChoicePicker
      await tester.enterText(find.byType(TextField), 'Tie');
      await tester.pumpAndSettle();
      expect(find.text('Tie-backs'), findsOneWidget);
      expect(find.text('Track hooks'), findsNothing);
      await tester.tap(find.text('Tie-backs'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Send choices'));
      await tester.pumpAndSettle();

      expect(sent, hasLength(1));
      final answers = sent.single['action']['context']['answers'] as Map;
      expect(answers['blackout'], isTrue);
      expect(answers['pleats'], isA<num>());
      expect(answers['pleats'] as num, greaterThan(2));
      expect(answers['installDate'], '2026-12-15');
      expect(answers['fabric'], ['linen']);
      expect(answers['extras'], ['tiebacks']);

      // Reload confirmed response restores bool, num, String, List values
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _harness(
          summary: 'Curtain options',
          read: (_) async => InteractiveAnswer.fromJson(id, {
            'document': mixedDoc,
            'response': {'admission_id': 'admit-mixed-1', 'event': sent.single},
          }),
          send: (_, _) => throw StateError('Confirmed form must not resend'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Choices sent'), findsOneWidget);
      expect(
        tester.widget<Checkbox>(find.byType(Checkbox).first).value,
        isTrue,
      );
      expect(
        tester.widget<Slider>(find.byType(Slider)).value,
        (answers['pleats'] as num).toDouble(),
      );
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Linen'))
            .selected,
        isTrue,
      );
    },
  );

  testWidgets(
    'v2 Button triggers submit with validation and custom actions via onAction',
    (tester) async {
      final submitButtonDoc = _v2Surface(
        components: [
          {
            'id': 'root',
            'component': 'Column',
            'children': ['name', 'submitBtn'],
          },
          {
            'id': 'name',
            'component': 'TextField',
            'label': 'Room name',
            'value': {'@path': '/answers/room'},
            '@checks': [
              {
                'condition': {
                  '@call': 'required',
                  'args': {
                    'value': {'@path': '/answers/room'},
                  },
                },
                'message': 'Room is required.',
              },
            ],
          },
          {
            'id': 'submitBtnLabel',
            'component': 'Text',
            'text': 'Save measurements',
          },
          {
            'id': 'submitBtn',
            'component': 'Button',
            'variant': 'primary',
            'child': 'submitBtnLabel',
            'action': {
              'event': {'name': 'submit'},
            },
          },
        ],
        dataModel: {
          'answers': {'room': ''},
        },
      );

      final submitEvents = <Map<String, dynamic>>[];
      await tester.pumpWidget(
        _harness(
          summary: 'Room form',
          read: (_) async =>
              InteractiveAnswer.fromJson(id, {'document': submitButtonDoc}),
          send: (_, event) async => submitEvents.add(event),
        ),
      );
      await tester.pumpAndSettle();

      // Surface defines its own submit Button, so footer Send button is omitted.
      expect(find.byTooltip('Send choices'), findsNothing);

      // Tapping submit button with failing check blocks submission.
      await tester.tap(find.text('Save measurements'));
      await tester.pumpAndSettle();
      expect(find.text('Complete the required fields.'), findsOneWidget);
      expect(submitEvents, isEmpty);

      // Fill required field and tap submit button.
      await tester.enterText(find.byType(TextField), 'Living room');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save measurements'));
      await tester.pumpAndSettle();

      expect(submitEvents, hasLength(1));
      expect(submitEvents.single['action']['name'], 'submit');
      expect(submitEvents.single['action']['sourceComponentId'], 'submitBtn');
      expect(submitEvents.single['action']['context'], {
        'answers': {'room': 'Living room'},
      });
      expect(find.byTooltip('Choices sent'), findsOneWidget);

      // Custom event action merges current /answers into context.
      final customActionDoc = _v2Surface(
        components: [
          {
            'id': 'root',
            'component': 'Column',
            'children': ['note', 'confirmBtn'],
          },
          {
            'id': 'note',
            'component': 'TextField',
            'label': 'Note',
            'value': {'@path': '/answers/note'},
          },
          {'id': 'confirmLabel', 'component': 'Text', 'text': 'Confirm step'},
          {
            'id': 'confirmBtn',
            'component': 'Button',
            'child': 'confirmLabel',
            'action': {
              'event': {
                'name': 'confirm',
                'context': {'step': 2},
              },
            },
          },
        ],
        dataModel: {
          'answers': {'note': 'Ready'},
        },
      );

      final customEvents = <Map<String, dynamic>>[];
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _harness(
          summary: 'Confirm action',
          read: (_) async =>
              InteractiveAnswer.fromJson(id, {'document': customActionDoc}),
          send: (_, event) async => customEvents.add(event),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Confirm step'));
      await tester.pumpAndSettle();

      expect(customEvents, hasLength(1));
      expect(customEvents.single['action']['name'], 'confirm');
      expect(customEvents.single['action']['sourceComponentId'], 'confirmBtn');
      expect(customEvents.single['action']['context'], {
        'step': 2,
        'answers': {'note': 'Ready'},
      });
    },
  );

  testWidgets('v2 openUrl allows https and rejects non-http(s) schemes', (
    tester,
  ) async {
    final original = UrlLauncherPlatform.instance;
    final browser = _TestBrowser();
    UrlLauncherPlatform.instance = browser;
    addTearDown(() => UrlLauncherPlatform.instance = original);

    final urlDoc = _v2Surface(
      components: [
        {
          'id': 'root',
          'component': 'Row',
          'children': ['httpsBtn', 'mailtoBtn'],
        },
        {'id': 'httpsLabel', 'component': 'Text', 'text': 'Open guide'},
        {
          'id': 'httpsBtn',
          'component': 'Button',
          'child': 'httpsLabel',
          'action': {
            'functionCall': {
              '@call': 'openUrl',
              'args': {'url': 'https://example.com/curtains'},
            },
          },
        },
        {'id': 'mailtoLabel', 'component': 'Text', 'text': 'Mail link'},
        {
          'id': 'mailtoBtn',
          'component': 'Button',
          'child': 'mailtoLabel',
          'action': {
            'functionCall': {
              '@call': 'openUrl',
              'args': {'url': 'mailto:test@example.com'},
            },
          },
        },
      ],
    );

    await tester.pumpWidget(
      _harness(
        summary: 'External links',
        read: (_) async => InteractiveAnswer.fromJson(id, {'document': urlDoc}),
        send: (_, _) async {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open guide'));
    await tester.pumpAndSettle();
    expect(browser.launched, hasLength(1));
    expect(browser.launched.single.$1, 'https://example.com/curtains');

    await tester.tap(find.text('Mail link'));
    await tester.pumpAndSettle();
    expect(browser.launched, hasLength(1));
  });

  testWidgets(
    'Server 422 validation error keeps form editable while delivery failure retries same event',
    (tester) async {
      final formDoc = _v2Surface(
        components: [
          {
            'id': 'root',
            'component': 'Column',
            'children': ['height'],
          },
          {
            'id': 'height',
            'component': 'TextField',
            'label': 'Height',
            'variant': 'number',
            'value': {'@path': '/answers/height'},
          },
        ],
        dataModel: {
          'answers': {'height': '-5'},
        },
      );

      final attempts = <Map<String, dynamic>>[];
      var failWithValidation = true;
      await tester.pumpWidget(
        _harness(
          summary: 'Height check',
          read: (_) async =>
              InteractiveAnswer.fromJson(id, {'document': formDoc}),
          send: (_, event) async {
            attempts.add(event);
            if (failWithValidation) {
              throw const DashboardHttpException(
                422,
                '/action',
                responseDetail: 'Height must be positive.',
              );
            }
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Send choices'));
      await tester.pumpAndSettle();
      expect(find.text('Height must be positive.'), findsOneWidget);
      // Form stays editable and Send button remains available.
      expect(find.byTooltip('Send choices'), findsOneWidget);

      failWithValidation = false;
      await tester.enterText(find.byType(TextField), '240');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Send choices'));
      await tester.pumpAndSettle();

      expect(attempts, hasLength(2));
      expect(attempts.last['action']['context']['answers'], {'height': '240'});
      expect(find.byTooltip('Choices sent'), findsOneWidget);
    },
  );

  testWidgets(
    'v2 display-only card renders Row, Card, Tabs, Divider, Icon, Text, List, Modal and omits Send button',
    (tester) async {
      final displayDoc = _v2Surface(
        components: [
          {
            'id': 'root',
            'component': 'Column',
            'children': ['header', 'divider', 'summaryCard', 'tabs', 'modal'],
          },
          {
            'id': 'header',
            'component': 'Row',
            'children': ['icon', 'title'],
          },
          {'id': 'icon', 'component': 'Icon', 'name': 'info'},
          {
            'id': 'title',
            'component': 'Text',
            'text': '### Measurement Summary',
            'variant': 'body',
          },
          {'id': 'divider', 'component': 'Divider'},
          {'id': 'summaryCard', 'component': 'Card', 'child': 'cardText'},
          {
            'id': 'cardText',
            'component': 'Text',
            'text': {
              '@call': 'formatString',
              'args': {'value': r'Window: ${/windowName}'},
            },
            'variant': 'body',
          },
          {
            'id': 'tabs',
            'component': 'Tabs',
            'tabs': [
              {'title': 'Overview', 'child': 'tabOne'},
              {'title': 'Care', 'child': 'tabTwo'},
            ],
          },
          {
            'id': 'tabOne',
            'component': 'List',
            'children': ['tabOneCaption'],
          },
          {
            'id': 'tabOneCaption',
            'component': 'Text',
            'text': 'Standard rod pocket',
            'variant': 'caption',
          },
          {'id': 'tabTwo', 'component': 'Text', 'text': 'Dry clean only'},
          {'id': 'modalTrigger', 'component': 'Text', 'text': 'Sizing help'},
          {
            'id': 'modalBody',
            'component': 'Text',
            'text': 'Measure from rod to floor.',
          },
          {
            'id': 'modal',
            'component': 'Modal',
            'trigger': 'modalTrigger',
            'content': 'modalBody',
          },
        ],
        dataModel: {'windowName': 'Bay Window'},
      );

      await tester.pumpWidget(
        _harness(
          summary: 'Summary card',
          read: (_) async =>
              InteractiveAnswer.fromJson(id, {'document': displayDoc}),
          send: (_, _) => throw StateError('Display card must not send'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.info), findsOneWidget);
      expect(find.text('Measurement Summary'), findsOneWidget);
      expect(find.text('Window: Bay Window'), findsOneWidget);
      expect(find.byType(Divider), findsOneWidget);
      expect(find.text('Standard rod pocket'), findsOneWidget);
      expect(find.byTooltip('Send choices'), findsNothing);

      // Switch tab
      await tester.tap(find.text('Care'));
      await tester.pumpAndSettle();
      expect(find.text('Dry clean only'), findsOneWidget);

      // Open Modal
      await tester.tap(find.text('Sizing help'));
      await tester.pumpAndSettle();
      expect(find.text('Measure from rod to floor.'), findsOneWidget);
    },
  );

  for (final brightness in const [Brightness.dark]) {
    testWidgets('v2 form renders cleanly at 1.6x text scale in $brightness', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final responsiveDoc = _v2Surface(
        components: [
          {
            'id': 'root',
            'component': 'Column',
            'children': ['intro', 'width', 'blackout', 'pleats', 'fabric'],
          },
          {
            'id': 'intro',
            'component': 'Text',
            'text': 'Enter your window measurements below.',
            'variant': 'body',
          },
          {
            'id': 'width',
            'component': 'TextField',
            'label': 'Width (cm)',
            'variant': 'number',
            'value': {'@path': '/answers/width'},
          },
          {
            'id': 'blackout',
            'component': 'CheckBox',
            'label': 'Include blackout lining',
            'value': {'@path': '/answers/blackout'},
          },
          {
            'id': 'pleats',
            'component': 'Slider',
            'label': 'Pleat fullness',
            'min': 1,
            'max': 5,
            'value': {'@path': '/answers/pleats'},
          },
          {
            'id': 'fabric',
            'component': 'ChoicePicker',
            'label': 'Fabric',
            'variant': 'mutuallyExclusive',
            'value': {'@path': '/answers/fabric'},
            'options': [
              {'label': 'Belgian linen', 'value': 'linen'},
              {'label': 'Cotton velvet', 'value': 'velvet'},
            ],
          },
        ],
        dataModel: {
          'answers': {
            'width': '70.5',
            'blackout': true,
            'pleats': 3,
            'fabric': ['linen'],
          },
        },
      );

      await tester.pumpWidget(
        _harness(
          summary: 'Curtain setup',
          brightness: brightness,
          textScale: 1.6,
          read: (_) async =>
              InteractiveAnswer.fromJson(id, {'document': responsiveDoc}),
          send: (_, _) async {},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Curtain setup'), findsOneWidget);
      expect(find.text('Belgian linen'), findsOneWidget);
      expect(find.byTooltip('Send choices'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'v2 tabbed form normalizes legacy Text heading variants, preserves tab inputs, and submits partially',
    (tester) async {
      final tabbedDoc = _v2Surface(
        components: [
          {
            'id': 'root',
            'component': 'Tabs',
            'tabs': [
              {'title': 'Corner', 'child': 'cornerCol'},
              {'title': 'Mezzanine', 'child': 'mezzCol'},
              {'title': 'Cabinet', 'child': 'cabCol'},
            ],
          },
          {
            'id': 'cornerCol',
            'component': 'Column',
            'children': ['cornerHeading', 'm1', 'photoCorner'],
          },
          {
            'id': 'cornerHeading',
            'component': 'Text',
            'variant': 'h3',
            'text': 'Corner measurements',
          },
          {
            'id': 'm1',
            'component': 'TextField',
            'label': '1. Left return width (cm)',
            'variant': 'number',
            'value': {'@path': '/answers/m1'},
          },
          {
            'id': 'photoCorner',
            'component': 'CheckBox',
            'label': 'Took corner photo',
            'value': {'@path': '/answers/photoCorner'},
          },
          {
            'id': 'mezzCol',
            'component': 'Column',
            'children': ['mezzHeading', 'm11'],
          },
          {
            'id': 'mezzHeading',
            'component': 'Text',
            'variant': 'h2',
            'text': 'Mezzanine drop',
          },
          {
            'id': 'm11',
            'component': 'TextField',
            'label': '11. Mezzanine drop (cm)',
            'variant': 'number',
            'value': {'@path': '/answers/m11'},
          },
          {
            'id': 'cabCol',
            'component': 'Column',
            'children': ['cabNote'],
          },
          {
            'id': 'cabNote',
            'component': 'TextField',
            'label': 'Cabinet notes',
            'variant': 'longText',
            'value': {'@path': '/answers/cabNote'},
          },
        ],
        dataModel: {
          'answers': {'m1': '', 'photoCorner': false, 'm11': '', 'cabNote': ''},
        },
      );

      Map<String, dynamic>? submitted;
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: ListView(
              children: [
                InteractiveAnswerScope(
                  owner: id,
                  enabled: true,
                  read: (_) async =>
                      InteractiveAnswer.fromJson(id, {'document': tabbedDoc}),
                  send: (_, event) async => submitted = event,
                  child: const InteractiveAnswerCard(
                    id: id,
                    summary: 'Flat visit · Curtain and cabinet measurements',
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Could not load this answer.'), findsNothing);
      expect(find.text('Corner'), findsOneWidget);
      expect(find.text('Mezzanine'), findsOneWidget);
      expect(find.text('Cabinet'), findsOneWidget);
      expect(find.text('Corner measurements'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '245.5');
      await tester.tap(find.text('Took corner photo'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Mezzanine'));
      await tester.pumpAndSettle();
      expect(find.text('Mezzanine drop'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '310');
      await tester.pumpAndSettle();

      // Returning to the first tab restores dataModel-backed input values.
      await tester.tap(find.text('Corner'));
      await tester.pumpAndSettle();
      expect(find.text('245.5'), findsOneWidget);

      await tester.tap(find.byTooltip('Send choices'));
      await tester.pumpAndSettle();

      expect(submitted, isNotNull);
      final action = submitted!['action'] as Map<String, dynamic>;
      final answers =
          (action['context'] as Map<String, dynamic>)['answers']
              as Map<String, dynamic>;
      expect(answers['m1'], '245.5');
      expect(answers['photoCorner'], isTrue);
      expect(answers['m11'], '310');
      expect(answers['cabNote'], '');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('load failure records sanitized connection diagnostic', (
    tester,
  ) async {
    final records = <Map<String, dynamic>>[];
    final previousSink = connectionDiagnosticSink;
    connectionDiagnosticSink = (raw) =>
        records.add(jsonDecode(raw) as Map<String, dynamic>);
    addTearDown(() => connectionDiagnosticSink = previousSink);

    await tester.pumpWidget(
      _harness(
        read: (_) async => throw DashboardHttpException(
          404,
          'plugins/wing/answers/v1/secret-session/$id',
        ),
        send: (_, _) async {},
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Could not load this answer.'), findsOneWidget);
    final entry = records.firstWhere(
      (r) => r['event'] == 'interactive_answer_load_failed',
    );
    expect(entry['status_code'], 404);
    expect(jsonEncode(entry), isNot(contains('secret-session')));
  });

  test(
    'ProfileWorkspaceController resolves compacted historySessionId and falls back to logical sessionId',
    () async {
      SharedPreferences.setMockInitialValues({});
      final runtimes = WorkspaceRuntimeFixture();
      final requestedGets = <String>[];
      final requestedPosts = <String>[];
      final answersBySession = <String, Map<String, dynamic>>{};

      final host = _InteractiveAnswerHost(
        answersBySession: answersBySession,
        requestedGets: requestedGets,
        requestedPosts: requestedPosts,
      );
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);
      final controller = ProfileWorkspaceController(
        access: ConnectionAccess(
          connection: identityTestConnection(),
          dashboardOAuth: null,
        ),
        connectionIdentity: 'interactive-answer-compaction',
        preferences: preferences,
        appPreferences: appPreferences,
        gatewayFactory: host.gateway,
        runtimeFactory: runtimes.create,
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      host.historySessionIdOverride = 'rotated-seg-2';
      final chat = await openFixtureChat(
        controller: controller,
        key: ProfileSessionKey(controller.current!.scope, 'chat-0'),
        title: 'Compacted curtain chat',
      );
      expect(chat.reading.historySessionId, 'rotated-seg-2');

      // 1) Card stored under the rotated post-compaction segment loads & submits via rotated-seg-2.
      answersBySession['rotated-seg-2/$id'] = {'document': document};
      final rotated = await controller.readInteractiveAnswer(chat, id);
      expect(rotated.document['createSurface']['surfaceId'], id);
      expect(
        requestedGets,
        contains('plugins/wing/answers/v1/rotated-seg-2/$id'),
      );

      final submissionEvent = <String, dynamic>{
        'version': '1.0',
        'action': {
          'name': 'submit',
          'surfaceId': id,
          'sourceComponentId': 'root',
          'timestamp': '2026-12-13T08:15:00Z',
          'context': {
            'answers': {
              'cadence': ['daily'],
            },
          },
        },
      };
      await controller.sendInteractiveAnswer(chat, id, submissionEvent);
      expect(
        requestedPosts,
        contains('plugins/wing/answers/v1/rotated-seg-2/$id/action'),
      );
      expect(
        requestedPosts,
        contains('plugins/wing/answers/v1/rotated-seg-2/$id/receipt'),
      );

      // 2) Pre-compaction card stored under original logical sessionId falls back on 404.
      const olderId = 'ui_fedcba9876543210fedcba9876543210fedcba98';
      final olderDoc = <String, dynamic>{
        'version': '1.0',
        'createSurface': {
          ...(document['createSurface'] as Map<String, dynamic>),
          'surfaceId': olderId,
        },
      };
      answersBySession['chat-0/$olderId'] = {'document': olderDoc};
      requestedGets.clear();
      requestedPosts.clear();

      final preCompaction = await controller.readInteractiveAnswer(
        chat,
        olderId,
      );
      expect(preCompaction.document['createSurface']['surfaceId'], olderId);
      expect(
        requestedGets,
        containsAllInOrder([
          'plugins/wing/answers/v1/rotated-seg-2/$olderId',
          'plugins/wing/answers/v1/chat-0/$olderId',
        ]),
      );

      final olderEvent = <String, dynamic>{
        'version': '1.0',
        'action': {
          ...(submissionEvent['action'] as Map<String, dynamic>),
          'surfaceId': olderId,
        },
      };
      await controller.sendInteractiveAnswer(chat, olderId, olderEvent);
      expect(
        requestedPosts,
        contains('plugins/wing/answers/v1/chat-0/$olderId/action'),
      );
      expect(
        requestedPosts,
        contains('plugins/wing/answers/v1/chat-0/$olderId/receipt'),
      );
    },
  );
}

class _InteractiveAnswerHost extends ProfileHistoryFixture {
  _InteractiveAnswerHost({
    required this.answersBySession,
    required this.requestedGets,
    required this.requestedPosts,
  });

  final Map<String, Map<String, dynamic>> answersBySession;
  final List<String> requestedGets;
  final List<String> requestedPosts;

  @override
  ProfileGateway gateway(WorkspaceScope scope) {
    final delegate = super.gateway(scope);
    return ProfileGateway(
      loadClientIdentity: loadTestWingClientIdentity,
      scope: scope,
      discover: delegate.discover,
      get: (endpoint, query) async {
        const prefix = 'plugins/wing/answers/v1/';
        if (endpoint.startsWith(prefix)) {
          requestedGets.add(endpoint);
          final key = endpoint.substring(prefix.length);
          final stored = answersBySession[key];
          if (stored == null) {
            throw DashboardHttpException(404, endpoint);
          }
          return stored;
        }
        return delegate.read(endpoint, query);
      },
      ownedPost: (endpoint, body, canDispatch, onDispatched) async {
        final pathOnly = Uri.parse(endpoint).path;
        const prefix = 'plugins/wing/answers/v1/';
        if (pathOnly.startsWith(prefix)) {
          requestedPosts.add(pathOnly);
          final tail = pathOnly.substring(prefix.length);
          if (tail.endsWith('/action')) {
            final key = tail.substring(0, tail.length - '/action'.length);
            if (!answersBySession.containsKey(key)) {
              throw DashboardHttpException(404, pathOnly);
            }
            onDispatched();
            final surfaceId = key.split('/').last;
            return {
              'submission_id': surfaceId,
              'text': 'Report cadence: Daily',
              'event': body,
            };
          }
          if (tail.endsWith('/receipt')) {
            onDispatched();
            return {'admission_id': body['admission_id']};
          }
        }
        throw DashboardHttpException(404, pathOnly);
      },
      rpc: (method, params) async {
        if (method == 'chat.send') {
          return {'admission_id': 'adm-1', 'status': 'accepted', 'sequence': 1};
        }
        return delegate.call(method, params);
      },
    );
  }
}

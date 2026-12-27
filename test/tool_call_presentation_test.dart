import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/gateway_activity.dart';
import 'package:wing/core/models/tool_payload.dart';
import 'package:wing/core/models/transcript_message.dart';
import 'package:wing/core/models/transcript_timeline.dart';
import 'package:wing/core/presentation/tool_call_presentation.dart';
import 'package:wing/core/services/chat_runtime.dart';

ToolCallPresentation completed(
  String name,
  Object result, {
  Map<String, dynamic>? args,
}) => ToolCallPresentation.live(
  GatewayToolActivity.fromGatewayEvent('tool.complete', {
    'tool_id': 'call',
    'name': name,
    'result': result,
    'args': ?args,
  })!,
);

void main() {
  const loopWarning =
      '[Tool loop warning: idempotent_no_progress_warning; count=2; '
      'skill_view returned the same result 2 times. Use the result already '
      'provided or change the query instead of repeating it unchanged.]';
  const loopStop =
      '[Tool loop hard stop: idempotent_no_progress_halt; count=3; '
      'Stop repeating the same call.]';
  const identicalNotice =
      '[hermes note: this is the 3rd consecutive identical call to '
      'skill_view with identical arguments returning the same result. '
      'Do not repeat it — change arguments, use a different tool, or '
      'proceed with what you have.]';
  const cycleNotice =
      '[hermes note: the last 3 rounds repeated the same cycle of 2 tool calls '
      '(ending with skill_view) with identical arguments and identical results. '
      'Do not repeat the batch — change arguments, use a different tool, or '
      'proceed with what you have.]';

  test('Hermes advisory trailers restore recorded live and saved skills', () {
    const content =
        '---\nname: example\ndescription: Recorded purpose\n---\n'
        '# Instructions\n\nUse the recorded instructions.\n';
    final receipt = {
      'success': true,
      'name': 'example',
      'description': 'Recorded purpose',
      'content': content,
    };
    final raw = '${jsonEncode(receipt)}\n\n$loopWarning';
    for (final call in [
      completed('skill_view', raw, args: {'name': 'example'}),
      ToolCallPresentation.saved(
        TranscriptToolResult.fromRow({
          'tool_name': 'skill_view',
          'args': {'name': 'example'},
          'content': raw,
        }),
      ),
    ]) {
      expect(call.result, raw);
      final document = call.activityDetails.skill!.document;
      expect(document.name, 'example');
      expect(document.description, 'Recorded purpose');
      expect(document.rawContent, content);
      expect(call.activityDetails.response.single.exactCopyText, content);
    }
  });

  test('Hermes advisory trailers restore the received reference file', () {
    const content = '# Reference\n\n  Recorded spacing.\n';
    final raw =
        '${jsonEncode({'success': true, 'name': 'example', 'file': 'references/notes.md', 'content': content})}\n\n$identicalNotice\n\n$cycleNotice';
    final call = completed(
      'skill_view',
      raw,
      args: {'name': 'example', 'file_path': 'references/notes.md'},
    );
    expect(call.result, raw);
    expect(call.activityDetails.skill, isNull);
    expect(call.activityDetails.response.single.markdown, isTrue);
    expect(call.activityDetails.response.single.text, content);
    expect(call.activityDetails.response.single.exactCopyText, content);
  });

  test('Hermes advisory recovery keeps JSON values and actual errors', () {
    final receipt = {
      'error': 'Permission denied',
      'nested': [true, null, 42],
    };
    for (final trailer in [
      loopWarning,
      loopStop,
      identicalNotice,
      cycleNotice,
      '$loopWarning\n\n$identicalNotice',
    ]) {
      final raw = '${jsonEncode(receipt)}\n\n$trailer';
      expect(decodeToolPayload(raw), receipt);
      final call = completed('read_file', raw);
      expect(call.outcome, ToolCallOutcome.error);
      expect(call.result, raw);
      expect(call.activityDetails.response.single.text, 'Permission denied');
    }
    expect(decodeToolPayload('{"success":true}\r\n\r\n$loopWarning'), {
      'success': true,
    });
    const wrapped =
        '<untrusted_tool_result source="web_extract">\nExternal data.\n\n'
        '{"success":true}\n\n$loopWarning\n</untrusted_tool_result>';
    expect(decodeToolPayload(wrapped), {'success': true});
    expect(completed('web_extract', wrapped).result, wrapped);
  });

  test('Hermes advisory recovery leaves unsupported or damaged output raw', () {
    for (final raw in [
      '{"success":true}\n\nUnrecognized trailing text',
      '{"success":true}\n\n[hermes note: an unknown notice.]',
      '{"success":true}\n\n$loopWarning\n\nUnknown trailing text',
      '{"success":true}\n\nUnknown trailing text\n\n$loopWarning',
      '{"success":true}{"another":true}\n\n$loopWarning',
      '{"content":"truncated\n\n$loopWarning',
      '[1,2]\n\n$loopWarning',
      'ordinary text\n\n$loopWarning',
    ]) {
      expect(decodeToolPayload(raw), raw);
    }
    final valid = {
      'content': '# Instructions\n\n$loopWarning',
      'guardrail': {'code': 'idempotent_no_progress_warning', 'count': 2},
    };
    expect(decodeToolPayload(jsonEncode(valid)), valid);
    expect(decodeToolPayload('[1,2]'), [1, 2]);
  });

  test('patch receipts preserve requested replacement and reported diff', () {
    const diff = '--- a/report.py\n+++ b/report.py\n@@ -1 +1 @@\n-old\n+new';
    final patch = completed(
      'patch',
      {'success': true, 'diff': diff},
      args: {
        'path': '/workspace/report.py',
        'old_string': 'old',
        'new_string': '',
      },
    ).activityDetails;
    expect(patch.resourceTarget, '/workspace/report.py');
    expect(patch.request.map((b) => b.text), ['old', '']);
    expect(patch.response.single.label, 'Reported diff');
    expect(patch.response.single.text, diff);
  });

  test('patch failures expose the actual error', () {
    final failed = completed(
      'patch',
      {'error': 'No match found'},
      args: {
        'path': '/workspace/report.py',
        'old_string': 'old',
        'new_string': 'new',
      },
    );
    expect(failed.outcome, ToolCallOutcome.error);
    expect(failed.activityDetails.response.map((b) => b.label), ['Error']);
  });

  test('write receipts preserve content and verification', () {
    final write = completed(
      'write_file',
      {'bytes_written': 4, 'verified': true},
      args: {'path': '/workspace/report.py', 'content': 'new\n'},
    );
    expect(write.activityDetails.request.single.text, 'new\n');
    expect(write.activityDetails.metadata, ['Content hash verified']);
    expect(write.activityDetails.response, isEmpty);
    expect(write.outcome, ToolCallOutcome.success);
  });

  test('file receipts retain exact text and reported limits', () {
    const content = '21|# Heading\n22|  **literal**\n';
    final read = completed(
      'read_file',
      {
        'content': content,
        'total_lines': 80,
        'file_size': 912,
        'truncated': true,
        'next_offset': 23,
      },
      args: {'path': '/workspace/report.py', 'offset': 21, 'limit': 2},
    ).activityDetails;
    expect(read.response.single.text, content);
    expect(read.request, isEmpty);
    expect(read.headerFacts, ['Offset: 21', 'Limit: 2']);
    expect(
      read.resourceFor('/workspace/report.py')?.path,
      '/workspace/report.py',
    );
    expect(read.resourceFor('javascript:alert(1)'), isNull);
    expect(read.resourceFor('data:image/png;base64,AA=='), isNull);
    expect(read.resourceFor('https://user:password@example.org/x'), isNull);
    expect(read.response.single.numberedLines, isTrue);
    expect(read.response.single.markdown, isFalse);
    expect(read.metadata, [
      'Total lines: 80',
      'Partial file returned',
      'Next offset: 23',
    ]);
  });

  test(
    'numbered Markdown exposes a clean document without changing raw text',
    () {
      const numberedMarkdown = '21|# Report\n22|\n23|**Ready**';
      final markdownRead = completed(
        'read_file',
        {'content': numberedMarkdown},
        args: {'path': '/workspace/report.md', 'offset': 21, 'limit': 3},
      ).activityDetails.response.single;
      expect(markdownRead.label, 'Result');
      expect(markdownRead.markdown, isTrue);
      expect(markdownRead.documentText, '# Report\n\n**Ready**');
      expect(markdownRead.text, numberedMarkdown);
    },
  );

  test('terminal receipt retains a nonzero exit code', () {
    expect(
      completed('terminal', {
        'exit_code': 2,
        'stdout': '',
      }).activityDetails.exitCode,
      2,
    );
  });

  test('native vision is an image receipt rather than invented analysis', () {
    final receipt = completed(
      'vision_analyze',
      {
        '_multimodal': true,
        'content': [
          {'type': 'text', 'text': 'Image loaded into your context.'},
        ],
        'text_summary': 'Image loaded',
        'meta': {'native_vision': true},
      },
      args: {
        'image_url': '/workspace/dashboard.png',
        'question': 'Check legibility',
      },
    ).activityDetails;
    expect(receipt.nativeVision, isTrue);
    expect(receipt.images.single.target, '/workspace/dashboard.png');
    expect(receipt.request.single.text, 'Check legibility');
    expect(receipt.response, isEmpty);
    expect(receipt.receiptStatus, isNull);
    expect(receipt.response.any((b) => b.label == 'Analysis'), isFalse);
  });

  test('generated image receipts retain their resource target', () {
    final generated = completed('image_generate', {
      'image': '/workspace/generated.png',
    }).activityDetails;
    expect(generated.images.single.target, '/workspace/generated.png');
  });

  test('search counts retain the stock lower-bound qualification', () {
    for (final lowerBound in [true, false, null]) {
      final search = completed('search_files', {
        'total_count': 250,
        'truncated': true,
        'total_count_is_lower_bound': ?lowerBound,
      }).activityDetails;
      expect(
        search.metadata,
        contains(
          lowerBound == true
              ? 'Reported rows: at least 250'
              : 'Reported rows: 250',
        ),
      );
      expect(search.metadata, contains('Partial results returned'));
      expect(
        search.metadata.where((fact) => fact.startsWith('Reported rows:')),
        hasLength(1),
      );
    }
  });

  test('structured file search preserves the matching line', () {
    final search = completed(
      'search_files',
      {
        'matches': [
          {'path': 'report.py', 'line': 9, 'content': 'hello'},
        ],
        'total_count': 1,
        'truncated': false,
      },
      args: {'pattern': 'hello'},
    ).activityDetails;
    expect(search.request.single.text, 'hello');
    expect(search.metadata, ['Reported rows: 1']);
    expect(search.response.single.text, '9|hello');
    expect(search.response.single.copyText, 'hello');
  });

  test('file checks stay independent and diagnostics appear exactly once', () {
    for (final name in ['write_file', 'patch']) {
      final receipt = completed(name, {
        'lint': {
          'status': 'skipped',
          'message': 'No syntax checker configured',
        },
        'lsp_diagnostics': 'report.py:9: unresolved name',
      }).activityDetails;
      expect(receipt.metadata, isEmpty);
      expect(
        receipt.response.where(
          (block) => block.text == 'report.py:9: unresolved name',
        ),
        hasLength(1),
      );
      expect(
        receipt.response
            .singleWhere((block) => block.label == 'Semantic diagnostics')
            .text,
        'report.py:9: unresolved name',
      );
      expect(receipt.metadata, isNot(contains('Write verified by server')));
    }
  });

  test(
    'semantic intent subtitles normalize multiline input and preserve exact evidence',
    () {
      const query = 'gmail\n fetch emails';
      final search = completed(
        'tool_search',
        {
          'results': [
            {'query': query, 'matches': <String>[]},
          ],
          'tools': <String, Object?>{},
        },
        args: {
          'queries': [query],
        },
      );
      expect(search.subtitle, 'gmail fetch emails');
      expect(search.activityDetails.request.single.text, query);
      expect(search.arguments, contains(r'\n'));
    },
  );

  test(
    'clarification subtitles normalize lines while preserving the question',
    () {
      final question = completed(
        'clarify',
        {
          'responses': [
            {
              'question': 'Which report?\nChoose a format.',
              'choices_offered': ['Markdown', 'Text'],
              'status': 'answered',
              'user_response': 'Markdown',
            },
          ],
          'outcome': 'submitted',
        },
        args: {
          'questions': [
            {
              'question': 'Which report?\nChoose a format.',
              'choices': ['Markdown', 'Text'],
            },
          ],
        },
      );
      expect(question.subtitle, 'Which report? Choose a format.');
      expect(
        question.activityDetails.request.first.text,
        'Which report?\nChoose a format.',
      );
    },
  );

  test(
    'live and saved skill receipts supply a subtitle without request args',
    () {
      final result = {
        'success': true,
        'operations_applied': 1,
        'results': [
          {
            'name': 'health-coaching',
            'action': 'patch',
            'file_path': 'references/analytics-collaboration.md',
            'success': true,
          },
        ],
      };
      for (final call in [
        completed('skill_manage', result),
        ToolCallPresentation.saved(
          TranscriptToolResult.fromRow({
            'role': 'tool',
            'tool_name': 'skill_manage',
            'content': jsonEncode(result),
          }),
        ),
      ]) {
        expect(call.subtitle, 'health-coaching');
        expect(call.activityDetails.response.single.text, 'Patched');
      }
    },
  );

  test(
    'results keep actual errors and skip blank or routine operation facts',
    () {
      const failure =
          "operations[1] (write_file on 'policy') failed: Permission denied — batch aborted, rollback completed.";
      final call = completed('skill_manage', {
        'success': false,
        'error': failure,
        'failed_index': 1,
        'completed_before_failure': 1,
      });
      expect(call.activityDetails.response, hasLength(1));
      final error = call.activityDetails.response.single;
      expect(error.label, 'Error');
      expect(error.text, failure);
      expect(error.copyable, isFalse);
      expect(call.activityDetails.metadata, [
        'Failed operation: 2',
        'Operations attempted before failure: 1',
      ]);
    },
  );

  test(
    'write keeps content and real diagnostics while routine receipt stays raw',
    () {
      final call = completed(
        'write_file',
        {
          'path': '/resolved/report.md',
          'bytes_written': 48,
          'verified': true,
          'dirs_created': true,
          'lint': {'status': 'skipped', 'message': 'No linter for .md'},
          'lsp_diagnostics': 'report.md:9: unresolved reference',
        },
        args: {'path': 'report.md', 'content': '# Exact requested content'},
      );
      final receipt = call.activityDetails;
      expect(receipt.resourceTarget, 'report.md');
      expect(receipt.request.single.text, '# Exact requested content');
      expect(receipt.metadata, ['Content hash verified']);
      expect(receipt.response.single.label, 'Semantic diagnostics');
      expect(receipt.response.single.copyable, isFalse);
      expect(call.result, contains('No linter for .md'));
      expect(call.result, contains('dirs_created'));
    },
  );

  test('patch receipts expose failed syntax checks and warnings', () {
    final failedCheck = completed('patch', {
      'lint': {'status': 'error', 'output': 'report.py:7: invalid syntax'},
      '_warning': 'Some edits could not be verified',
    }).activityDetails;
    expect(failedCheck.metadata, isEmpty);
    expect(failedCheck.response.map((b) => b.text), [
      'Syntax check failed.',
      'report.py:7: invalid syntax',
      'Some edits could not be verified',
    ]);
  });

  for (final (name, result, outcome) in [
    ('terminal', <String, Object?>{'error': true}, ToolCallOutcome.error),
    (
      'read_file',
      <String, Object?>{'content': 'text'},
      ToolCallOutcome.completed,
    ),
    (
      'web_extract',
      <String, Object?>{
        'results': [
          {'title': '404 Error', 'url': 'https://example.org'},
        ],
      },
      ToolCallOutcome.warning,
    ),
  ]) {
    test('$name outcome follows its receipt evidence', () {
      expect(completed(name, result).outcome, outcome);
    });
  }
  test('unchanged skill receipt retains its status', () {
    expect(
      completed('skill_view', {'success': true, 'status': 'unchanged'}).status,
      'Unchanged',
    );
  });
  test('terminal failure reports the actual exit code', () {
    expect(
      completed('terminal', {'exit_code': 7}).status,
      'Exited with code 7',
    );
  });

  test('failed receipts take precedence over separately received warnings', () {
    for (final (name, result, warning) in [
      (
        'browser_click',
        {
          'success': false,
          'error': 'Chrome fallback failed',
          'fallback_warning': 'Chrome was used',
        },
        'Chrome was used',
      ),
      (
        'write_file',
        {'error': 'Permission denied', '_warning': 'Additional caution'},
        'Additional caution',
      ),
    ]) {
      final call = completed(name, result);
      expect(call.outcome, ToolCallOutcome.error);
      expect(call.status, 'Failed');
      expect(call.activityDetails.receiptStatus, 'Failed');
      expect(call.activityDetails.response.map((block) => block.text), [
        warning,
        result['error'],
      ]);
    }
    for (final failure in [
      {'success': false},
      {'ok': false},
      {'isError': true},
    ]) {
      final call = completed('browser_click', {
        ...failure,
        'fallback_warning': 'Chrome was used',
      });
      expect(call.outcome, ToolCallOutcome.error);
      expect(call.status, 'Failed');
      expect(call.activityDetails.response.single.text, 'Chrome was used');
    }
  });

  test('warning-only successful receipts retain their qualification', () {
    for (final (name, warningField) in [
      ('browser_click', 'fallback_warning'),
      ('write_file', '_warning'),
    ]) {
      final call = completed(name, {
        'success': true,
        warningField: 'Additional caution',
      });
      expect(call.outcome, ToolCallOutcome.warning);
      expect(call.status, 'Completed with a warning');
      expect(call.activityDetails.response.single.text, 'Additional caution');
    }
  });

  test('failure-specific receipt statuses survive error finalization', () {
    for (final (name, result, expectedStatus) in [
      (
        'read_file',
        {
          'success': false,
          'note': 'Symlink traversal refused',
          'error': 'Unsafe path',
          '_warning': 'The file was not read',
        },
        'Read not attempted',
      ),
      (
        'terminal',
        {'exit_code': 7, 'error': 'Process failed', 'pty_note': 'PTY was used'},
        'Exited with code 7',
      ),
      (
        'execute_code',
        {
          'status': 'timeout',
          'error': 'Execution timed out',
          'warning': 'Partial output was returned',
        },
        'Timed out',
      ),
      (
        'web_extract',
        {
          'results': [
            {'url': 'https://example.org', 'error': 'Source unavailable'},
          ],
          'error': 'All sources failed',
          'warning': 'Try again later',
        },
        'Could not extract sources',
      ),
    ]) {
      final call = completed(name, result);
      expect(call.outcome, ToolCallOutcome.error);
      expect(call.status, expectedStatus);
      expect(call.activityDetails.receiptStatus, expectedStatus);
      expect(
        call.activityDetails.response.map((block) => block.text),
        contains(result['error']),
      );
    }
  });

  test('connector bridge exposes the nested provider error', () {
    final bridge = completed(
      'tool_call',
      {
        'results': [
          {
            'index': 0,
            'name': 'connectors__calendar__CREATE_EVENT',
            'error': {
              'code': 'PROVIDER_ERROR',
              'message': 'The event could not be created.',
            },
          },
        ],
        'success_count': 0,
        'error_count': 1,
        'total_count': 1,
      },
      args: {
        'calls': [
          {
            'name': 'connectors__calendar__CREATE_EVENT',
            'arguments': {'title': 'Lunch'},
          },
        ],
      },
    );
    expect(bridge.outcome, ToolCallOutcome.error);
    expect(
      bridge.activityDetails.response.single.text,
      'The event could not be created.',
    );
  });

  test('command output preserves indentation and literal Markdown markers', () {
    const stdout =
        '[Open source](https://example.org/literal)\n\n- option\n  indented\n\n';
    final call = completed('terminal', {'output': stdout, 'exit_code': 0});
    expect(call.activityDetails.response.single.text, stdout);
    expect(call.activityDetails.response.single.markdown, isFalse);
    expect(call.activityDetails.response.single.link, isNull);
  });

  test('a source discussing 404 errors is not reported as a failed page', () {
    expect(
      completed('web_extract', {
        'results': [
          {
            'title': 'Understanding 404 errors',
            'content':
                'A 404 page not found response means the resource is unavailable.',
          },
        ],
      }).outcome,
      ToolCallOutcome.completed,
    );
  });

  test(
    'external wrapper stays exact in raw output while readable content is projected',
    () {
      const raw =
          '<untrusted_tool_result source="web_extract">\nExternal data.\n\n'
          '{"results":[{"title":"FAQ","url":"https://example.org/faq","content":"Unlimited mileage"}]}\n'
          '</untrusted_tool_result>';
      final call = completed('web_extract', raw);
      expect(call.result, raw);
      expect(
        call.activityDetails.response.single.text,
        contains('Unlimited mileage'),
      );
      expect(
        call.activityDetails.response.single.text,
        isNot(contains('untrusted_tool_result')),
      );
    },
  );

  test(
    'saved output joins inputs only by call ID, including empty assistant messages',
    () {
      final timeline = TranscriptTimeline.project([
        {
          'role': 'assistant',
          'content': '',
          'tool_calls': [
            {
              'id': 'one',
              'function': {
                'name': 'vision_analyze',
                'arguments':
                    '{"image_url":"/tmp/map.png","question":"Which area?"}',
              },
            },
            {
              'id': 'two',
              'function': {
                'name': 'vision_analyze',
                'arguments': '{"image_url":"/tmp/other.png"}',
              },
            },
          ],
        },
        {
          'id': 12,
          'role': 'tool',
          'tool_call_id': 'one',
          'content': '{"success":true,"analysis":"Yellow area"}',
        },
        {
          'id': 13,
          'role': 'tool',
          'tool_call_id': 'missing',
          'tool_name': 'vision_analyze',
          'content': 'Unknown inputs',
        },
      ], presentationId: (_) => Object());
      final view = ToolCallPresentation.saved(timeline.entries[1].tool!);
      expect(view.activityDetails.images.single.target, '/tmp/map.png');
      expect(view.activityDetails.request.single.label, 'Question');
      expect(view.activityDetails.request.single.text, 'Which area?');
      expect(view.activityDetails.response.last.text, 'Yellow area');
      expect(
        ToolCallPresentation.saved(
          timeline.entries[2].tool!,
        ).activityDetails.images,
        isEmpty,
      );
    },
  );

  test('REST stored connector labels survive a fresh history projection', () {
    final timeline = TranscriptTimeline.project([
      {
        'role': 'assistant',
        'content': '',
        'tool_calls': [
          {
            'id': 'bridge',
            'function': {'name': 'tool_call', 'arguments': '{}'},
          },
        ],
        'tool_call_labels': {
          'bridge': [
            {
              'text': 'Calendar · Create event',
              'name': 'calendar.create_event',
              'preview': 'Lunch',
            },
          ],
        },
      },
      {'role': 'tool', 'tool_call_id': 'bridge', 'content': '{"success":true}'},
    ], presentationId: (_) => Object());
    final view = ToolCallPresentation.saved(timeline.entries.last.tool!);
    expect(view.title, 'Calendar · Create event');
    expect(view.target, 'Lunch');
    expect(view.durationSeconds, isNull);
  });

  test(
    'generation, replay and missed starts cannot create elapsed counters',
    () {
      final runtime = ChatRuntime(runtimeId: 'test');
      runtime.observeTool('tool.generating', {
        'name': 'web_search',
      }, receivedAt: Duration.zero);
      expect(runtime.observation.toolActivities, isEmpty);
      runtime.observeTool('tool.start', {
        'tool_id': 'replayed',
        'name': 'web_search',
      }, live: false);
      runtime.observeTool('tool.complete', {
        'tool_id': 'missed',
        'name': 'web_search',
        'duration_s': 2.4,
      });
      expect(runtime.observation.toolActivities, hasLength(2));
      expect(
        runtime.observation.toolActivities.every(
          (tool) => tool.startedAt == null,
        ),
        isTrue,
      );
      expect(runtime.observation.toolActivities.last.durationSeconds, 2.4);
    },
  );

  test(
    'same-name parallel calls retain separate starts and terminal calls cannot regress',
    () {
      final runtime = ChatRuntime(runtimeId: 'test');
      for (final id in ['one', 'two']) {
        runtime.observeTool('tool.start', {
          'tool_id': id,
          'name': 'web_search',
        }, receivedAt: const Duration(seconds: 10));
      }
      runtime.observeTool('tool.start', {
        'tool_id': 'one',
        'name': 'web_search',
      }, receivedAt: const Duration(seconds: 12));
      expect(runtime.observation.toolActivities, hasLength(2));
      expect(
        runtime.observation.toolActivities.first.startedAt,
        const Duration(seconds: 10),
      );
      runtime.observeTool('tool.complete', {
        'tool_id': 'one',
        'name': 'web_search',
        'duration_s': 1.5,
      });
      runtime.observeTool('tool.start', {
        'tool_id': 'one',
        'name': 'web_search',
      }, receivedAt: const Duration(seconds: 14));
      expect(runtime.observation.toolActivities.first.isTerminal, isTrue);
      final view = ToolCallPresentation.live(
        runtime.observation.toolActivities.first,
      );
      expect(view.startedAt, isNull);
      expect(view.durationSeconds, 1.5);
      expect(runtime.observation.toolActivities.last.isTerminal, isFalse);
    },
  );
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/conversation_export.dart';
import 'package:wing/core/models/user_message_content.dart';

void main() {
  group('conversationExportFilename', () {
    test('creates safe single-segment slug with date and extension', () {
      final at = DateTime.utc(2026, 4, 9, 12, 30);
      expect(
        conversationExportFilename(
          'Deploy Plan: v2 / Android!',
          ConversationExportFormat.markdown,
          exportedAt: at,
        ),
        'deploy-plan-v2-android-20260409.md',
      );
      expect(
        conversationExportFilename(
          'Notes & Ideas',
          ConversationExportFormat.plainText,
          exportedAt: at,
        ),
        'notes-ideas-20260409.txt',
      );
    });

    test('strips path traversal, symbols, and falls back when empty', () {
      final at = DateTime.utc(2026, 10, 18);
      for (final raw in ['', '   ', '../..', r'\\///', '🎉🚀']) {
        final name = conversationExportFilename(
          raw,
          ConversationExportFormat.markdown,
          exportedAt: at,
        );
        expect(name, 'conversation-20261018.md');
        expect(name, isNot(contains('/')));
        expect(name, isNot(contains(r'\')));
        expect(name, isNot(contains('..')));
      }
    });

    test('truncates overly long titles cleanly without trailing hyphen', () {
      final at = DateTime.utc(2026, 10, 18);
      final name = conversationExportFilename(
        'alpha ' * 30,
        ConversationExportFormat.plainText,
        exportedAt: at,
      );
      expect(name.endsWith('-20261018.txt'), isTrue);
      expect(name.length, lessThanOrEqualTo(60 + '-20261018.txt'.length));
      expect(name, isNot(contains('--')));
    });
  });

  group('redactSensitiveExportText', () {
    test('leaves ordinary prose untouched', () {
      const input =
          'We discussed Flutter rendering, markdown export, and bearer of good news.';
      final result = redactSensitiveExportText(input);
      expect(result.text, input);
      expect(result.redactions, 0);
    });

    test('scrubs auth headers, cookies, bearer tokens, and JWTs', () {
      const jwt =
          'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.'
          'eyJzdWIiOiIxMjM0NTY3ODkwIn0.'
          'SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c';
      final input = [
        'Authorization: Bearer super_secret_token_value',
        'X-API-Key: key_9876543210',
        'Cookie: sid=abc123; csrf=xyz789',
        'Standalone Bearer another_secret_tok_42 here',
        'Raw jwt $jwt in text',
      ].join('\n');

      final result = redactSensitiveExportText(input);
      expect(result.text, isNot(contains('super_secret_token_value')));
      expect(result.text, isNot(contains('key_9876543210')));
      expect(result.text, isNot(contains('sid=abc123')));
      expect(result.text, isNot(contains('another_secret_tok_42')));
      expect(result.text, isNot(contains('SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV')));
      expect(result.redactions, 5);
    });

    test('scrubs provider keys, PEM private keys, assignments, and URL creds', () {
      const pem =
          '-----BEGIN RSA PRIVATE KEY-----\n'
          'MIIEowIBAAKCAQEAtestkeymaterial12345\n'
          '-----END RSA PRIVATE KEY-----';
      final input = [
        pem,
        'OpenAI sk-proj-abc123def456ghi789',
        'GitHub ghp_1234567890abcdef and github_pat_1234567890abcdef1234',
        'Slack xoxb-1234567890-abcdef',
        'AWS AKIAIOSFODNN7EXAMPLE',
        'Google AIzaSyD-1234567890abcdefghij',
        'approval_token=appr_999 access_token=acc_888 refresh_token=ref_777',
        'api_key="k_111" client_secret=cs_222 password=hunter2 secret=s_333',
        'https://alice:topsecret@api.example.com/v1/items',
      ].join('\n');

      final result = redactSensitiveExportText(input);
      for (final secret in [
        'MIIEowIBAAKCAQEAtestkeymaterial12345',
        'sk-proj-abc123def456ghi789',
        'ghp_1234567890abcdef',
        'github_pat_1234567890abcdef1234',
        'xoxb-1234567890-abcdef',
        'AKIAIOSFODNN7EXAMPLE',
        'AIzaSyD-1234567890abcdefghij',
        'appr_999',
        'acc_888',
        'ref_777',
        'k_111',
        'cs_222',
        'hunter2',
        's_333',
        'alice:topsecret',
      ]) {
        expect(result.text, isNot(contains(secret)));
      }
      expect(result.text, contains('https://[REDACTED]@api.example.com/v1/items'));
      expect(result.redactions, greaterThanOrEqualTo(15));

      final secondPass = redactSensitiveExportText(result.text);
      expect(secondPass.text, result.text);
      expect(secondPass.redactions, 0);
    });
  });

  group('buildConversationExport', () {
    final exportedAt = DateTime.utc(2026, 10, 18, 14, 5);
    final metadata = ConversationExportMetadata(
      chatTitle: 'Release Checklist',
      profileName: 'work',
      projectLabel: 'Hermes',
      exportedAt: exportedAt,
    );

    test('structurally excludes hidden, sensitive, secret, and approval rows', () {
      final rows = <Map<String, dynamic>>[
        {'id': 1, 'role': 'user', 'content': 'Hello team'},
        {
          'id': 2,
          'role': 'user',
          'display_kind': 'hidden',
          'content': 'hidden prompt text',
        },
        {
          'id': 3,
          'role': 'user',
          'display_metadata': {'model_only': true},
          'content': 'model only secret context',
        },
        {
          'id': 4,
          'role': 'user',
          'sensitive': true,
          'content': 'my sensitive passphrase',
        },
        {
          'id': 5,
          'role': 'user',
          'secret': true,
          'content': 'my secret token',
        },
        {
          'id': 6,
          'role': 'user',
          'display_kind': 'sensitive_prompt',
          'content': 'sensitive_prompt_body',
        },
        {
          'id': 7,
          'role': 'user',
          'display_kind': 'secret_prompt',
          'content': 'secret_prompt_body',
        },
        {
          'id': 8,
          'role': 'assistant',
          'display_kind': 'approval_request',
          'content': 'approval_request_body',
        },
        {
          'id': 9,
          'role': 'user',
          'display_kind': 'approval_response',
          'content': 'approval_response_body',
        },
        {'id': 10, 'role': 'assistant', 'content': 'Ready to ship!'},
      ];

      final doc = buildConversationExport(
        rows: rows,
        metadata: metadata,
        options: const ConversationExportOptions(),
      );

      expect(doc.messageCount, 2);
      expect(doc.toolSummaryCount, 0);
      expect(doc.content, contains('Hello team'));
      expect(doc.content, contains('Ready to ship!'));
      for (final forbidden in [
        'hidden prompt text',
        'model only secret context',
        'my sensitive passphrase',
        'my secret token',
        'sensitive_prompt_body',
        'secret_prompt_body',
        'approval_request_body',
        'approval_response_body',
      ]) {
        expect(doc.content, isNot(contains(forbidden)));
      }
    });

    test('emits attachment display names only, never data URIs or raw paths', () {
      final rows = <Map<String, dynamic>>[
        {
          'id': 1,
          'role': 'user',
          'content': 'Please review these files',
          'submitted_attachments': const [
            UserMessageAttachment(
              name: 'diagram.png',
              target: 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAAB',
              isImage: true,
            ),
            UserMessageAttachment(
              name: '/srv/private/uploads/report.pdf',
              target: '/srv/private/uploads/report.pdf',
              isImage: false,
            ),
          ],
        },
        {
          'id': 2,
          'role': 'user',
          'content': [
            {'type': 'text', 'text': 'Inline screenshot'},
            {
              'type': 'image_url',
              'name': 'capture.jpg',
              'image_url': {
                'url': 'data:image/jpeg;base64,/9j/4AAQSkZJRgABAQAAAQABAAD',
              },
            },
          ],
        },
      ];

      final doc = buildConversationExport(
        rows: rows,
        metadata: metadata,
        options: const ConversationExportOptions(),
      );

      expect(doc.messageCount, 2);
      expect(doc.content, contains('[Image: diagram.png]'));
      expect(doc.content, contains('[File: report.pdf]'));
      expect(doc.content, contains('[Image: capture.jpg]'));
      expect(doc.content, isNot(contains('data:image/')));
      expect(doc.content, isNot(contains('iVBORw0KGgo')));
      expect(doc.content, isNot(contains('/srv/private/uploads/')));
    });

    test('omits tools by default and emits one safe summary line when enabled', () {
      final rows = <Map<String, dynamic>>[
        {'id': 1, 'role': 'user', 'content': 'Check API status'},
        {
          'id': 2,
          'role': 'assistant',
          'content': '',
          'tool_calls': [
            {
              'id': 'call_1',
              'function': {
                'name': 'http_request',
                'arguments': '{"header":"Authorization: Bearer secret_arg_1"}',
              },
            },
          ],
          'tool_call_labels': {
            'call_1': [
              {
                'text': 'Checked API status',
                'name': 'http_request',
                'preview': 'raw preview',
              },
            ],
          },
        },
        {
          'id': 3,
          'role': 'tool',
          'tool_call_id': 'call_1',
          'tool_name': 'http_request',
          'summary': 'Returned 200 OK\nwith api_key=leak_me_123',
          'duration_s': 1.25,
          'args': '{"password":"secret_arg_password"}',
          'content': 'RAW_TOOL_RESULT_SHOULD_NEVER_EXPORT',
          'display_content': 'DISPLAY_TOOL_TEXT_SHOULD_NEVER_EXPORT',
        },
        {'id': 4, 'role': 'assistant', 'content': 'The API is healthy.'},
      ];

      final withoutTools = buildConversationExport(
        rows: rows,
        metadata: metadata,
        options: const ConversationExportOptions(includeToolSummaries: false),
      );
      expect(withoutTools.messageCount, 2);
      expect(withoutTools.toolSummaryCount, 0);
      expect(withoutTools.content, isNot(contains('Checked API status')));
      expect(withoutTools.content, isNot(contains('RAW_TOOL_RESULT')));

      final withTools = buildConversationExport(
        rows: rows,
        metadata: metadata,
        options: const ConversationExportOptions(includeToolSummaries: true),
      );
      expect(withTools.messageCount, 2);
      expect(withTools.toolSummaryCount, 1);
      expect(
        withTools.content,
        contains(
          '- Tool: Checked API status — Returned 200 OK with api_key=[REDACTED] (1.3 s)',
        ),
      );
      expect(withTools.content, isNot(contains('secret_arg_1')));
      expect(withTools.content, isNot(contains('secret_arg_password')));
      expect(withTools.content, isNot(contains('RAW_TOOL_RESULT')));
      expect(withTools.content, isNot(contains('DISPLAY_TOOL_TEXT')));
      expect(withTools.content, isNot(contains('leak_me_123')));
      expect(withTools.redactedCount, 1);
    });

    test('supports plain text, notices, refused messages, truncation, and immutable bytes', () {
      final rows = <Map<String, dynamic>>[
        {
          'id': 1,
          'role': 'user',
          'content': 'Use Authorization: Bearer tok_secret_999',
          'timestamp': 1760796000,
        },
        {
          'id': 2,
          'role': 'assistant',
          'display_kind': 'model_switch',
          'content': 'switched',
        },
        {
          'id': 3,
          'role': 'assistant',
          'display_kind': 'content_refused',
          'display_metadata': {
            'content_refused': {'notice': 'Blocked by safety filter.'},
          },
          'content': 'refused body',
        },
      ];

      final doc = buildConversationExport(
        rows: rows,
        metadata: metadata,
        options: const ConversationExportOptions(
          format: ConversationExportFormat.plainText,
        ),
        truncated: true,
      );

      expect(doc.filename, 'release-checklist-20261018.txt');
      expect(doc.mimeType, 'text/plain');
      expect(doc.truncated, isTrue);
      expect(doc.messageCount, 3);
      expect(doc.redactedCount, 1);
      expect(doc.content, contains('Release Checklist'));
      expect(doc.content, contains('Profile: work'));
      expect(doc.content, contains('Project: Hermes'));
      expect(doc.content, contains('Note: Only the most recent saved history pages were included.'));
      expect(doc.content, contains('Authorization: [REDACTED]'));
      expect(doc.content, contains('Model changed'));
      expect(doc.content, contains('Blocked by safety filter.'));
      expect(utf8.decode(doc.bytes), doc.content);
      expect(() => doc.bytes[0] = 0, throwsUnsupportedError);
    });
  });
}

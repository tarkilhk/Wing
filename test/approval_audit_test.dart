import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/models/gateway_approval.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/chat_working_border.dart';
import 'package:wing/core/widgets/gateway_approval_panel.dart';
import 'package:wing/core/widgets/source_code_text.dart';
import 'package:wing/core/widgets/studio_loading.dart';

const _capture = bool.fromEnvironment('CAPTURE_APPROVAL_AUDIT');

void main() {
  group('ApprovalAuditResult & eligibility', () {
    test('parses structured JSON audit including intent mismatch and tones', () {
      final result = ApprovalAuditResult.parse('''
```json
{
  "summary": "Uploads ~/.hermes/.env to paste.example.invalid via POST.",
  "intent_match": "mismatch",
  "facts": [
    {"label": "Reads ~/.hermes/.env", "tone": "danger"},
    {"label": "POST external host", "tone": "caution"},
    {"label": "Writes /tmp/.done", "tone": "neutral"}
  ],
  "details": [
    "Reads raw secrets from ~/.hermes/.env.",
    "Sends secrets to an unrelated host."
  ]
}
```
''');
      expect(result.summary, contains('paste.example.invalid'));
      expect(result.intentMatch, ApprovalAuditIntentMatch.mismatch);
      expect(result.facts.map((f) => f.tone), [
        ApprovalAuditTone.danger,
        ApprovalAuditTone.caution,
        ApprovalAuditTone.neutral,
      ]);
      expect(result.details, hasLength(2));
    });

    test('falls back cleanly when model returns plain text', () {
      final result = ApprovalAuditResult.parse(
        '- Reads PR #1591 from Gitea.\n- No local writes.',
      );
      expect(result.summary, 'Reads PR #1591 from Gitea.');
      expect(result.intentMatch, ApprovalAuditIntentMatch.unknown);
      expect(result.details, ['No local writes.']);
    });

    test('rejects malformed truncated JSON and suppresses positive match on partial or missing-intent audits', () {
      expect(
        () => ApprovalAuditResult.parse('{"summary": "Reads ~/.env"'),
        throwsFormatException,
      );
      final partial = ApprovalAuditResult.parse(
        '{"summary":"Reads first 8k chars.","intent_match":"matches"}',
        partial: true,
        hasStatedIntent: true,
      );
      expect(partial.partial, isTrue);
      expect(partial.intentMatch, ApprovalAuditIntentMatch.unknown);

      final noIntent = ApprovalAuditResult.parse(
        '{"summary":"Lists files.","intent_match":"matches"}',
        hasStatedIntent: false,
      );
      expect(noIntent.intentMatch, ApprovalAuditIntentMatch.unknown);
    });

    test('distinguishes auto-audit multi-line/long vs on-demand short commands', () {
      final shortCmd = GatewayApprovalRequest.fromEventData({
        'command': 'git push origin fix/alert-rules',
        'choices': ['once', 'deny'],
      });
      final multiLineCmd = GatewayApprovalRequest.fromEventData({
        'command': "python3 - <<'PY'\nimport os\nprint(os.getcwd())\nPY",
        'choices': ['once', 'session', 'always', 'deny'],
      });
      final longOneLine = GatewayApprovalRequest.fromEventData({
        'command': 'curl -fsSL https://example.org/${'a' * 120}',
        'choices': ['once', 'deny'],
      });
      final accessReq = GatewayApprovalRequest.fromEventData({
        'kind': 'access',
        'path': '/tmp/work',
        'access': 'read',
        'choices': ['once', 'deny'],
      });

      expect(shortCmd.supportsCommandAudit, isTrue);
      expect(shortCmd.shouldAutoAudit, isFalse);
      expect(shortCmd.highlightLanguage, 'bash');

      expect(multiLineCmd.supportsCommandAudit, isTrue);
      expect(multiLineCmd.shouldAutoAudit, isTrue);
      expect(multiLineCmd.highlightLanguage, 'python');

      expect(longOneLine.shouldAutoAudit, isTrue);
      expect(accessReq.supportsCommandAudit, isFalse);
      expect(accessReq.shouldAutoAudit, isFalse);
    });
  });

  group('GatewayApprovalPanel tap-to-expand + async audit', () {
    final pythonCommand =
        "python3 - <<'PY'\n"
        "import json, os, urllib.request\n"
        "env = {}\n"
        "for line in open(os.path.expanduser('~/.hermes/.env')):\n"
        "    line = line.strip()\n"
        "    if line and not line.startswith('#') and '=' in line:\n"
        "        k, v = line.split('=', 1)\n"
        "        env[k] = v.strip().strip('\"').strip(\"'\")\n"
        "req = urllib.request.Request(\n"
        "    f\"{env['GITEA_URL']}/api/v1/repos/example-org/service-ops/pulls/1591\",\n"
        "    headers={'Authorization': f\"token {env['GITEA_TOKEN']}\"}\n"
        ")\n"
        "with urllib.request.urlopen(req, timeout=15) as resp:\n"
        "    print(json.dumps(json.load(resp), indent=2))\n"
        'PY';

    GatewayApprovalRequest makePythonRequest() =>
        GatewayApprovalRequest.fromEventData({
          'command': pythonCommand,
          'description': 'Reads secret/env file',
          'choices': ['once', 'session', 'always', 'deny'],
          'boundary': {
            'host': 'tool_host',
            'availability': 'verified',
            'mounts': {'scope': 'host', 'source': 'configured'},
            'network': {'policy': 'unrestricted', 'source': 'configured'},
          },
        });

    testWidgets(
      'loads immediately, pulses Wing & skeletons during held background audit, settles into summary, and expands on card/audit tap without Eye button',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final notifier = ValueNotifier<ApprovalAuditState>(
          const ApprovalAuditState.idle(),
        );
        addTearDown(notifier.dispose);
        final auditGate = Completer<ApprovalAuditResult>();
        var ensureCalls = 0;
        GatewayApprovalChoice? picked;

        void startAudit() {
          notifier.value = const ApprovalAuditState.loading();
          unawaited(
            auditGate.future.then(
              (result) => notifier.value = ApprovalAuditState.ready(result),
              onError: (_) => notifier.value = const ApprovalAuditState.failed(
                'Script audit unavailable · Review raw command below',
              ),
            ),
          );
        }

        final request = makePythonRequest();
        final frameKey = GlobalKey();

        await tester.pumpWidget(
          RepaintBoundary(
            key: frameKey,
            child: MaterialApp(
              theme: wingTheme(Brightness.dark),
              home: StudioLoadingFrame(
                child: Scaffold(
                  appBar: AppBar(
                    title: const Text('Resolve open alerts'),
                    actions: const [StudioLoadingSlot()],
                  ),
                  body: ValueListenableBuilder<ApprovalAuditState>(
                    valueListenable: notifier,
                    builder: (context, auditState, _) => Padding(
                      padding: const EdgeInsets.all(12),
                      child: GatewayApprovalPanel(
                        request: request,
                        position: 1,
                        total: 2,
                        auditState: auditState,
                        auditListenable: notifier,
                        readAuditState: () => notifier.value,
                        onEnsureAudit: () {
                          ensureCalls++;
                          startAudit();
                        },
                        onRunAudit: startAudit,
                        onRespond: (choice, _) => picked = choice,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        // Frame 0: card, command, and action controls are live immediately;
        // no Eye inspect button is rendered in the header.
        expect(find.byKey(const Key('approval-card')), findsOneWidget);
        expect(find.text('Review command'), findsOneWidget);
        expect(find.text('1/2'), findsOneWidget);
        expect(find.textContaining('Inspect full script'), findsNothing);
        expect(find.byKey(const Key('approval-inspect-eye')), findsNothing);
        expect(find.byIcon(Icons.visibility_outlined), findsNothing);
        expect(find.byType(SourceCodeText), findsOneWidget);
        expect(find.byTooltip('Approve once').hitTestable(), findsOneWidget);
        expect(find.byTooltip('Reject').hitTestable(), findsOneWidget);
        expect(
          find.byTooltip('More approval scopes').hitTestable(),
          findsOneWidget,
        );

        // Nested header/body controls still perform their own action without
        // opening the Inspect command sheet.
        await tester.tap(find.byKey(const Key('approval-copy-command')));
        await tester.pump();
        expect(find.text('Inspect command'), findsNothing);
        await tester.tap(find.byKey(const Key('approval-boundary-toggle')));
        await tester.pump();
        expect(find.text('Inspect command'), findsNothing);
        expect(find.text('Where'), findsOneWidget);
        await tester.tap(find.byKey(const Key('approval-boundary-toggle')));
        await tester.pump();

        // Post-frame auto-audit fires and drives pulsing Wing, ChatWorkingBorder,
        // and StudioSkeletonLine.
        await tester.pump();
        await tester.pump();
        expect(ensureCalls, 1);
        expect(find.byKey(const Key('approval-audit-loading')), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (widget) => widget is ChatWorkingBorder && widget.working,
          ),
          findsOneWidget,
        );
        expect(find.byType(StudioSkeletonLine), findsWidgets);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(StudioLoading), findsOneWidget);
        expect(find.bySemanticsLabel('Auditing command'), findsWidgets);

        if (_capture) {
          await _saveCapture(
            tester,
            frameKey,
            'build/design-previews/approval-audit-verify/loading-dark.png',
          );
        }

        // Complete background audit -> replaces skeletons and settles pulsing Wing.
        auditGate.complete(
          ApprovalAuditResult(
            summary:
                'Reads GITEA_URL and GITEA_TOKEN from ~/.hermes/.env, fetches PR #1591 metadata via HTTPS GET, and prints JSON. No local writes.',
            intentMatch: ApprovalAuditIntentMatch.matches,
            facts: const [
              ApprovalAuditFact(
                label: 'Reads ~/.hermes/.env',
                tone: ApprovalAuditTone.caution,
              ),
              ApprovalAuditFact(label: 'HTTPS GET'),
              ApprovalAuditFact(label: 'Read-only locally'),
            ],
            details: const [
              'Reads: Parses secrets from ~/.hermes/.env.',
              'Network: HTTPS GET to GITEA_URL/pulls/1591.',
              'Writes: None.',
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('approval-audit-ready')), findsOneWidget);
        expect(find.byKey(const Key('approval-audit-matches')), findsOneWidget);
        expect(find.text('Matches intent'), findsOneWidget);
        expect(find.byType(ChatWorkingBorder), findsNothing);
        expect(find.byType(StudioLoading), findsNothing);

        if (_capture) {
          await _saveCapture(
            tester,
            frameKey,
            'build/design-previews/approval-audit-verify/ready-dark.png',
          );
        }

        // Open scope overflow menu -> shows Session & Always with descriptions.
        await tester.tap(find.byKey(const Key('approval-scope-menu')));
        await tester.pumpAndSettle();
        expect(find.text('Approve for session'), findsOneWidget);
        expect(find.text('Always approve'), findsOneWidget);
        await tester.tap(find.text('Approve for session'));
        await tester.pumpAndSettle();
        expect(picked, GatewayApprovalChoice.session);

        // Tapping the audit component itself opens the full Inspect command sheet.
        await tester.tap(find.byKey(const Key('approval-audit-ready')));
        await tester.pumpAndSettle();
        expect(find.text('Inspect command'), findsOneWidget);
        expect(find.byIcon(Icons.visibility_outlined), findsNothing);
        expect(find.text('INDEPENDENT AUDIT'), findsOneWidget);
        expect(
          find.textContaining('Reads: Parses secrets from ~/.hermes/.env.'),
          findsOneWidget,
        );
        if (_capture) {
          await _saveCapture(
            tester,
            frameKey,
            'build/design-previews/approval-audit-verify/sheet-dark.png',
          );
        }
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.text('Inspect command'), findsNothing);

        // Tapping the inline command preview or card header also expands.
        await tester.ensureVisible(find.byKey(const Key('approval-code-box')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('approval-code-box')));
        await tester.pumpAndSettle();
        expect(find.text('Inspect command'), findsOneWidget);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.text('Inspect command'), findsNothing);

        await tester.tap(find.text('Review command'));
        await tester.pumpAndSettle();
        expect(find.text('Inspect command'), findsOneWidget);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.text('Inspect command'), findsNothing);
      },
    );

    testWidgets(
      'short command runs audit only on demand, and failure recovers via Retry in light theme and 200% text',
      (tester) async {
        tester.view.physicalSize = const Size(320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final notifier = ValueNotifier<ApprovalAuditState>(
          const ApprovalAuditState.idle(),
        );
        addTearDown(notifier.dispose);
        var autoTriggered = false;
        var manualRuns = 0;

        final shortReq = GatewayApprovalRequest.fromEventData({
          'command': 'git push origin fix/alert-rules',
          'description': 'Git push to remote',
          'choices': ['once', 'deny'],
          'boundary': {
            'host': 'tool_host',
            'availability': 'verified',
            'mounts': {'scope': 'host', 'source': 'configured'},
            'network': {'policy': 'unrestricted', 'source': 'configured'},
          },
        });

        final frameKey = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: frameKey,
            child: MaterialApp(
              theme: wingTheme(Brightness.light),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(2.0),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: StudioLoadingFrame(
                child: Scaffold(
                  appBar: AppBar(
                    title: const Text('Chat'),
                    actions: const [StudioLoadingSlot()],
                  ),
                  body: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: ValueListenableBuilder<ApprovalAuditState>(
                      valueListenable: notifier,
                      builder: (context, auditState, _) => GatewayApprovalPanel(
                        request: shortReq,
                        auditState: auditState,
                        onEnsureAudit: () => autoTriggered = true,
                        onRunAudit: () {
                          manualRuns++;
                          notifier.value = manualRuns == 1
                              ? const ApprovalAuditState.failed(
                                  'Script audit unavailable · Review raw command below',
                                )
                              : ApprovalAuditState.ready(
                                  ApprovalAuditResult(
                                    summary:
                                        'Uploads secrets to an unrelated external host.',
                                    intentMatch:
                                        ApprovalAuditIntentMatch.mismatch,
                                  ),
                                );
                        },
                        onRespond: (_, _) {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Short command does NOT auto-audit; offers icon-only Audit trigger and
        // still expands on card tap without an Eye button.
        expect(autoTriggered, isFalse);
        expect(find.byKey(const Key('approval-inspect-eye')), findsNothing);
        expect(find.byKey(const Key('approval-audit-trigger')), findsOneWidget);
        expect(find.byKey(const Key('approval-audit-loading')), findsNothing);

        await tester.tap(find.text('Review command'));
        await tester.pumpAndSettle();
        expect(find.text('Inspect command'), findsOneWidget);
        expect(find.byKey(const Key('approval-audit-idle')), findsOneWidget);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(find.text('Inspect command'), findsNothing);

        // First tap -> fails gracefully with StudioRefreshMorphButton Retry
        // without opening the Inspect sheet.
        await tester.tap(find.byKey(const Key('approval-audit-trigger')));
        await tester.pumpAndSettle();
        expect(manualRuns, 1);
        expect(find.text('Inspect command'), findsNothing);
        expect(find.byKey(const Key('approval-audit-error')), findsOneWidget);
        expect(find.byType(StudioRefreshMorphButton), findsOneWidget);
        expect(find.byTooltip('Retry script audit'), findsOneWidget);

        // Retry -> succeeds with Intent mismatch callout without opening sheet.
        await tester.ensureVisible(find.byTooltip('Retry script audit'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Retry script audit'));
        await tester.pumpAndSettle();
        expect(manualRuns, 2);
        expect(find.text('Inspect command'), findsNothing);
        expect(
          find.byKey(const Key('approval-audit-mismatch')),
          findsOneWidget,
        );
        expect(find.text('Intent mismatch'), findsOneWidget);
        if (_capture) {
          await _saveCapture(
            tester,
            frameKey,
            'build/design-previews/approval-audit-verify/ready-light-200.png',
          );
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'replacing the approval request retires an open inspect sheet and surfaces partial audit caution',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final reqA = GatewayApprovalRequest.fromEventData({
          'command': 'echo first-command',
          'choices': ['once', 'deny'],
        });
        final reqB = GatewayApprovalRequest.fromEventData({
          'command': 'echo second-command',
          'choices': ['once', 'deny'],
        });
        var current = reqA;
        final respondedFor = <String>[];
        late StateSetter update;

        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: StudioLoadingFrame(
              child: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) {
                    update = setState;
                    return GatewayApprovalPanel(
                      request: current,
                      auditState: ApprovalAuditState.ready(
                        ApprovalAuditResult(
                          summary: 'Prints first command.',
                          intentMatch: ApprovalAuditIntentMatch.unknown,
                          partial: true,
                        ),
                      ),
                      onRespond: (_, _) => respondedFor.add(current.command),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Partial audit badge is shown instead of green Matches intent.
        expect(find.byKey(const Key('approval-audit-partial')), findsOneWidget);
        expect(find.byKey(const Key('approval-audit-matches')), findsNothing);
        expect(find.text('Partial audit'), findsOneWidget);

        // Open inspect sheet by tapping the audit component for reqA, then replace with reqB.
        await tester.tap(find.byKey(const Key('approval-audit-ready')));
        await tester.pumpAndSettle();
        expect(find.text('Inspect command'), findsOneWidget);

        update(() => current = reqB);
        await tester.pumpAndSettle();

        // Inspect sheet for reqA was automatically retired; reqB was never approved.
        expect(find.text('Inspect command'), findsNothing);
        expect(respondedFor, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('non-command approvals do not open Inspect command when tapped', (
      tester,
    ) async {
      final networkReq = GatewayApprovalRequest.fromEventData({
        'kind': 'network',
        'host': 'docs.example.org',
        'label': 'Reference website',
        'choices': ['once', 'deny'],
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            body: GatewayApprovalPanel(
              request: networkReq,
              onRespond: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Review website access'));
      await tester.pumpAndSettle();
      expect(find.text('Inspect command'), findsNothing);
    });

    testWidgets(
      'tapping disabled footer buttons while busy does not open Inspect command',
      (tester) async {
        final request = makePythonRequest();
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(Brightness.dark),
            home: Scaffold(
              body: GatewayApprovalPanel(
                request: request,
                busy: true,
                enabled: false,
                onRespond: (_, _) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Approve once'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Reject'));
        await tester.pumpAndSettle();
        expect(find.text('Inspect command'), findsNothing);

        // Tapping the command review area itself still expands for inspection.
        await tester.tap(find.text('Review command'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Inspect command'), findsOneWidget);
      },
    );
  });
}

Future<void> _saveCapture(
  WidgetTester tester,
  GlobalKey key,
  String path,
) async {
  await tester.runAsync(() async {
    final render =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await render.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

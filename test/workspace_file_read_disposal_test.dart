import 'package:wing/core/services/bots_session.dart';
import 'package:wing/core/services/owned_remote_files.dart';
import 'package:wing/core/services/transcript_resource_session.dart';
import 'package:wing/core/models/profile_session_key.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_access.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/screens/profile_workspace_screen.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/remote_files_client.dart';

import 'answer_versions_test.dart' show AnswerHost;
import 'helpers/pump_markdown_widget.dart';

final _samplePng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// Holds each file download behind a completer so tests can observe slow loads.
class _ControlledDownloadClient extends http.BaseClient {
  final requests = <http.BaseRequest>[];
  final pending = <String, List<Completer<Uint8List>>>{};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    final path = request.url.queryParameters['path'] ?? '';
    final completer = Completer<Uint8List>();
    pending.putIfAbsent(path, () => []).add(completer);
    final bytes = await completer.future;
    return http.StreamedResponse(
      Stream.value(bytes),
      200,
      contentLength: bytes.length,
    );
  }
}

/// Returns headers immediately, then stalls the response body indefinitely.
/// Closing this fake client deliberately does not cancel its stream: the test
/// checks that the production read transport actually cancels its subscription.
class _StalledBodyClient extends http.BaseClient {
  final requests = <http.BaseRequest>[];
  late final body = StreamController<List<int>>(
    onCancel: () => bodyCancelled = true,
  );
  bool bodyCancelled = false;
  int closeCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    return http.StreamedResponse(body.stream, 200, contentLength: 1024);
  }

  @override
  void close() => closeCount++;
}

class _FileReadController extends ProfileWorkspaceController {
  _FileReadController(
    SharedPreferences preferences,
    this.host,
    this.transport, {
    required super.appPreferences,
  }) : super(
         access: ConnectionAccess(
           connection: SavedConnection(
             id: 'file-reader',
             label: 'File reader',
             host: 'localhost',
             port: 1,
             apiKey: '',
           ),
           dashboardOAuth: null,
         ),
         connectionIdentity: 'file-reader-owner',
         preferences: preferences,
         gatewayFactory: host.gateway,
       );

  final http.Client transport;
  final AnswerHost host;

  @override
  TranscriptResourceSession traceResources(ProfileSessionKey key) {
    final files = RemoteFilesClient(
      dashboard: DashboardClient(
        host: 'localhost',
        proxied: true,
        httpClient: transport,
        readTimeout: const Duration(minutes: 1),
      ),
    );
    final gateway = host.gateway(key.workspace);
    return TranscriptResourceSession(
      files: OwnedRemoteFiles(
        source: files,
        profileName: key.workspace.profileName,
        storedSessionId: key.sessionId,
        release: files.close,
      ),
      readHistory: (offset, beforeCursor) => gateway.history(
        key.sessionId,
        offset: offset,
        beforeCursor: beforeCursor,
      ),
      createSkillReader: gateway.skillReader,
    );
  }
}

void main() {
  for (final attachmentImage in [false, true]) {
    testWidgets(
      'workspace removal aborts a stalled ${attachmentImage ? 'attachment image' : 'inline download'}',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final appPreferences = AppPreferences(preferences);
        addTearDown(appPreferences.dispose);
        final transport = _StalledBodyClient();
        final host = AnswerHost();
        final path = attachmentImage
            ? '/output/picture.png'
            : '/output/report.pdf';
        host.histories['a/original'] = [
          {
            'role': attachmentImage ? 'user' : 'assistant',
            'text': attachmentImage
                ? '@image:$path'
                : '[Download report]($path)',
            'row_id': 1,
          },
        ];
        final controller = _FileReadController(
          preferences,
          host,
          transport,
          appPreferences: appPreferences,
        );
        addTearDown(() async {
          controller.dispose();
          await transport.body.close();
        });
        await controller.initialize();
        await controller.openSession(
          ProfileSessionKey(controller.current!.scope, 'original'),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: ProfileWorkspaceScreen(
              createBotsSession: () => BotsSession((_) async => const []),
              controller: controller,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        await tester.settleMarkdown();
        if (!attachmentImage) {
          final download = find.byTooltip('Download');
          expect(download, findsOneWidget);
          await tester.ensureVisible(download);
          await tester.tap(download);
        }
        await tester.pump(const Duration(milliseconds: 100));
        expect(transport.requests, hasLength(1));
        expect(transport.requests.single.url.path, '/api/fs/download');
        expect(transport.requests.single.url.queryParameters, {
          'path': path,
          'profile': 'a',
          'session_id': 'original',
        });
        expect(transport.body.hasListener, isTrue);
        expect(transport.bodyCancelled, isFalse);
        expect(transport.closeCount, 0);

        // No deadline elapses; disposing the UI owner must stop this read now.
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        expect(transport.bodyCancelled, isTrue);
        expect(transport.closeCount, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'reopening a chat from Chats loads slow attachment and inline images without flashing an error',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final appPreferences = AppPreferences(preferences);
      addTearDown(appPreferences.dispose);
      final transport = _ControlledDownloadClient();
      final host = AnswerHost();
      host.histories['a/original'] = [
        {
          'role': 'user',
          'text': '@image:/output/photo.png\nCheck this area',
          'row_id': 1,
        },
        {
          'role': 'assistant',
          'text': 'Here is the diagram:\n\n![Diagram](/output/diagram.png)',
          'row_id': 2,
        },
      ];
      final controller = _FileReadController(
        preferences,
        host,
        transport,
        appPreferences: appPreferences,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      final key = ProfileSessionKey(controller.current!.scope, 'original');
      await controller.openSession(key);
      controller.showList();
      expect(controller.current?.chat, isNull);

      host.resumeDelay = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(
          home: ProfileWorkspaceScreen(
            createBotsSession: () => BotsSession((_) async => const []),
            controller: controller,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final chatRow = find.text('Original chat').first;
      expect(chatRow, findsOneWidget);
      await tester.tap(chatRow);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.settleMarkdown();
      await tester.pump(const Duration(milliseconds: 50));

      // Chat is mounted via notificationChat while resume is still held.
      expect(controller.notificationChat, isNotNull);
      expect(controller.current?.chat, isNull);
      expect(transport.pending['/output/photo.png'], hasLength(1));
      expect(transport.pending['/output/diagram.png'], hasLength(1));
      expect(find.text('Can’t load image'), findsNothing);
      expect(find.text('This image could not be previewed.'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsWidgets);

      // Finishing chat open must keep slow in-flight downloads uninterrupted.
      host.resumeDelay!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.settleMarkdown();
      await tester.pump(const Duration(milliseconds: 50));

      expect(controller.notificationChat, isNull);
      expect(controller.current?.chat?.key, key);
      expect(transport.requests, hasLength(2));
      expect(find.text('Can’t load image'), findsNothing);
      expect(find.text('This image could not be previewed.'), findsNothing);

      // Deliver both slow image responses and confirm both render cleanly.
      transport.pending['/output/photo.png']!.single.complete(_samplePng);
      transport.pending['/output/diagram.png']!.single.complete(_samplePng);
      for (var attempt = 0; attempt < 200; attempt++) {
        await tester.pump();
        if (find.byType(Image).evaluate().length == 2) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Can’t load image'), findsNothing);
      expect(find.text('This image could not be previewed.'), findsNothing);
      expect(find.byType(Image), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );
}

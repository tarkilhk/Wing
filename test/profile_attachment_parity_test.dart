import 'support/composer_fixture.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_access.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/attachment_draft.dart';
import 'package:wing/core/models/composer_reference.dart';
import 'package:wing/core/models/queued_prompt_draft.dart';
import 'package:wing/core/models/reading_snapshot_message.dart';
import 'package:wing/core/models/user_message_content.dart';
import 'package:wing/core/services/android_share_intent_service.dart';
import 'package:wing/core/services/attachment_draft_service.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/ws_client.dart';
import 'profile_workspace_controller_test.dart' show Host;

void main() {
  late Host host;
  late ProfileWorkspaceController controller;
  late AppPreferences appPreferences;
  late ProfileChat chat;
  late Directory cache;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    cache = await Directory.systemTemp.createTemp('hermes-attachment-parity-');
    host = Host();
    final preferences = await SharedPreferences.getInstance();
    appPreferences = AppPreferences(preferences);
    controller = ProfileWorkspaceController(
      access: ConnectionAccess(
        connection: SavedConnection(
          id: 'host',
          label: 'Host',
          host: 'localhost',
          port: 1,
          apiKey: '',
        ),
        dashboardOAuth: null,
      ),
      connectionIdentity: 'attachment-parity',
      preferences: preferences,
      appPreferences: appPreferences,
      gatewayFactory: host.gateway,
      attachmentService: AttachmentDraftService(
        cacheDirectoryProvider: () async => Directory('${cache.path}/drafts'),
      ),
    );
    await controller.initialize();
    chat = await controller.createChat(canDispatch: () => true);
    emitChatEvent(controller, chat, 'message.start');
    emitChatEvent(controller, chat, 'session.info', {
      'open_requests': [],
      'running': false,
    });
  });
  tearDown(() async {
    controller.dispose();
    appPreferences.dispose();
    await cache.delete(recursive: true);
  });

  Future<AttachmentDraft> attach(String name, {bool image = false}) async {
    final file = File('${cache.path}/$name');
    await file.writeAsBytes([1, 2, 3, 4]);
    final draft = AttachmentDraft(
      id: name,
      cachedPath: file.path,
      name: name,
      byteLength: 4,
      mediaType: image ? 'image/png' : 'text/plain',
      kind: image ? AttachmentDraftKind.image : AttachmentDraftKind.genericFile,
      sanitized: image,
    );
    await restoreComposerFixture(
      chat: chat,
      preferences: controller.preferences,
      appendAttachments: [draft],
    );
    return draft;
  }

  test(
    'selected public certificate uses normal attachment submission',
    () async {
      final file = File('${cache.path}/certificate.pem');
      await file.writeAsString('Synthetic public certificate');
      await chat.composer.addFiles([
        (path: file.path, name: 'certificate.pem'),
      ]);
      await controller.send(chat);
      final upload = host.calls.singleWhere((call) => call.$2 == 'file.attach');
      expect(upload.$3['name'], 'certificate.pem');
      expect(
        host.calls.where((call) => call.$2 == 'prompt.submit'),
        hasLength(1),
      );
      expect(chat.composer.observation.attachments, isEmpty);
    },
  );

  test('images use Desktop image bytes and an image-only prompt', () async {
    await attach('picture.png', image: true);
    await controller.send(chat);
    final upload = host.calls.singleWhere(
      (call) => call.$2 == 'image.attach_bytes',
    );
    expect(upload.$3, {
      'profile': 'a',
      'session_id': chat.runtime.runtimeId,
      'filename': 'picture.png',
      'content_base64': base64Encode([1, 2, 3, 4]),
    });
    expect(host.calls.where((call) => call.$2 == 'file.attach'), isEmpty);
    expect(
      host.calls.singleWhere((call) => call.$2 == 'prompt.submit').$3['text'],
      'What do you see in this image?',
    );
    expect(chat.composer.observation.attachments, isEmpty);
    final sent = UserMessageContent.fromMessage(chat.reading.messages.last);
    expect(sent.text, isEmpty);
    expect(sent.attachments.single.name, 'picture.png');
    expect(sent.attachments.single.target, '/profile/images/upload.png');
    expect(sent.attachments.single.isImage, isTrue);
  });

  test('mixed receipts keep each image path and MIME paired on send', () async {
    const document = '@file:/profile/uploads/report.txt';
    host.fileAttachReference = (_) => document;
    await attach('report.txt');
    await attach('picture.png', image: true);
    await controller.updateDraft(chat, 'Compare these');

    await controller.send(chat);

    final payload = host.calls
        .singleWhere((call) => call.$2 == 'prompt.submit')
        .$3;
    expect(payload['text'], '$document\n\nCompare these');
    expect(payload['attachments'], [
      {'path': '/profile/images/upload.png', 'mime': 'image/png'},
    ]);
    final sent = UserMessageContent.fromMessage(chat.reading.messages.last);
    expect(sent.attachments.map((item) => (item.name, item.isImage)), [
      ('report.txt', false),
      ('picture.png', true),
    ]);
  });

  for (final retry in [false, true]) {
    test(
      '21 MiB shared video ${retry ? 'resumes' : 'sends'} as a native attachment',
      () async {
        const name = 'shared.mp4';
        const size = 21 * 1024 * 1024;
        const remoteDirectory = '/home/hermes/.hermes/attachments';
        const reference = '@file:$remoteDirectory/$name';
        final source = File('${cache.path}/$name');
        final file = await source.open(mode: FileMode.write);
        await file.truncate(size);
        await file.close();
        host.fileAttachReference = (_) => reference;
        host.readComposerReference = (endpoint, query) async {
          if (endpoint == 'profiles') return {'profiles': []};
          expect(endpoint, 'files');
          return {
            'path': remoteDirectory,
            'entries': [
              {
                'path': '$remoteDirectory/$name',
                'name': name,
                'is_directory': false,
                'size': size,
                'mime_type': 'video/mp4',
              },
            ],
          };
        };
        if (retry) {
          final uploaded = AttachmentDraft(
            id: 'video',
            cachedPath: source.path,
            name: name,
            byteLength: size,
            mediaType: 'video/mp4',
            kind: AttachmentDraftKind.genericFile,
            status: AttachmentDraftStatus.attached,
            refText: reference,
          );
          await restoreComposerFixture(
            chat: chat,
            preferences: controller.preferences,
            appendQueued: [
              QueuedPromptDraft(text: '', attachments: [uploaded]),
            ],
            paused: true,
          );
          host.running = false;
          await controller.resumeQueue(chat);
        } else {
          await controller.stageSharedDraft(
            chat,
            AndroidSharePayload(
              files: [
                AndroidSharedFile(
                  path: source.path,
                  name: name,
                  mediaType: 'video/mp4',
                  byteLength: size,
                ),
              ],
            ),
          );
          await controller.send(chat);
        }

        expect(chat.runtime.error, isNull);
        final wire = host.calls.singleWhere(
          (call) => call.$2 == 'prompt.submit',
        );
        expect(wire.$3['text'], reference);
        expect(
          host.calls.where((call) => call.$2 == 'file.attach'),
          hasLength(retry ? 0 : 1),
        );
        expect(
          host.reads.where(
            (read) => read.$1 == 'files' || read.$1 == 'files/read',
          ),
          isEmpty,
        );
        expect(chat.composer.observation.queue, isEmpty);
        expect(
          UserMessageContent.fromMessage(
            chat.reading.messages.last,
          ).attachments.single.name,
          name,
        );
      },
    );
  }

  test(
    'native attachments and inline references survive saved history',
    () async {
      const native = '@file:/home/hermes/.hermes/attachments/shared.mp4';
      const selected = '@file:/work/notes.txt';
      const authored = 'Watch the video with $selected';
      await attach('shared.mp4');
      host.fileAttachReference = (_) => native;
      host.readComposerReference = (endpoint, query) async {
        if (endpoint == 'profiles') return {'profiles': []};
        if (endpoint == 'files') {
          expect(query['path'], '/work');
          return {
            'path': '/work',
            'entries': [
              {
                'path': '/work/notes.txt',
                'name': 'notes.txt',
                'is_directory': false,
                'size': 4,
                'mime_type': 'text/plain',
              },
            ],
          };
        }
        expect(endpoint, 'files/read');
        expect(query['path'], '/work/notes.txt');
        return {
          'path': '/work/notes.txt',
          'size': 4,
          'data_url': 'data:text/plain;base64,bm90ZQ==',
        };
      };
      await controller.updateDraft(chat, authored);
      await controller.send(chat);
      expect(chat.runtime.error, isNull);
      final submit = host.calls.singleWhere(
        (call) => call.$2 == 'prompt.submit',
      );
      final wire = submit.$3['text'] as String;
      expect(wire, startsWith('$native\n\n'));
      expect(PreparedComposerMessage.parse(wire)!.context, endsWith('\nnote'));
      final saved = {
        'role': 'user',
        'content':
            '$wire\n\n--- Attached Context ---\n\n📎 $native (video/mp4)',
      };
      for (final row in [saved, projectReadingSnapshotMessage(saved)]) {
        final rendered = UserMessageContent.fromMessage(row);
        expect(rendered.text, authored);
        expect(rendered.attachments.single.name, 'shared.mp4');
        expect(
          PreparedComposerMessage.fromContent(
            row['content'],
          )!.references.single.target,
          '/work/notes.txt',
        );
      }
      expect(
        PreparedComposerMessage.fromContent(
          projectReadingSnapshotMessage(saved)['content'],
        )!.context,
        isEmpty,
      );
    },
  );

  test(
    'mixed attachments put file references before the user prompt',
    () async {
      await attach('picture.png', image: true);
      await attach('notes.txt');
      await controller.updateDraft(chat, 'Read these.');
      await controller.send(chat);
      expect(
        host.calls.where((call) => call.$2 == 'image.attach_bytes').length,
        1,
      );
      expect(
        host.calls.singleWhere((call) => call.$2 == 'prompt.submit').$3['text'],
        'attached:notes.txt\n\nRead these.',
      );
      final sent = UserMessageContent.fromMessage(chat.reading.messages.last);
      expect(sent.text, 'Read these.');
      expect(sent.attachments.map((file) => file.name), [
        'picture.png',
        'notes.txt',
      ]);
      expect(sent.attachments.last.extension, 'TXT');
    },
  );

  test('rejected image stays unsent and retains its cache', () async {
    final draft = await attach('picture.png', image: true);
    host.imageAttachResult = {'attached': false, 'message': 'Image rejected'};
    await controller.send(chat);
    expect(host.calls.where((call) => call.$2 == 'prompt.submit'), isEmpty);
    expect(
      chat.composer.observation.queue.single.attachments.single.status,
      AttachmentDraftStatus.failed,
    );
    expect(await File(draft.cachedPath).exists(), isTrue);
    expect(chat.runtime.error, contains('Image rejected'));
  });

  test(
    'retry after a later file fails does not attach the image twice',
    () async {
      await attach('picture.png', image: true);
      await attach('notes.txt');
      host.fileAttachFails = true;
      await controller.send(chat);
      expect(host.calls.where((call) => call.$2 == 'prompt.submit'), isEmpty);
      expect(chat.composer.observation.attachments, isEmpty);
      expect(chat.composer.observation.queue, hasLength(1));
      expect(chat.composer.observation.paused, isTrue);
      host
        ..fileAttachFails = false
        ..running = false;
      await controller.resumeQueue(chat);
      expect(
        host.calls.where((call) => call.$2 == 'image.attach_bytes').length,
        1,
      );
      expect(host.calls.where((call) => call.$2 == 'prompt.submit').length, 1);
      expect(host.calls.where((call) => call.$2 == 'file.attach').length, 2);
      expect(chat.composer.observation.queue, isEmpty);
      expect(await File('${cache.path}/picture.png').exists(), isFalse);
      expect(await File('${cache.path}/notes.txt').exists(), isFalse);
    },
  );

  test(
    'discarding a failed outbox message drops its uploaded image reference',
    () async {
      final image = await attach('picture.png', image: true);
      final notes = await attach('notes.txt');
      host.fileAttachFails = true;
      await controller.send(chat);
      expect(chat.composer.observation.attachments, isEmpty);
      final outgoing = chat.composer.observation.queue.single;
      expect(outgoing.attachments.map((file) => file.id), [image.id, notes.id]);
      expect(outgoing.submissionUncertain, isFalse);
      await controller.updateDraft(chat, 'Fresh composer');
      await controller.removeQueuedPrompt(chat, outgoing.id);
      // Canonical image uploads are references owned by the submission.
      // Removing unsent work drops its reference without mutating another turn.
      expect(host.calls.where((call) => call.$2 == 'image.detach'), isEmpty);
      expect(chat.composer.observation.attachments, isEmpty);
      expect(chat.composer.observation.queue, isEmpty);
      expect(chat.composer.observation.text, 'Fresh composer');
      expect(await File(image.cachedPath).exists(), isFalse);
      expect(await File(notes.cachedPath).exists(), isFalse);
      expect(host.calls.where((call) => call.$2 == 'prompt.submit'), isEmpty);
      host
        ..fileAttachFails = false
        ..running = false;
      await controller.resumeQueue(chat);
      await controller.send(chat);
      expect(
        host.calls.where((call) => call.$2 == 'prompt.submit'),
        hasLength(1),
      );
      expect(
        host.calls.where((call) => call.$2 == 'image.attach_bytes'),
        hasLength(1),
      );
      final fresh = host.calls
          .singleWhere((call) => call.$2 == 'prompt.submit')
          .$3;
      expect(fresh['text'], 'Fresh composer');
      expect(fresh.containsKey('attachments'), isFalse);
    },
  );

  test('replacement runtime reuploads the retained image bytes', () async {
    final image = await attach('picture.png', image: true);
    await attach('notes.txt');
    host.fileAttachFails = true;
    await controller.send(chat);
    expect(await File(image.cachedPath).exists(), isTrue);
    expect(chat.composer.observation.attachments, isEmpty);
    expect(
      chat.composer.observation.queue.single.attachments.first.id,
      image.id,
    );
    expect(chat.composer.observation.queue.single.submissionUncertain, isFalse);
    host
      ..sessionCreates = 2
      ..fileAttachFails = false
      ..running = false;
    await controller.resumeQueue(chat);
    final uploads = host.calls.where((call) => call.$2 == 'image.attach_bytes');
    expect(uploads.length, 2);
    expect(chat.runtime.runtimeId, 'a-replacement-runtime');
    expect(uploads.last.$3['session_id'], chat.runtime.runtimeId);
    expect(uploads.last.$3['content_base64'], base64Encode([1, 2, 3, 4]));
    expect(host.calls.where((call) => call.$2 == 'prompt.submit').length, 1);
    expect(chat.composer.observation.queue, isEmpty);
    expect(await File(image.cachedPath).exists(), isFalse);
  });

  for (final reason in ['request_timeout', 'connection_closed']) {
    test(
      'file.attach $reason reports a readable upload error and keeps retryable work queued',
      () async {
        await attach('clip.mp4');
        host.fileAttachError = JsonRpcError(
          'file.attach',
          reason == 'request_timeout'
              ? 'Timeout'
              : 'Desktop gateway connection closed',
          reason: reason,
        );
        await controller.send(chat);

        expect(chat.runtime.error, isNotNull);
        expect(chat.runtime.error, isNot(contains('JsonRpcError')));
        expect(chat.runtime.error, contains('clip.mp4'));
        final queued = chat.composer.observation.queue.single;
        expect(queued.attachments.single.status, AttachmentDraftStatus.failed);
        expect(
          queued.attachments.single.error,
          isNot(contains('JsonRpcError')),
        );
        expect(queued.attachments.single.error, contains('clip.mp4'));
      },
    );
  }
}

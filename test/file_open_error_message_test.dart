import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/file_open_error_message.dart';
import 'package:wing/core/services/platform_share.dart';
import 'package:http/http.dart' as http;

void main() {
  test('share admission explains the active sheet without blaming Hermes', () {
    const busy = PlatformShareBusy();
    expect(
      fileOpenErrorMessage(busy),
      'Finish the current share sheet, then try again.',
    );
    expect(canRetryFileOpen(busy), isFalse);
  });

  test('classifies file-open failures without exposing exception details', () {
    expect(
      fileOpenErrorMessage(const DashboardHttpException(400, 'private/path')),
      'Hermes rejected this file path. Ask Hermes for the full path or a new link.',
    );
    expect(
      fileOpenErrorMessage(const DashboardHttpException(401, 'private/path')),
      'Hermes could not authenticate this session. Reconnect, then try again.',
    );
    expect(
      fileOpenErrorMessage(const DashboardHttpException(500, 'private/path')),
      'Hermes could not open this file right now. Try again shortly.',
    );
    expect(
      fileOpenErrorMessage(TimeoutException('private timeout details')),
      'Hermes could not be reached. Check your connection, then try again.',
    );
    expect(
      fileOpenErrorMessage(const SocketException('private socket details')),
      'Hermes could not be reached. Check your connection, then try again.',
    );
    expect(
      fileOpenErrorMessage(
        http.ClientException('private client details', Uri.parse('https://x')),
      ),
      'Hermes could not be reached. Check your connection, then try again.',
    );
    expect(
      fileOpenErrorMessage(StateError('private fallback details')),
      'This file could not be opened. Try again, or refresh the chat.',
    );
  });

  test('classifies file-save failures without blaming Hermes or file opening', () {
    expect(
      fileSaveErrorMessage(
        PlatformException(
          code: 'explorer_not_found',
          message: 'private plugin details',
        ),
      ),
      'No file manager is available to save this file on this device.',
    );
    expect(
      fileSaveErrorMessage(
        PlatformException(code: 'already_active', message: 'private details'),
      ),
      'Finish the current file picker, then try again.',
    );
    expect(
      fileSaveErrorMessage(
        PlatformException(
          code: 'Error while saving file',
          message: 'private io details',
        ),
      ),
      'This file could not be saved on this device. Try again.',
    );
    expect(
      fileSaveErrorMessage(const DashboardHttpException(403, 'private/path')),
      'Hermes denied access to this file. Ask Hermes for an accessible copy.',
    );
    expect(
      fileSaveErrorMessage(const DashboardHttpException(500, 'private/path')),
      'Hermes could not download this file right now. Try again shortly.',
    );
    expect(
      fileSaveErrorMessage(const SocketException('private socket details')),
      'Hermes could not be reached. Check your connection, then try again.',
    );
    expect(
      fileSaveErrorMessage(StateError('private fallback details')),
      'This file could not be saved. Try again.',
    );
  });

  test('offers retry only for failures that may clear without a new file', () {
    expect(
      canRetryFileOpen(const DashboardHttpException(400, 'private/path')),
      isFalse,
    );
    expect(
      canRetryFileOpen(const DashboardHttpException(403, 'private/path')),
      isFalse,
    );
    expect(
      canRetryFileOpen(const DashboardHttpException(404, 'private/path')),
      isFalse,
    );
    expect(
      canRetryFileOpen(const DashboardHttpException(401, 'private/path')),
      isTrue,
    );
    expect(
      canRetryFileOpen(const DashboardHttpException(503, 'private/path')),
      isTrue,
    );
    expect(canRetryFileOpen(TimeoutException('private details')), isTrue);
  });
}

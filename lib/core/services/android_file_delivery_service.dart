import 'package:flutter/services.dart';

import 'remote_files_client.dart';

/// Hands an already authenticated download to an installed Android viewer.
class AndroidFileDeliveryService {
  static const channelName = 'com.tarkilhk.wing/file_delivery';
  static const _maxBytes = maxFilePreviewBytes;

  final MethodChannel _channel;

  const AndroidFileDeliveryService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  /// Lets Android choose an installed viewer; false means none was available.
  Future<bool> openInApp(RemoteFileDownload file, {String? mimeType}) async {
    if (file.bytes.isEmpty || file.bytes.length > _maxBytes) {
      throw StateError('This file could not be opened on this device.');
    }
    try {
      return await _channel.invokeMethod<bool>('openInApp', {
            'filename': file.filename,
            'mimeType': ?mimeType,
            'bytes': file.bytes,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      throw StateError('This file could not be opened on this device.');
    }
  }
}

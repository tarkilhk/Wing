import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'file_open_error_message.dart';
import 'remote_files_client.dart';

/// Single owner of PDF resource detection across chat outputs, Library and Files.
bool isPdfResource({String? path, String? label, String? mimeType}) {
  final normalizedMime = mimeType?.split(';').first.trim().toLowerCase();
  if (normalizedMime == 'application/pdf') return true;
  bool hasPdfExtension(String? value) {
    if (value == null) return false;
    return value.trim().toLowerCase().endsWith('.pdf');
  }

  return hasPdfExtension(label) || hasPdfExtension(path);
}

class PdfDocument {
  final String id;
  final int pageCount;

  const PdfDocument(this.id, this.pageCount);
}

/// Temporary native PDF resources, released when the reader closes.
class PdfPreviewService {
  static const channelName = 'com.tarkilhk.wing/pdf_preview';
  final MethodChannel _channel;

  const PdfPreviewService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  PdfPreviewReader createReader(
    Future<RemoteFileDownload> Function() download, {
    Future<bool> Function(RemoteFileDownload file)? openInApp,
    Future<void> Function(RemoteFileDownload file)? share,
    Future<bool> Function(RemoteFileDownload file)? save,
  }) => PdfPreviewReader._(this, download, openInApp, share, save);

  Future<PdfDocument> open(Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > maxFilePreviewBytes) {
      throw StateError('This PDF could not be displayed.');
    }
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('open', {
        'bytes': bytes,
      });
      final id = result?['documentId'];
      final pages = result?['pageCount'];
      if (id is String && id.isNotEmpty) {
        if (pages is int && pages > 0) return PdfDocument(id, pages);
        await close(PdfDocument(id, 0));
      }
    } on PlatformException {
      // Native decoder errors can contain paths or document details.
    } on MissingPluginException {
      // External viewers remain available on unsupported platforms.
    }
    throw StateError('This PDF could not be displayed.');
  }

  Future<Uint8List> render(PdfDocument document, int page) async {
    if (page < 0 || page >= document.pageCount) {
      throw ArgumentError('Invalid PDF page');
    }
    try {
      final image = await _channel.invokeMethod<Uint8List>('render', {
        'documentId': document.id,
        'page': page,
      });
      if (image != null && image.isNotEmpty) return image;
    } on PlatformException {
      // Keep native exceptions out of the user-facing error.
    } on MissingPluginException {
      // The caller retains the downloaded PDF and external-viewer option.
    }
    throw StateError('This PDF page could not be displayed.');
  }

  Future<void> close(PdfDocument document) async {
    try {
      await _channel.invokeMethod<void>('close', {'documentId': document.id});
    } on PlatformException {
      // Disposal is best effort after the route or engine has closed.
    } on MissingPluginException {
      // The native engine may already have released its resources.
    }
  }
}

@immutable
final class PdfPreviewObservation {
  const PdfPreviewObservation({
    required this.page,
    required this.pageCount,
    required this.pageImage,
    required this.loading,
    required this.delivering,
    required this.hasFile,
    required this.error,
  });
  final int page;
  final int? pageCount;
  final Uint8List? pageImage;
  final bool loading;
  final bool delivering;
  final bool hasFile;
  final String? error;

  bool get busy => loading || delivering;
}

@immutable
final class PdfOpenResult {
  const PdfOpenResult({this.error, this.noCompatibleApp = false});
  final String? error;
  final bool noCompatibleApp;
}

@immutable
final class PdfSaveResult {
  const PdfSaveResult({this.saved = false, this.error});
  final bool saved;
  final String? error;
}

/// A route lease owns the native document until its last decode settles.
/// Retains the downloaded file for the route lifetime so Open in app, Share
/// and Download reuse the same download without a second network request.
final class PdfPreviewReader extends ChangeNotifier {
  PdfPreviewReader._(
    this._service,
    this._download,
    this._openInApp,
    this._share,
    this._save,
  );

  final PdfPreviewService _service;
  final Future<RemoteFileDownload> Function() _download;
  final Future<bool> Function(RemoteFileDownload file)? _openInApp;
  final Future<void> Function(RemoteFileDownload file)? _share;
  final Future<bool> Function(RemoteFileDownload file)? _save;
  RemoteFileDownload? _file;
  PdfDocument? _document;
  Uint8List? _pageImage;
  int _page = 0;
  bool _loading = false;
  bool _delivering = false;
  bool _active = true;
  int _notificationDepth = 0;
  String? _error;

  PdfPreviewObservation get observation => PdfPreviewObservation(
    page: _page,
    pageCount: _document?.pageCount,
    pageImage: _pageImage,
    loading: _loading,
    delivering: _delivering,
    hasFile: _file != null,
    error: _error,
  );

  Future<void> load() => showPage(_page);

  Future<void> showPage(int page) async {
    if (!_active || _loading || _delivering || page < 0) return;
    final count = _document?.pageCount;
    if (count != null && page >= count) return;
    if (count == null && page != 0) return;
    _page = page;
    _pageImage = null;
    _error = null;
    _loading = true;
    _notify();
    try {
      if (!_active) return;
      if (_document == null) {
        if (_file == null) {
          try {
            final downloaded = await _download();
            if (!_active) return;
            _file = downloaded;
          } catch (error) {
            if (_active) _error = fileOpenErrorMessage(error);
            return;
          }
        }
        final file = _file!;
        if (file.bytes.length > maxFilePreviewBytes) {
          if (_active) {
            _error =
                'This PDF is too large to display here. Save or share it to '
                'open it in another app.';
          }
          return;
        }
        final document = await _service.open(file.bytes);
        _document = document;
        if (!_active) return;
      }
      final image = await _service.render(_document!, page);
      if (_active) {
        _pageImage = Uint8List.fromList(image).asUnmodifiableView();
      }
    } catch (_) {
      if (_active) {
        _error =
            'This PDF could not be displayed here. Open it in another app, '
            'or save/share it.';
      }
    } finally {
      _loading = false;
      if (_active) {
        _notify();
      } else {
        _file = null;
        unawaited(_releaseDocument());
      }
    }
  }

  Future<RemoteFileDownload?> _ensureFile() async {
    if (_file != null) return _file;
    final downloaded = await _download();
    if (!_active) return null;
    _file = downloaded;
    return downloaded;
  }

  Future<PdfOpenResult> openInApp() async {
    final open = _openInApp;
    if (!_active || _loading || _delivering || open == null) {
      return const PdfOpenResult();
    }
    _delivering = true;
    _notify();
    try {
      final file = await _ensureFile();
      if (file == null || !_active) return const PdfOpenResult();
      final opened = await open(file);
      if (!_active) return const PdfOpenResult();
      if (!opened) {
        return const PdfOpenResult(
          error: 'No compatible app was found. Use Save or share instead.',
          noCompatibleApp: true,
        );
      }
      return const PdfOpenResult();
    } catch (error) {
      if (!_active) return const PdfOpenResult();
      return PdfOpenResult(error: fileOpenErrorMessage(error));
    } finally {
      _delivering = false;
      if (_active) _notify();
    }
  }

  Future<String?> share() async {
    final shareFile = _share;
    if (!_active || _loading || _delivering || shareFile == null) return null;
    _delivering = true;
    _notify();
    try {
      final file = await _ensureFile();
      if (file == null || !_active) return null;
      await shareFile(file);
      return null;
    } catch (error) {
      return _active ? fileOpenErrorMessage(error) : null;
    } finally {
      _delivering = false;
      if (_active) _notify();
    }
  }

  Future<PdfSaveResult> save() async {
    final saveFile = _save;
    if (!_active || _loading || _delivering || saveFile == null) {
      return const PdfSaveResult();
    }
    _delivering = true;
    _notify();
    try {
      final file = await _ensureFile();
      if (file == null || !_active) return const PdfSaveResult();
      final saved = await saveFile(file);
      return _active ? PdfSaveResult(saved: saved) : const PdfSaveResult();
    } catch (error) {
      return _active
          ? PdfSaveResult(error: fileSaveErrorMessage(error))
          : const PdfSaveResult();
    } finally {
      _delivering = false;
      if (_active) _notify();
    }
  }

  Future<void> _releaseDocument() async {
    final document = _document;
    _document = null;
    if (document == null) return;
    try {
      await _service.close(document);
    } catch (_) {
      // A route's best-effort release must not become an unhandled UI error.
    }
  }

  void _notify() {
    if (!_active) return;
    ++_notificationDepth;
    try {
      notifyListeners();
    } finally {
      --_notificationDepth;
      if (!_active && _notificationDepth == 0) super.dispose();
    }
  }

  @override
  void dispose() {
    if (!_active) return;
    _active = false;
    _file = null;
    _pageImage = null;
    if (!_loading) unawaited(_releaseDocument());
    if (_notificationDepth == 0) super.dispose();
  }
}

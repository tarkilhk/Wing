import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/services/composer_attachment_picker.dart';

/// Model a fresh installation with no media grant on the host test runner.
void installEmptyMediaShelf() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(ComposerAttachmentPicker.photoLibraryChannel, (
        call,
      ) async {
        if (call.method == 'recent') return {'items': [], 'full': false};
        throw MissingPluginException();
      });
}

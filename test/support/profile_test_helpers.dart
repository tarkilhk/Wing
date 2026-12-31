import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/transcript_message.dart';
import 'package:wing/core/models/transcript_presentation.dart';
import 'package:wing/core/models/transcript_timeline.dart';
import 'package:wing/core/screens/profile_transcript.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/theme/wing_theme.dart';

import '../helpers/pump_markdown_widget.dart';
import 'wing_client_identity_fixture.dart';

class TestClipboardRecorder {
  String? text;
}

TestClipboardRecorder installTestClipboardRecorder(WidgetTester tester) {
  final recorder = TestClipboardRecorder();
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        recorder.text = (call.arguments as Map)['text'] as String;
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return recorder;
}

class InMemoryCredentialStore implements CredentialStore {
  final _values = <String, String>{};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }
}

Future<void> _writeRepaintBoundaryPng(
  WidgetTester tester,
  RenderRepaintBoundary render,
  String path, {
  double pixelRatio = 1.0,
}) async {
  await tester.runAsync(() async {
    final image = await render.toImage(pixelRatio: pixelRatio);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File(path);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

Future<void> captureBoundaryPng(
  WidgetTester tester,
  GlobalKey boundary,
  String path, {
  double pixelRatio = 1.0,
}) => _writeRepaintBoundaryPng(
  tester,
  boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary,
  path,
  pixelRatio: pixelRatio,
);

Future<void> captureKeyPng(
  WidgetTester tester,
  Key key,
  String path, {
  double pixelRatio = 1.0,
}) => _writeRepaintBoundaryPng(
  tester,
  tester.renderObject<RenderRepaintBoundary>(find.byKey(key)),
  path,
  pixelRatio: pixelRatio,
);

Future<void> loadTestFontFiles(Map<String, List<String>> families) async {
  for (final entry in families.entries) {
    final loader = FontLoader(entry.key);
    for (final path in entry.value) {
      loader.addFont(File(path).readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  }
}

Future<void> loadCaptureFontsFromDir(
  Map<String, List<String>> families, {
  String directory = const String.fromEnvironment('CAPTURE_FONT_DIR'),
  bool skipIfEmpty = false,
}) async {
  if (skipIfEmpty && directory.isEmpty) return;
  await loadTestFontFiles({
    for (final entry in families.entries)
      entry.key: [for (final file in entry.value) '$directory/$file'],
  });
}

Future<void> loadFirstExistingFont(
  String family,
  List<String> candidates,
) async {
  for (final path in candidates) {
    final font = File(path);
    if (font.existsSync()) {
      final loader = FontLoader(family)
        ..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync())));
      await loader.load();
      return;
    }
  }
}

Future<void> loadStudioPreviewFonts() => loadTestFontFiles(const {
  'Roboto': ['build/studio-roboto.ttf'],
  'Ahem': ['build/studio-roboto.ttf'],
  'MaterialIcons': ['build/studio-icons.otf'],
});

Future<void> loadSdkMaterialAndWingFonts({
  String captureFontDir = const String.fromEnvironment('CAPTURE_FONT_DIR'),
}) async {
  final packageConfig = File('.dart_tool/package_config.json').absolute;
  final config = jsonDecode(await packageConfig.readAsString());
  if (config is! Map<String, dynamic> || config['packages'] is! List) {
    throw StateError('The generated package configuration is invalid.');
  }
  final flutter = (config['packages'] as List)
      .where((row) => row is Map && row['name'] == 'flutter')
      .single;
  if (flutter['rootUri'] is! String) {
    throw StateError('The Flutter package root is invalid.');
  }
  final packageRoot = packageConfig.uri.resolve(flutter['rootUri'] as String);
  if (packageRoot.scheme != 'file') {
    throw StateError('The Flutter package root must be a local SDK directory.');
  }
  final fontDirectory = captureFontDir.isEmpty
      ? Directory.fromUri(
          packageRoot,
        ).parent.parent.uri.resolve('bin/cache/artifacts/material_fonts/')
      : Directory(captureFontDir).absolute.uri;
  for (final font in {
    'Roboto': fontDirectory.resolve('Roboto-Regular.ttf'),
    'MaterialIcons': fontDirectory.resolve('MaterialIcons-Regular.otf'),
    'WingIcons': File('assets/fonts/wing-icons.ttf').absolute.uri,
  }.entries) {
    await (FontLoader(font.key)..addFont(
          File.fromUri(font.value).readAsBytes().then(ByteData.sublistView),
        ))
        .load();
  }
}

Widget scaledWingApp({
  required Brightness brightness,
  required double scale,
  required Widget home,
  Key? captureKey,
  bool debugShowCheckedModeBanner = false,
  EdgeInsets? viewInsets,
  bool? disableAnimations,
}) {
  final app = MaterialApp(
    debugShowCheckedModeBanner: debugShowCheckedModeBanner,
    theme: wingTheme(brightness),
    builder: (context, child) {
      final base = MediaQuery.of(context);
      return MediaQuery(
        data: base.copyWith(
          textScaler: TextScaler.linear(scale),
          viewInsets: viewInsets ?? base.viewInsets,
          disableAnimations: disableAnimations ?? base.disableAnimations,
        ),
        child: child!,
      );
    },
    home: home,
  );
  if (captureKey == null) return app;
  return RepaintBoundary(key: captureKey, child: app);
}

Widget buildTestProfileTranscript({
  Key? key,
  required ProfileWorkspaceController controller,
  required ProfileChat chat,
  required Widget Function(TranscriptTimelineEntry) messageBuilder,
  bool includeRequestActivities = false,
  Future<void> Function()? onLoadOlder,
  Future<TranscriptToolResult> Function(TranscriptToolResult)?
  loadFullToolOutput,
  List<Widget> tail = const [],
}) => ProfileTranscript(
  key: key,
  presentation: TranscriptPresentation.capture(
    identity: chat.key,
    reader: chat.reading,
    timeline: TranscriptTimeline.project(
      [...chat.reading.messages, ?chat.reading.streamingMessage],
      requestActivities: includeRequestActivities
          ? chat.reading.requestActivities
          : const [],
      presentationId: chat.reading.messagePresentationId,
      liveMessageIndex: chat.reading.streamingMessage == null
          ? null
          : chat.reading.messages.length,
    ),
    needsInput: chat.runtime.needsInput,
    inputNeededLabel: chat.runtime.inputNeededLabel,
    turnAdmissionBlocked: chat.runtime.blocksTurnAdmission,
  ),
  openingContent: chat.runtime.opening
      ? ProfileTranscriptOpening(
          status: controller.connectionStatus,
          error: chat.runtime.openingError,
          onRetry: controller.resumeConnection,
        )
      : null,
  notificationReading: chat.reading,
  onAnswerRead: (target) => controller.notificationAnswerRead(chat, target),
  onRefreshHistory: () => controller.refreshHistory(chat),
  onLoadOlder: onLoadOlder ?? () => controller.loadOlderMessages(chat),
  loadFullToolOutput: loadFullToolOutput,
  messageBuilder: messageBuilder,
  tail: tail,
);

void markTranscriptBuilderDirty(WidgetTester tester) {
  tester
      .element(
        find
            .ancestor(
              of: find.byType(ProfileTranscript),
              matching: find.byType(ListenableBuilder),
            )
            .first,
      )
      .markNeedsBuild();
}

Future<void> verifyStreamingToSavedAnchor(
  WidgetTester tester,
  ProfileChat chat,
  Finder marker,
  double expectedDy,
) async {
  chat.reading.updateStreaming('');
  markTranscriptBuilderDirty(tester);
  await tester.pump();
  expect(tester.getTopLeft(marker).dy, closeTo(expectedDy, 1));
  await tester.settleMarkdown();
  expect(tester.getTopLeft(marker).dy, closeTo(expectedDy, 1));
}

Future<
  ({
    SharedPreferences preferences,
    AppPreferences appPreferences,
    ProfileWorkspaceController controller,
  })
>
createTestProfileWorkspaceController({
  required ProfileGateway Function(WorkspaceScope) gatewayFactory,
  SavedConnection? connection,
  String connectionIdentity = 'test',
  Map<String, Object> initialPreferences = const {},
  bool registerTearDown = true,
  bool initialize = true,
}) async {
  SharedPreferences.setMockInitialValues(initialPreferences);
  final preferences = await SharedPreferences.getInstance();
  final appPreferences = AppPreferences(preferences);
  if (registerTearDown) addTearDown(appPreferences.dispose);
  final controller = ProfileWorkspaceController(
    access: ConnectionAccess(
      connection:
          connection ??
          SavedConnection(
            id: 'host',
            label: 'Test',
            host: 'localhost',
            port: 1,
            apiKey: '',
          ),
      dashboardOAuth: null,
    ),
    connectionIdentity: connectionIdentity,
    preferences: preferences,
    appPreferences: appPreferences,
    gatewayFactory: gatewayFactory,
  );
  if (registerTearDown) addTearDown(controller.dispose);
  if (initialize) await controller.initialize();
  return (
    preferences: preferences,
    appPreferences: appPreferences,
    controller: controller,
  );
}

ProfileGateway wrapDelegatingProfileGateway({
  required WorkspaceScope scope,
  required ProfileGateway base,
  required Map<String, ProfileGateway> gateways,
  ScopedGet? get,
  ScopedRpc? rpc,
}) {
  late final ProfileGateway gateway;
  gateway = ProfileGateway(
    loadClientIdentity: loadTestWingClientIdentity,
    scope: scope,
    discover: base.discover,
    connect: () async {
      if (gateway.onEvent != null) gateways[scope.profileName] = gateway;
      await base.connect();
    },
    close: base.close,
    get: get ?? base.read,
    rpc: rpc ?? base.call,
  );
  return gateway;
}

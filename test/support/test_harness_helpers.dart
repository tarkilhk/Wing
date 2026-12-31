import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/models/hermes_profile.dart';
import 'package:wing/core/models/transcript_presentation.dart';
import 'package:wing/core/models/transcript_timeline.dart';
import 'package:wing/core/screens/profile_transcript.dart';
import 'package:wing/core/screens/profile_workspace_browser.dart';
import 'package:wing/core/services/app_preferences.dart';
import 'package:wing/core/services/chat_browser_data.dart';
import 'package:wing/core/services/connection_access.dart';
import 'package:wing/core/services/connection_manager.dart';
import 'package:wing/core/services/profile_gateway.dart';
import 'package:wing/core/services/profile_workspace_controller.dart';
import 'package:wing/core/services/profiles_repository.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/deleted_chat_recovery_notice.dart';

import 'backend_update_channel_fixture.dart';

/// Shared in-memory [CredentialStore] test double with write counting.
class MemoryCredentialStore implements CredentialStore {
  final Map<String, String> values = <String, String>{};
  int writes = 0;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    writes++;
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

/// Loads one or more font files per family into Flutter's test font registry.
Future<void> loadFontFiles(Map<String, List<String>> familyPaths) async {
  for (final entry in familyPaths.entries) {
    final loader = FontLoader(entry.key);
    for (final path in entry.value) {
      loader.addFont(File(path).readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  }
}

/// Loads capture fonts for screenshot-enabled widget tests.
Future<void> loadCaptureFonts({
  required bool enabled,
  String directory = const String.fromEnvironment('CAPTURE_FONT_DIR'),
  bool requireDirectory = false,
  bool multiWeightRoboto = false,
  bool lowercaseNames = false,
  bool includeWingIcons = false,
  bool includeWingProjectIcons = false,
}) async {
  if (!enabled) return;
  if (requireDirectory && directory.isEmpty) {
    throw StateError('Capture requires CAPTURE_FONT_DIR.');
  }
  final robotoFiles = multiWeightRoboto
      ? ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']
      : [lowercaseNames ? 'roboto-regular.ttf' : 'Roboto-Regular.ttf'];
  final iconFile = lowercaseNames
      ? 'materialicons-regular.otf'
      : 'MaterialIcons-Regular.otf';
  await loadFontFiles({
    'Roboto': [for (final file in robotoFiles) '$directory/$file'],
    'MaterialIcons': ['$directory/$iconFile'],
    if (includeWingProjectIcons)
      'WingProjectIcons': ['assets/fonts/codicons.ttf'],
    if (includeWingIcons) 'WingIcons': ['assets/fonts/wing-icons.ttf'],
  });
}

/// Loads pre-extracted studio review fonts when [enabled] is true.
Future<void> loadStudioReviewFonts({
  required bool enabled,
  bool includeWingIcons = true,
}) async {
  if (!enabled) return;
  await loadFontFiles({
    'Roboto': ['build/studio-roboto.ttf'],
    'MaterialIcons': ['build/studio-icons.otf'],
    if (includeWingIcons) 'WingIcons': ['assets/fonts/wing-icons.ttf'],
    'monospace': ['build/studio-mono.ttf'],
  });
}

/// Loads Material fonts from `CAPTURE_FONT_DIR` or the local Flutter SDK cache.
Future<void> loadSdkTestFonts({
  String fontDir = const String.fromEnvironment('CAPTURE_FONT_DIR'),
  bool includeWingIcons = true,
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
  final fontDirectory = fontDir.isEmpty
      ? Directory.fromUri(
          packageRoot,
        ).parent.parent.uri.resolve('bin/cache/artifacts/material_fonts/')
      : Directory(fontDir).absolute.uri;
  for (final font in {
    'Roboto': fontDirectory.resolve('Roboto-Regular.ttf'),
    'MaterialIcons': fontDirectory.resolve('MaterialIcons-Regular.otf'),
    if (includeWingIcons)
      'WingIcons': File('assets/fonts/wing-icons.ttf').absolute.uri,
  }.entries) {
    await (FontLoader(font.key)..addFont(
          File.fromUri(font.value).readAsBytes().then(ByteData.sublistView),
        ))
        .load();
  }
}

/// Captures a [RenderRepaintBoundary] identified by [key] to [outputPath].
Future<void> captureBoundaryPng(
  WidgetTester tester, {
  required bool enabled,
  required Key key,
  required String outputPath,
  double pixelRatio = 1,
}) async {
  if (!enabled) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File(outputPath);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

/// Wraps [home] in a [RepaintBoundary] and scaled [MaterialApp] with Wing theme.
Widget scaledWingTestApp({
  required Brightness brightness,
  required double scale,
  required Widget home,
  Key? boundaryKey,
}) => RepaintBoundary(
  key: boundaryKey,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: wingTheme(brightness),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: home,
  ),
);

/// Installs a mock `SystemChannels.platform_views` handler with automatic teardown.
List<MethodCall> mockPlatformViewsChannel(WidgetTester tester) {
  final calls = <MethodCall>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform_views,
    (call) async {
      calls.add(call);
      if (call.method == 'create') return 1;
      if (call.method == 'resize') {
        final args = call.arguments as Map;
        return {'width': args['width'], 'height': args['height']};
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      null,
    ),
  );
  return calls;
}

/// Initializes a [ProfileWorkspaceController] and its [AppPreferences] owner.
Future<({AppPreferences appPreferences, ProfileWorkspaceController controller})>
createInitializedWorkspaceController({
  required ProfileGateway Function(WorkspaceScope) gatewayFactory,
  String connectionIdentity = 'test',
  String connectionLabel = 'Test',
  bool registerTearDown = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final appPreferences = AppPreferences(preferences);
  if (registerTearDown) addTearDown(appPreferences.dispose);
  final controller = ProfileWorkspaceController(
    access: ConnectionAccess(
      connection: SavedConnection(
        id: 'host',
        label: connectionLabel,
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
  await controller.initialize();
  return (appPreferences: appPreferences, controller: controller);
}

/// Standard [ProfileWorkspaceBrowser] wiring bound to [controller].
ProfileWorkspaceBrowser buildTestProfileWorkspaceBrowser(
  ProfileWorkspaceController controller,
) => ProfileWorkspaceBrowser(
  onOpenBotChat: (_) {},
  createData: () => ChatBrowserData(controller),
  connectionLabel: controller.connection.label,
  connectionIcon: controller.connection.icon,
  connectionStatus: controller.connectionStatus,
  createColors: controller.createProfileColors,
  deletionRecovery: DeletedChatRecoveryNotice(
    presentation: controller.deletedDraftCleanupPresentation,
  ),
  newProject: (_) async {},
);

/// Standard [ProfileTranscript] wiring bound to [controller] and [chat].
ProfileTranscript buildTestProfileTranscript({
  Key? key,
  required ProfileWorkspaceController controller,
  required ProfileChat chat,
  required Widget Function(TranscriptTimelineEntry) messageBuilder,
  List<Widget> tail = const [],
  bool includeStreaming = true,
}) {
  final streaming = includeStreaming ? chat.reading.streamingMessage : null;
  return ProfileTranscript(
    key: key,
    presentation: TranscriptPresentation.capture(
      identity: chat.key,
      reader: chat.reading,
      timeline: TranscriptTimeline.project(
        [...chat.reading.messages, ?streaming],
        presentationId: chat.reading.messagePresentationId,
        liveMessageIndex: streaming == null
            ? null
            : chat.reading.messages.length,
      ),
      needsInput: chat.runtime.needsInput,
      inputNeededLabel: chat.runtime.inputNeededLabel,
      turnAdmissionBlocked: chat.runtime.blocksTurnAdmission,
    ),
    notificationReading: chat.reading,
    onAnswerRead: (target) => controller.notificationAnswerRead(chat, target),
    onRefreshHistory: () => controller.refreshHistory(chat),
    onLoadOlder: () => controller.loadOlderMessages(chat),
    tail: tail,
    messageBuilder: messageBuilder,
  );
}

/// Shared fake gateway for backend update check, channel, and action status tests.
class BackendUpdateHostFixture {
  static const available = <String, dynamic>{
    'current_version': '1.2.3',
    'install_method': 'git',
    'behind': 2,
    'update_available': true,
    'can_apply': true,
  };

  final source = BackendUpdateChannelFixture();
  Map<String, dynamic> checkResponse = available;
  bool? channelSelectable;
  Map<String, dynamic> statusResponse = {
    'running': true,
    'action_id': 'action-1',
    'pid': 41,
    'exit_code': null,
    'lines': <String>[],
  };
  Map<String, dynamic> postResponse = {
    'ok': true,
    'name': 'hermes-update',
    'pid': 41,
    'action_id': 'action-1',
  };
  Map<String, dynamic> receiptResponse = {
    'receipt': {
      'pid': 41,
      'finished_at': '2026-09-12T12:00:00Z',
      'outcome': 'success',
      'action_id': 'previous-action',
    },
    'summary': 'success',
  };
  Completer<Map<String, dynamic>>? pendingHealth;
  Completer<Map<String, dynamic>>? pendingCheck;
  Completer<Map<String, dynamic>>? pendingStatus;
  Completer<Map<String, dynamic>>? pendingCancel;
  Completer<Map<String, dynamic>>? pendingChannelPost;
  Object? channelPostError;
  bool statusFails = false;
  bool receiptFails = false;
  final reads = <(String, Map<String, String>)>[];
  final posts = <(String, Map<String, dynamic>)>[];
  final channelPosts = <(String, Map<String, dynamic>)>[];

  Map<String, dynamic> _stockCheckPayload([Map<String, dynamic>? base]) {
    final payload = Map<String, dynamic>.of(base ?? checkResponse);
    if (source.metadataUnavailable) {
      return payload;
    }
    final selectable =
        channelSelectable ??
        (payload['can_apply'] == true &&
            (source.channel != 'main' ||
                source.branch == null ||
                source.branch == 'main'));
    if (payload['can_apply'] != false) {
      payload.putIfAbsent('channel', () => source.channel);
      if (source.branch != null) {
        payload.putIfAbsent('branch', () => source.branch);
      }
      if (source.targetVersion != null) {
        payload.putIfAbsent('source_version', () => source.targetVersion);
      }
      payload.putIfAbsent('ahead_of_release', () => source.aheadOfRelease);
      payload.putIfAbsent('channel_selectable', () => selectable);
      if (source.rollback) {
        payload.putIfAbsent('rollback_to', () => source.targetVersion ?? '0.21.6');
      }
    } else {
      payload.putIfAbsent('channel_selectable', () => false);
    }
    return payload;
  }

  late final ProfileGateway gateway = ProfileGateway(
    scope: WorkspaceScope(connectionId: 'host', profileName: 'work'),
    get: (endpoint, query) async {
      reads.add((endpoint, query));
      if (endpoint == 'health') {
        if (pendingHealth != null) return pendingHealth!.future;
        return {
          'ok': true,
          'version': checkResponse['current_version'],
          'commit': BackendUpdateChannelFixture.currentSha,
        };
      }
      if (endpoint == 'hermes/update/check') {
        return pendingCheck != null
            ? _stockCheckPayload(await pendingCheck!.future)
            : _stockCheckPayload();
      }
      if (endpoint == 'hermes/update/receipt') {
        if (receiptFails) {
          throw const DashboardHttpException(503, 'hermes/update/receipt');
        }
        return receiptResponse;
      }
      if (endpoint == 'profiles' ||
          endpoint == 'fs/list' ||
          endpoint == 'fs/read-text') {
        if (source.read(endpoint, query) case final data?) return data;
      }
      if (endpoint != 'actions/hermes-update/status') {
        throw StateError('Unexpected update read: $endpoint');
      }
      if (statusFails) {
        throw StateError('private disconnected detail');
      }
      return pendingStatus?.future ?? statusResponse;
    },
    ownedPut: (endpoint, body, canDispatch, onDispatched) async {
      throw StateError('Legacy PUT should not be called: $endpoint');
    },
    ownedPost: (endpoint, body, canDispatch, onDispatched) async {
      if (!canDispatch()) throw StateError('Retired');
      onDispatched();
      if (Uri.parse(endpoint).path == 'hermes/update/channel') {
        channelPosts.add((endpoint, body));
        if (pendingChannelPost != null) {
          return pendingChannelPost!.future;
        }
        if (source.pendingWrite != null) {
          await source.pendingWrite!.future;
        }
        if (channelPostError != null) throw channelPostError!;
        if (source.saveFails) throw StateError('Save failed');
        final next = body['channel'] as String;
        source
          ..channel = next
          ..branch = next == 'main' ? 'main' : null
          ..targetVersion = next == 'main'
              ? null
              : next == 'canary'
              ? '1.2.0-canary.1'
              : '0.21.7'
          ..rollback = false
          ..aheadOfRelease = false;
        return _stockCheckPayload();
      }
      posts.add((endpoint, body));
      if (Uri.parse(endpoint).path == 'hermes/update/cancel') {
        return pendingCancel!.future;
      }
      return postResponse;
    },
    rpc: (_, _) async => <String, dynamic>{},
    discover: () async => const ProfileDiscovery(
      profiles: [],
      currentName: null,
      activeName: null,
    ),
  );
}

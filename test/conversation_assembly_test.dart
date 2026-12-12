import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wing/core/screens/bots/bot_group_screen.dart';
import 'package:wing/core/services/bot_group_read_state.dart';
import 'package:wing/core/services/composer_attachment_picker.dart';
import 'package:wing/core/services/bot_group_session.dart';
import 'package:wing/core/services/bots_preferences.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/conversation_page.dart';
import 'package:wing/core/widgets/conversation_composer.dart';
import 'package:wing/core/widgets/wing_app_bar.dart';

import 'helpers/pump_markdown_widget.dart';
import 'phone_reading_test.dart' as normal;
import 'support/bots_fixture.dart';

const _capture = bool.fromEnvironment('CAPTURE_CONVERSATION_ASSEMBLY');

Future<void> _render(WidgetTester tester, String name) async {
  expect(find.byType(ConversationPage), findsOneWidget);
  expect(find.byType(ConversationLayout), findsOneWidget);
  expect(
    find.byType(ConversationComposer, skipOffstage: false),
    findsOneWidget,
  );
  final attachment = find.byTooltip('Attach file');
  if (attachment.evaluate().isNotEmpty) {
    final surface = tester.getRect(
      find.byKey(const ValueKey('conversation-composer')),
    );
    final glyph = find.descendant(
      of: attachment,
      matching: find.byIcon(Icons.add),
    );
    expect(
      tester.getCenter(glyph).dx,
      closeTo(surface.left + 8 + 24, .01),
      reason: 'Every composer anchors its attachment glyph at the leading edge',
    );
    expect(tester.getSize(attachment).width, 48);
    expect(
      attachment.hitTestable(),
      name.startsWith('phone-link-menu-') ? findsNothing : findsOneWidget,
    );
  }
  await _captureFrame(tester, name);
  if (name.endsWith('-portrait') && !name.startsWith('worker-') ||
      RegExp(r'^phone-table-(dark|light)-[12]\.0$').hasMatch(name)) {
    final field = tester.widget<TextField>(find.byType(TextField).last);
    final draft = field.controller!.text;
    final anchor = tester.getRect(attachment);
    final surface = tester.getRect(
      find.byKey(const ValueKey('conversation-composer')),
    );
    await tester.tap(attachment);
    await tester.pumpAndSettle();
    final tray = tester.getRect(find.byKey(const Key('attachment-tray')));
    expect(tester.getRect(attachment), anchor);
    expect(tray.bottom, lessThanOrEqualTo(surface.top));
    expect(tray.left, closeTo(surface.left, .01));
    expect(tray.right, closeTo(surface.right, .01));
    final library = tester.getRect(find.byTooltip('Photo library'));
    final files = tester.getRect(find.byTooltip('Files'));
    final camera = tester.getRect(find.byTooltip('Camera'));
    expect(library.size, const Size.square(48));
    expect(files.size, library.size);
    expect(files.top, library.top);
    expect(library.left - tray.left, closeTo(tray.right - files.right, .01));
    expect(camera.top, greaterThanOrEqualTo(library.bottom));
    expect(camera.width, greaterThanOrEqualTo(48));
    expect(camera.center.dx, lessThan(tray.center.dx));
    final strip = find.descendant(
      of: find.byKey(const Key('attachment-tray')),
      matching: find.byType(ListView),
    );
    final next = tester.getRect(
      find.descendant(of: strip, matching: find.byKey(const ValueKey(3))),
    );
    final edge = tester.getRect(strip).right;
    expect(next.left, lessThan(edge));
    expect(next.right, greaterThan(edge));
    expect(find.byIcon(Icons.photo_library_outlined), findsOneWidget);
    expect(find.byIcon(Icons.camera_alt_outlined), findsOneWidget);
    expect(find.byIcon(Icons.folder_open_outlined), findsOneWidget);
    await _captureFrame(tester, '$name-attachments');
    await tester.longPress(
      find.descendant(of: strip, matching: find.byKey(const ValueKey(1))),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Attach 1 selected'), findsOneWidget);
    await _captureFrame(tester, '$name-selected-attachments');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final hold = await tester.startGesture(anchor.center);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    final selector = tester.getRect(
      find.byKey(const Key('attachment-selector')),
    );
    await hold.moveTo(
      Offset(selector.center.dx, selector.bottom - selector.height / 6),
    );
    await tester.pump();
    expect(find.text('Photo library'), findsOneWidget);
    await _captureFrame(tester, '$name-attachment-hold');
    await hold.moveTo(anchor.center);
    await hold.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('attachment-selector')), findsNothing);
    expect(field.controller!.text, draft);
  }
}

Future<void> _captureFrame(WidgetTester tester, String name) async {
  if (!_capture) return;
  await tester.pump();
  if (name.endsWith('-attachments')) {
    for (final image in tester.widgetList<Image>(
      find.descendant(
        of: find.byKey(const Key('attachment-tray')),
        matching: find.byType(Image),
      ),
    )) {
      await tester.runAsync(
        () => precacheImage(
          image.image,
          tester.element(find.byKey(const Key('attachment-tray'))),
        ),
      );
    }
    await tester.pump();
  }
  final view = tester.binding.renderViews.first;
  final layer = view.debugLayer! as OffsetLayer;
  await tester.runAsync(() async {
    final image = await layer.toImage(Offset.zero & view.size);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('build/design-previews/conversation-assembly/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(() async {
    if (!_capture) return;
    const directory = String.fromEnvironment('CAPTURE_FONT_DIR');
    for (final entry in {
      WingTypography.sans: 'Roboto-Regular.ttf',
      'monospace': 'RobotoMono-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      await (FontLoader(entry.key)..addFont(
            File(
              '$directory/${entry.value}',
            ).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    }
  });

  final pixel = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );
  final media = [
    for (var index = 1; index <= 30; index++)
      {'id': index, 'video': index == 2, 'duration': 65000},
  ];
  const mediaDir = String.fromEnvironment('CAPTURE_MEDIA_DIR');
  final photos = [
    if (_capture && mediaDir.isNotEmpty)
      for (var i = 0; i < 6; i++) File('$mediaDir/$i.jpg'),
  ];
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          ComposerAttachmentPicker.photoLibraryChannel,
          (call) async {
            if (call.method == 'thumbnail') {
              if (photos.isEmpty || !photos.first.existsSync()) return pixel;
              return photos[(call.arguments['id'] as int) % photos.length]
                  .readAsBytesSync();
            }
            return {'items': media, 'full': true};
          },
        );
  });

  normal.main(capture: _render);

  testWidgets(
    'Tap attaches one recent item and a failed copy stays in single mode',
    (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      final requests = <ComposerAttachmentRequest>[];
      final first = Completer<Object?>();
      final copies = <List<int>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            ComposerAttachmentPicker.photoLibraryChannel,
            (call) async {
              switch (call.method) {
                case 'recent':
                  return {'items': media, 'full': true};
                case 'thumbnail':
                  return pixel;
                case 'pick':
                  final ids = (call.arguments['recentIds'] as List).cast<int>();
                  copies.add(ids);
                  if (copies.length == 1) return first.future;
                  return [
                    {
                      'name': 'clip.mp4',
                      'path': '/cache/clip.mp4',
                      'byteLength': 20,
                      'mediaType': 'video/mp4',
                    },
                  ];
                default:
                  throw StateError(call.method);
              }
            },
          );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ConversationComposer(
                field: TextField(focusNode: focus),
                focusNode: focus,
                primaryAction: const SizedBox.shrink(),
                onAttach: (request) async {
                  requests.add(request);
                },
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Attach file'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey(1)));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byTooltip('Attach 1 selected'), findsNothing);
      await tester.tap(find.byKey(const ValueKey(2)));
      await tester.pump();
      expect(copies, [
        [1],
      ]);
      expect(requests, isEmpty);
      first.complete([]);
      await tester.pumpAndSettle();
      expect(find.textContaining('Could not attach this item'), findsOneWidget);
      expect(find.byTooltip('Attach 1 selected'), findsNothing);
      await tester.longPress(find.byKey(const ValueKey(1)));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Attach 1 selected'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey(1)));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Attach 1 selected'), findsNothing);
      await tester.tap(find.byKey(const ValueKey(2)));
      await tester.pumpAndSettle();
      expect(copies, [
        [1],
        [2],
      ]);
      expect(requests.single.recent.single.name, 'clip.mp4');
      expect(find.byKey(const Key('attachment-tray')), findsNothing);
    },
  );

  testWidgets(
    'Recent media uses optional access, lazy thumbnails and ordered confirmation',
    (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      final loaded = <int>[];
      final attached = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            ComposerAttachmentPicker.photoLibraryChannel,
            (call) async {
              switch (call.method) {
                case 'recent':
                  return {'items': [], 'full': false};
                case 'requestRecent':
                  return {'items': media, 'full': false};
                case 'thumbnail':
                  loaded.add(call.arguments['id'] as int);
                  return pixel;
                case 'pick':
                  final ids = call.arguments['recentIds'] as List;
                  return [
                    for (final id in ids)
                      {
                        'name': '$id.jpg',
                        'path': '/cache/$id.jpg',
                        'byteLength': 20,
                        'mediaType': 'image/jpeg',
                      },
                  ];
                default:
                  throw StateError(call.method);
              }
            },
          );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ConversationComposer(
                field: TextField(focusNode: focus),
                remainingAttachments: 2,
                focusNode: focus,
                primaryAction: const SizedBox.shrink(),
                onAttach: (request) async {
                  attached.addAll(request.recent.map((file) => file.name));
                },
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Attach file'));
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);
      expect(find.byTooltip('Photo library'), findsOneWidget);
      expect(loaded, isEmpty);
      await tester.tap(find.text('Allow recent media'));
      await tester.pumpAndSettle();
      expect(find.text('Manage access'), findsOneWidget);
      expect(find.text('1:05'), findsOneWidget);
      expect(loaded.length, lessThan(30));
      await tester.longPress(find.byKey(const ValueKey(2)));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Attach 1 selected'), findsOneWidget);
      expect(attached, isEmpty);
      for (final id in [1, 2, 3]) {
        await tester.tap(find.byKey(ValueKey(id)));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey(4)));
      await tester.pumpAndSettle();
      expect(find.text('You can add up to 2 more.'), findsOneWidget);
      expect(attached, isEmpty);
      await tester.drag(find.byType(ListView), const Offset(-450, 0));
      await tester.pumpAndSettle();
      expect(loaded.last, greaterThan(8));
      await tester.tap(find.byTooltip('Attach 2 selected'));
      await tester.pumpAndSettle();
      expect(attached, ['1.jpg', '3.jpg']);
      expect(find.byKey(const Key('attachment-tray')), findsNothing);
    },
  );

  testWidgets(
    'shared attachment picker dispatches choices and preserves drafts',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final draft = TextEditingController(text: 'Keep this draft');
      final focus = FocusNode();
      addTearDown(draft.dispose);
      addTearDown(focus.dispose);
      final selected = <ComposerAttachmentSource>[];
      final modes = <bool>[];
      Future<void> mount({required bool camera, required bool enabled}) =>
          tester.pumpWidget(
            MaterialApp(
              theme: wingTheme(Brightness.dark),
              home: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: ConversationComposer(
                    field: TextField(controller: draft, focusNode: focus),
                    focusNode: focus,
                    primaryAction: const SizedBox.shrink(),
                    canCapturePhoto: camera,
                    onAttach: enabled
                        ? (request) async {
                            selected.add(request.source);
                            modes.add(request.multiple);
                          }
                        : null,
                  ),
                ),
              ),
            ),
          );
      await mount(camera: true, enabled: true);
      for (final entry in {
        'Photo library': ComposerAttachmentSource.photoLibrary,
        'Camera': ComposerAttachmentSource.camera,
        'Files': ComposerAttachmentSource.files,
      }.entries) {
        await tester.tap(find.byTooltip('Attach file'));
        await tester.pumpAndSettle();
        if (entry.value == ComposerAttachmentSource.camera) {
          await _captureFrame(tester, 'camera-enabled-attachments');
        }
        await tester.tap(find.byTooltip(entry.key));
        await tester.pumpAndSettle();
        expect(selected.last, entry.value);
        expect(modes.last, isFalse);
        if (entry.value != ComposerAttachmentSource.camera) {
          await tester.tap(find.byTooltip('Attach file'));
          await tester.pumpAndSettle();
          await tester.longPress(find.byTooltip(entry.key));
          await tester.pumpAndSettle();
          expect(selected.last, entry.value);
          expect(modes.last, isTrue);
        }
        expect(find.byKey(const Key('attachment-tray')), findsNothing);
        expect(draft.text, 'Keep this draft');
      }
      Future<void> slide(IconData? icon) async {
        final touch = await tester.startGesture(
          tester.getCenter(find.byTooltip('Attach file')),
        );
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
        expect(find.byKey(const Key('attachment-selector')), findsOneWidget);
        await touch.moveTo(
          icon == null
              ? const Offset(320, 40)
              : tester.getCenter(find.byIcon(icon)),
        );
        await tester.pump();
        await touch.up();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('attachment-selector')), findsNothing);
      }

      selected.clear();
      await slide(null);
      expect(selected, isEmpty);
      for (final source in ComposerAttachmentSource.values) {
        await slide(source.icon);
      }
      expect(selected, ComposerAttachmentSource.values);
      await mount(camera: false, enabled: true);
      await slide(Icons.camera_alt_outlined);

      await tester.tap(find.byTooltip('Attach file'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.camera_alt_outlined),
            )
            .onPressed,
        isNull,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(selected, ComposerAttachmentSource.values);
      await mount(camera: false, enabled: false);
      expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.add))
            .onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'group shares conversation reading and layout ${brightness.name} $scale',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final preferences = await BotsPreferences.load();
          tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final fixture = BotsFixture();
          final group = (await readFixtureGroups(
            fixture.repository,
            groupMessages: null,
          )).single;
          fixture.events.add({
            'room_id': group.id,
            'seq': 1,
            'kind': 'message.member',
            'actor': {'kind': 'member', 'id': 'atlas', 'profile': 'atlas'},
            'payload': {'text': normal.phoneReadingTable},
            'created_at': 1791756000.0,
          });
          await tester.pumpMarkdownWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: BotGroupScreen(
                voiceInputSettings: () => null,
                stopVoicePlayback: () async {},
                createSession: () => BotGroupSession(
                  fixture.repository,
                  group,
                  reads: BotGroupReadState(),
                  preferences: preferences,
                  groupMessages: null,
                  appearances: FixedGroupAppearances(const []),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.settleMarkdown();
          await tester.pumpAndSettle();
          final field = find.byKey(const ValueKey('group-message-composer'));
          TextEditingController? draft;
          {
            await tester.enterText(field, 'Keep this group draft');
            draft = tester.widget<TextField>(field).controller!;
            tester.widget<TextField>(field).focusNode!.unfocus();
            await tester.pumpAndSettle();
          }
          final headerHeight = tester
              .widget<WingAppBar>(find.byType(WingAppBar))
              .preferredSize
              .height;
          final enter = find.byTooltip('Enter reading mode');
          expect(enter, findsOneWidget);
          await tester.ensureVisible(enter);
          await tester.pumpAndSettle();
          final name = 'group-${brightness.name}-$scale';
          await _render(tester, '$name-portrait');
          await tester.tap(field);
          tester.view.viewInsets = const FakeViewPadding(bottom: 260);
          await tester.pumpAndSettle();
          await _render(tester, '$name-portrait-keyboard');
          expect(
            find.byTooltip('Send group message').hitTestable(),
            findsOneWidget,
          );
          tester.view.viewInsets = const FakeViewPadding();
          tester.widget<TextField>(field).focusNode!.unfocus();
          await tester.pumpAndSettle();
          await tester.tap(enter);
          await tester.pumpAndSettle();
          expect(find.byTooltip('Exit reading mode'), findsOneWidget);
          expect(field, findsNothing);
          expect(
            tester
                .widget<WingAppBar>(find.byType(WingAppBar))
                .preferredSize
                .height,
            lessThan(headerHeight),
          );
          await _render(tester, '$name-reading');
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byTooltip('Enter reading mode'), findsOneWidget);
          {
            expect(tester.widget<TextField>(field).controller, same(draft));
            expect(draft.text, 'Keep this group draft');
            tester.view.physicalSize = const Size(844, 390);
            await tester.pumpAndSettle();
            expect(tester.widget<TextField>(field).maxLines, 1);
            expect(find.byTooltip('Expand composer controls'), findsOneWidget);
            await tester.tap(find.byTooltip('Expand composer controls'));
            await tester.pumpAndSettle();
            await _render(tester, '$name-landscape-expanded');
            await tester.tap(find.byTooltip('Collapse composer controls'));
            await tester.pumpAndSettle();
            await tester.tap(field);
            tester.view.viewInsets = const FakeViewPadding(bottom: 240);
            await tester.pumpAndSettle();
            final send = find.byTooltip('Send group message');
            expect(send.hitTestable(), findsOneWidget);
            expect(tester.getBottomLeft(send).dy, lessThanOrEqualTo(150));
            await _render(tester, '$name-keyboard');
            expect(draft.text, 'Keep this group draft');
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }
}

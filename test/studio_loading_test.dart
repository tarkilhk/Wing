import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wing/core/theme/wing_theme.dart';
import 'package:wing/core/widgets/studio_loading.dart';
import 'package:wing/core/widgets/studio_action_label.dart';
import 'package:wing/core/widgets/activity/activity_detail_actions.dart';

void main() {
  testWidgets('static pulse matches the canonical notification Wing mark', (
    tester,
  ) async {
    final source = File('assets/icon/wing.svg').readAsStringSync();
    final data = RegExp(r' d="([^"]+)"').firstMatch(source)!.group(1)!;
    expect(
      File(
        'android/app/src/main/res/drawable/ic_stat_wing.xml',
      ).readAsStringSync(),
      contains('android:pathData="$data"'),
    );
    final tokens = RegExp(
      r'[MCZ]|-?\d+(?:\.\d+)?',
    ).allMatches(data).map((m) => m.group(0)!).toList();
    final path = Path();
    var position = 0;
    double number() => double.parse(tokens[position++]);
    while (position < tokens.length) {
      switch (tokens[position++]) {
        case 'M':
          path.moveTo(number(), number());
        case 'C':
          path.cubicTo(
            number(),
            number(),
            number(),
            number(),
            number(),
            number(),
          );
        case 'Z':
          path.close();
        default:
          throw StateError('Update canonical SVG command support');
      }
    }
    final frame = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Center(
            child: RepaintBoundary(
              key: frame,
              child: const StudioLoading(
                label: 'Canonical Wing',
                size: 24,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(() async {
      final actual =
          await (frame.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage();
      final recording = ui.PictureRecorder();
      final canvas = Canvas(recording);
      canvas.drawPath(path, Paint()..color = Colors.white);
      final picture = recording.endRecording();
      final expected = await picture.toImage(24, 24);
      expect(
        (await actual.toByteData())!.buffer.asUint8List(),
        orderedEquals((await expected.toByteData())!.buffer.asUint8List()),
      );
      actual.dispose();
      expected.dispose();
      picture.dispose();
    });
  });

  testWidgets(
    'header refresh owns the Wing pulse until conversation work resumes',
    (tester) async {
      var refreshing = false;
      late StateSetter change;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              actions: const [StudioLoadingSlot(), StudioLoadingSlot()],
            ),
            body: StatefulBuilder(
              builder: (context, setState) {
                change = setState;
                return StudioPageLoading(
                  active: refreshing,
                  label: 'Refreshing group',
                  child: const Row(
                    children: [
                      StudioWorkingIndicator(
                        label: 'Nested tool work',
                        color: Colors.teal,
                      ),
                      StudioWorkingIndicator(
                        conversation: true,
                        label: 'Bots are working',
                        color: Colors.teal,
                      ),
                      Text('Bots are working'),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(StudioLoading), findsOneWidget);
      final before = tester.getRect(find.text('Bots are working'));
      change(() => refreshing = true);
      await tester.pump();
      await tester.pump();
      expect(find.byType(StudioLoading), findsOneWidget);
      expect(
        tester.widget<StudioLoading>(find.byType(StudioLoading)).label,
        'Refreshing group',
      );
      expect(find.byTooltip('Refreshing group'), findsOneWidget);
      expect(find.byIcon(Icons.refresh), findsNothing);
      expect(
        find.descendant(
          of: find.byType(StudioLoadingSlot),
          matching: find.byType(StudioLoading),
        ),
        findsOneWidget,
      );
      // Conversation status keeps its artwork while the header owns animation.
      expect(
        find.descendant(
          of: find.byType(StudioWorkingIndicator),
          matching: find.byType(CustomPaint),
        ),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.pending_outlined), findsNothing);
      expect(tester.getRect(find.text('Bots are working')), before);
      change(() => refreshing = false);
      await tester.pump();
      await tester.pump();
      expect(find.byType(StudioLoading), findsOneWidget);
      expect(
        tester.widget<StudioLoading>(find.byType(StudioLoading)).label,
        'Bots are working',
      );
    },
  );

  testWidgets('independent working items each retain their pulse', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              StudioWorkingIndicator.independent(
                label: 'Atlas running',
                color: Colors.teal,
              ),
              StudioWorkingIndicator.independent(
                label: 'Mira running',
                color: Colors.teal,
              ),
              Icon(Icons.chat_bubble_outline, size: 18, color: Colors.teal),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(StudioLoading), findsNWidgets(2));
    expect(find.byIcon(Icons.chat_bubble_outline), findsOneWidget);
  });

  testWidgets(
    'hidden work and header slots cannot retain the visible placement',
    (tester) async {
      var hidden = false;
      late StateSetter change;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                change = setState;
                return Column(
                  children: [
                    TickerMode(
                      enabled: !hidden,
                      child: const StudioWorkingIndicator(
                        label: 'First',
                        color: Colors.teal,
                      ),
                    ),
                    const StudioWorkingIndicator(
                      label: 'Visible work',
                      color: Colors.teal,
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        tester.widget<StudioLoading>(find.byType(StudioLoading)).label,
        'First',
      );
      change(() => hidden = true);
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<StudioLoading>(find.byType(StudioLoading)).label,
        'Visible work',
      );
      expect(tester.binding.transientCallbackCount, 1);
    },
  );

  testWidgets('modal header pauses underlying conversation work', (
    tester,
  ) async {
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(actions: const [StudioLoadingSlot()]),
          body: Builder(
            builder: (context) {
              page = context;
              return const Row(
                children: [
                  StudioWorkingIndicator(
                    conversation: true,
                    label: 'Hermes is working',
                    color: Colors.teal,
                  ),
                  Text('Hermes is working'),
                ],
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(StudioLoading), findsOneWidget);
    unawaited(
      showModalBottomSheet<void>(
        context: page,
        builder: (_) => const StudioLoadingFrame(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              StudioLoadingSlot(),
              StudioPageLoading.waiting(label: 'Modal read'),
              Text('Models'),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byType(StudioLoading), findsOneWidget);
    expect(
      tester.widget<StudioLoading>(find.byType(StudioLoading)).label,
      'Modal read',
    );
    expect(find.text('Hermes is working'), findsOneWidget);
    expect(find.byIcon(Icons.pending_outlined), findsNothing);
    expect(
      find.descendant(
        of: find.byType(StudioWorkingIndicator),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
    Navigator.of(page).pop();
    await tester.pump();
    expect(find.byIcon(Icons.pending_outlined), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byType(StudioLoading), findsOneWidget);
    expect(
      tester.widget<StudioLoading>(find.byType(StudioLoading)).label,
      'Hermes is working',
    );
  });

  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('action icons stay fixed ${brightness.name} $scale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final semantics = tester.ensureSemantics();
        try {
          var busy = false;
          var taps = 0;
          late StateSetter change;
          final frame = GlobalKey();
          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: wingTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: RepaintBoundary(key: frame, child: child!),
              ),
              home: Scaffold(
                appBar: AppBar(title: const Text('Action icons')),
                body: StatefulBuilder(
                  builder: (_, setState) {
                    change = setState;
                    return ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        TextButton(
                          key: const Key('compact-action'),
                          onPressed: busy ? null : () => taps++,
                          child: StudioActionLabel.compact(
                            'Open',
                            busy: busy,
                            icon: Icons.open_in_new,
                          ),
                        ),
                        TextButton(
                          key: const Key('row-action'),
                          onPressed: busy ? null : () => taps++,
                          child: StudioActionLabel.row(
                            'Support Wing',
                            busy: busy,
                            icon: Icons.favorite_outline,
                          ),
                        ),
                        ActivityDetailAction(
                          label: 'Preview file',
                          icon: Icons.visibility_outlined,
                          busy: busy,
                          onPressed: () => taps++,
                        ),
                        TextButton(
                          onPressed: () => taps++,
                          child: const Text('Cancel'),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          );
          final iconRects = {
            for (final icon in [
              Icons.open_in_new,
              Icons.favorite_outline,
              Icons.visibility_outlined,
            ])
              icon: tester.getRect(find.byIcon(icon)),
          };
          final buttonRect = tester.getRect(find.byTooltip('Preview file'));
          for (final phase in ['pending', 'ready']) {
            change(() => busy = phase == 'pending');
            await tester.pump(const Duration(milliseconds: 350));
            for (final icon in iconRects.keys) {
              if (busy && icon == Icons.visibility_outlined) {
                expect(find.byIcon(icon), findsNothing);
                expect(find.byType(CircularProgressIndicator), findsOneWidget);
              } else {
                expect(find.byIcon(icon), findsOneWidget);
                expect(tester.getRect(find.byIcon(icon)), iconRects[icon]);
              }
            }
            expect(tester.getRect(find.byTooltip('Preview file')), buttonRect);
            if (busy) {
              await tester.tap(find.byTooltip('Preview file'));
              expect(taps, 0);
            }
            expect(find.byType(StudioLoading), findsNothing);
            final action = find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == 'Preview file',
            );
            expect(
              tester.widget<IconButton>(action).onPressed,
              busy ? isNull : isNotNull,
            );
            expect(
              find.bySemanticsLabel(busy ? 'Open, in progress' : 'Open'),
              findsOneWidget,
            );
            await tester.tap(find.text('Cancel'));
            expect(taps, phase == 'pending' ? 1 : 2);
            expect(tester.takeException(), isNull);
            if (const bool.fromEnvironment('STUDIO_LOADING_REVIEW')) {
              await tester.runAsync(() async {
                final boundary =
                    frame.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary;
                final pixels = await boundary.toImage();
                final bytes = await pixels.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                final directory = Directory(
                  'build/design-previews/loading-family/site/actions',
                )..createSync(recursive: true);
                await File(
                  '${directory.path}/${brightness.name}-$scale-$phase.png',
                ).writeAsBytes(bytes!.buffer.asUint8List());
                pixels.dispose();
              });
            }
          }
          await tester.tap(find.byTooltip('Preview file'));
          expect(taps, 3);
        } finally {
          semantics.dispose();
        }
      });
    }
  }

  setUpAll(() async {
    if (!const bool.fromEnvironment('STUDIO_LOADING_REVIEW') &&
        !const bool.fromEnvironment('CAPTURE_LOADING_CORRECTIONS')) {
      return;
    }
    for (final entry in {
      'Roboto': 'build/studio-roboto.ttf',
      'MaterialIcons': 'build/studio-icons.otf',
      'WingIcons': 'assets/fonts/wing-icons.ttf',
    }.entries) {
      await (FontLoader(entry.key)..addFont(
            File(entry.value).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    }
  });
  for (final reduced in [false, true]) {
    testWidgets(
      'active work uses the pulse in one fixed status slot reduced=$reduced',
      (tester) async {
        var active = true;
        var visible = true;
        var taps = 0;
        late StateSetter change;
        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                change = setState;
                return MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(disableAnimations: reduced),
                  child: TickerMode(
                    enabled: visible,
                    child: Scaffold(
                      appBar: AppBar(actions: const [StudioLoadingSlot()]),
                      body: Row(
                        children: [
                          if (active)
                            StudioWorkingIndicator(
                              label: 'Hermes is working',
                              color: Colors.teal,
                            )
                          else
                            const Icon(
                              Icons.help_outline,
                              size: 18,
                              color: Colors.teal,
                            ),
                          const SizedBox(width: 8),
                          const Text('Work status'),
                          IconButton(
                            tooltip: 'Stop work',
                            onPressed: () => taps++,
                            icon: const Icon(Icons.stop),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pump();
        final statusRect = tester.getRect(find.text('Work status'));
        final actionRect = tester.getRect(find.byTooltip('Stop work'));
        expect(find.byType(StudioLoading), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.binding.transientCallbackCount, reduced ? 0 : 1);
        expect(tester.getRect(find.text('Work status')), statusRect);
        await tester.tap(find.byTooltip('Stop work'));
        expect(taps, 1);
        change(() => visible = false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.binding.transientCallbackCount, 0);
        change(() {
          visible = true;
          active = false;
        });
        await tester.pump();
        expect(find.byType(StudioLoading), findsNothing);
        expect(find.byIcon(Icons.help_outline), findsOneWidget);
        expect(tester.getRect(find.text('Work status')), statusRect);
        expect(tester.getRect(find.byTooltip('Stop work')), actionRect);
        expect(find.byType(ShaderMask), findsNothing);
      },
    );
  }
  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('loading family render ${brightness.name} $scale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(scale == 1 ? 390 : 320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var available = false;
        late StateSetter change;
        final frame = GlobalKey();
        await tester.pumpWidget(
          MaterialApp(
            theme: wingTheme(brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: RepaintBoundary(key: frame, child: child!),
            ),
            home: Scaffold(
              appBar: AppBar(
                title: const Text('Wing loading'),
                actions: const [StudioLoadingSlot()],
              ),
              body: StatefulBuilder(
                builder: (_, setState) {
                  change = setState;
                  return StudioLoadingRegion(
                    busy: true,
                    available: available,
                    label: 'Loading chats',
                    child: ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        const SizedBox(height: 24),
                        const Text(
                          'Your workspace',
                          style: TextStyle(fontSize: 24),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          available
                              ? 'Saved chats are ready.'
                              : 'Waiting for your first chats.',
                        ),
                        const SizedBox(height: 24),
                        ListTile(
                          title: const Text('Saving changes'),
                          trailing: const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(
                              semanticsLabel: 'Saving changes',
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        IconButton(
                          tooltip: 'Cancel',
                          onPressed: () {},
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        );
        for (final phase in ['blocked', 'ready']) {
          change(() => available = phase == 'ready');
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pump();
          expect(
            find.byType(StudioLoading),
            available ? findsNothing : findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          if (const bool.fromEnvironment('STUDIO_LOADING_REVIEW')) {
            await tester.runAsync(() async {
              final boundary =
                  frame.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary;
              final pixels = await boundary.toImage();
              final bytes = await pixels.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final directory = Directory(
                'build/design-previews/loading-family/site/renders',
              )..createSync(recursive: true);
              await File(
                '${directory.path}/${brightness.name}-$scale-$phase.png',
              ).writeAsBytes(bytes!.buffer.asUint8List());
              pixels.dispose();
            });
          }
        }
      });
    }
  }
  testWidgets(
    'held background read stays quiet, usable and publishes new data',
    (tester) async {
      var busy = false;
      var title = 'Saved chats';
      var taps = 0;
      late StateSetter change;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(actions: const [StudioLoadingSlot()]),
            body: StatefulBuilder(
              builder: (_, setState) {
                change = setState;
                return StudioLoadingRegion(
                  busy: busy,
                  available: true,
                  label: 'Loading chats',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(title),
                      TextButton(
                        onPressed: () => taps++,
                        child: const Text('Open'),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
      final before = tester.getRect(find.text('Open'));
      change(() => busy = true);
      await tester.pump(const Duration(seconds: 12));
      expect(find.byType(StudioLoading), findsNothing);
      expect(tester.getRect(find.text('Open')), before);
      await tester.tap(find.text('Open'));
      expect(taps, 1);
      change(() {
        busy = false;
        title = 'Updated chats';
      });
      await tester.pump();
      expect(find.text('Updated chats'), findsOneWidget);
      expect(tester.getRect(find.text('Open')), before);
    },
  );
  testWidgets('loading preserves region geometry and pointer access', (
    tester,
  ) async {
    var busy = false;
    var taps = 0;
    late StateSetter change;
    final content = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(actions: const [StudioLoadingSlot()]),
          body: StatefulBuilder(
            builder: (_, setState) {
              change = setState;
              return StudioLoadingRegion(
                available: false,
                busy: busy,
                label: 'Loading chats',
                child: Column(
                  children: [
                    const SizedBox(height: 16),
                    TextButton(
                      key: content,
                      onPressed: () => taps++,
                      child: const Text('Cancel'),
                    ),
                    const Expanded(child: SizedBox()),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
    final before = tester.getRect(find.byKey(content));
    change(() => busy = true);
    await tester.pump();
    await tester.pump();
    final loading = find.byType(StudioLoading);
    expect(loading, findsOneWidget);
    expect(tester.getRect(find.byKey(content)), before);
    expect(tester.getSemantics(loading).label, 'Loading chats');
    await tester.tap(find.byKey(content));
    expect(taps, 1);
    await tester.pump(const Duration(milliseconds: 550));
    expect(tester.getRect(find.byKey(content)), before);
    change(() => busy = false);
    await tester.pump();
    await tester.pump();
    expect(loading, findsNothing);
    expect(tester.getRect(find.byKey(content)), before);
  });

  testWidgets('nested regions use one cue and preserve local action feedback', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(actions: const [StudioLoadingSlot()]),
          body: const StudioLoadingRegion(
            available: false,
            busy: true,
            label: 'Loading workspace',
            child: StudioLoadingRegion(
              busy: true,
              label: 'Loading chats',
              available: false,
              child: Center(
                child: SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(
                    semanticsLabel: 'Saving file',
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(StudioLoading), findsOneWidget);
    expect(find.bySemanticsLabel('Loading workspace'), findsOneWidget);
    expect(find.bySemanticsLabel('Loading chats'), findsNothing);
    expect(find.bySemanticsLabel('Saving file'), findsOneWidget);
  });

  for (final reduced in [false, true]) {
    testWidgets('motion admission and stable semantics reduced=$reduced', (
      tester,
    ) async {
      var visible = true;
      late StateSetter change;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              change = setState;
              return MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(disableAnimations: reduced),
                child: TickerMode(
                  enabled: visible,
                  child: const StudioLoading(label: 'Preparing file'),
                ),
              );
            },
          ),
        ),
      );
      final loading = find.byType(StudioLoading);
      final before = tester.getRect(loading);
      await tester.pump(const Duration(milliseconds: 550));
      expect(tester.getRect(loading), before);
      expect(tester.getSemantics(loading).label, 'Preparing file');
      expect(tester.binding.transientCallbackCount, reduced ? 0 : 1);
      change(() => visible = false);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      change(() => visible = true);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, reduced ? 0 : 1);
    });
  }

  for (final available in [false, true]) {
    testWidgets('pull refresh respects available=$available', (tester) async {
      final complete = Completer<void>();
      var refreshes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(actions: const [StudioLoadingSlot()]),
            body: StudioRefresh(
              available: available,
              onRefresh: () {
                refreshes++;
                return complete.future;
              },
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [SizedBox(height: 800, child: Text('Chats'))],
              ),
            ),
          ),
        ),
      );
      final before = tester.getTopLeft(find.text('Chats'));
      await tester.drag(find.byType(ListView), const Offset(0, 600));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(refreshes, 1);
      expect(
        find.byType(StudioLoading),
        available ? findsNothing : findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      complete.complete();
      await tester.pumpAndSettle();
      expect(find.byType(StudioLoading), findsNothing);
      expect(tester.getTopLeft(find.text('Chats')), before);
    });
  }

  testWidgets(
    'StudioRefresh opens Airy rubber-band space with pulsing Wing, launches 1-DOF rubber-band flight with overshoot on release, and hands off to header Wing',
    (tester) async {
      final complete = Completer<void>();
      var refreshes = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            appBar: AppBar(
              title: const Text('Deploy'),
              actions: const [
                StudioLoadingSlot(),
                SizedBox(width: 16),
              ],
            ),
            body: StudioRefresh(
              available: false,
              label: 'Refreshing items',
              onRefresh: () {
                refreshes++;
                return complete.future;
              },
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [SizedBox(height: 120, child: Text('Short list'))],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('studio-refresh-indicator')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('studio-refresh-flight-wing')),
        findsNothing,
      );
      expect(tester.binding.transientCallbackCount, 0);

      // Drag down gently first: borderless Wing fades in smoothly while the
      // top-right header Wing stays quiet until finger release.
      final beforeTop = tester.getTopLeft(find.text('Short list')).dy;
      final slotCenter = tester.getCenter(
        find.byKey(const ValueKey('studio-loading-slot')),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(ListView)),
      );
      await gesture.moveBy(const Offset(0, 48));
      await tester.pump();
      final indicator = find.byKey(const ValueKey('studio-refresh-indicator'));
      expect(indicator, findsOneWidget);
      expect(find.byType(StudioLoading), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      // Hold-pulse ticker is active while dragging.
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      // Even an exaggerated drag caps the Airy rubber-band gap smoothly (<= 92 dp)
      // and keeps the top-right header Wing quiet while the finger is still down.
      await gesture.moveBy(const Offset(0, 600));
      await tester.pump();
      expect(indicator, findsOneWidget);
      expect(find.byType(StudioLoading), findsNothing);
      final pulledTop = tester.getTopLeft(find.text('Short list')).dy;
      expect(pulledTop - beforeTop, greaterThan(60));
      expect(pulledTop - beforeTop, lessThanOrEqualTo(92.5));
      expect(tester.getRect(indicator).bottom, lessThanOrEqualTo(pulledTop));
      final startCenter = tester.getCenter(indicator);

      // Release finger: pull Wing detaches into 1-DOF rubber-band flight toward
      // the top-right slot while the header slot stays held (never two Wings).
      await gesture.up();
      await tester.pump();
      final flightWing = find.byKey(const ValueKey('studio-refresh-flight-wing'));
      expect(flightWing, findsOneWidget);
      expect(indicator, findsNothing);
      expect(find.byType(StudioLoading), findsNothing);

      // Sample mid-flight frames to verify pure 1-DOF straight axis motion,
      // visible overshoot past the slot, and back-and-forth oscillation.
      final axisDelta = slotCenter - startCenter;
      final axisLength = axisDelta.distance;
      final unit = axisDelta / axisLength;
      final projections = <double>[];
      var maxPerpendicularError = 0.0;
      for (var ms = 20; ms <= 460; ms += 20) {
        await tester.pump(const Duration(milliseconds: 20));
        if (flightWing.evaluate().isEmpty) break;
        final pos = tester.getCenter(flightWing);
        final rel = pos - slotCenter;
        final along = rel.dx * unit.dx + rel.dy * unit.dy;
        final perp = (rel.dx * -unit.dy + rel.dy * unit.dx).abs();
        projections.add(along);
        if (perp > maxPerpendicularError) {
          maxPerpendicularError = perp;
        }
      }
      // Strictly 1-DOF along the movement axis (zero perpendicular wiggle).
      expect(maxPerpendicularError, lessThan(0.5));
      // First visibly overshoots past the slot (> +8 dp), then pulls back (< -3 dp).
      final maxOvershoot = projections.reduce((a, b) => a > b ? a : b);
      final firstOvershootIdx = projections.indexWhere((p) => p > 8.0);
      expect(maxOvershoot, greaterThan(8.0));
      expect(maxOvershoot, lessThanOrEqualTo(18.0));
      expect(firstOvershootIdx, greaterThanOrEqualTo(0));
      final reboundAfterOvershoot = projections
          .sublist(firstOvershootIdx + 1)
          .reduce((a, b) => a < b ? a : b);
      expect(reboundAfterOvershoot, lessThan(-3.0));

      // After flight settles, overlay is removed and StudioLoading takes over
      // seamlessly inside StudioLoadingSlot.
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(refreshes, 1);
      expect(flightWing, findsNothing);
      expect(indicator, findsNothing);
      expect(find.byType(StudioLoading), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      complete.complete();
      await tester.pumpAndSettle();
      expect(find.byType(StudioLoading), findsNothing);
      expect(tester.getTopLeft(find.text('Short list')).dy, beforeTop);
      expect(tester.binding.transientCallbackCount, 0);
    },
  );

  testWidgets(
    'StudioRefresh cleans up active flight overlay on mid-flight dispose',
    (tester) async {
      final complete = Completer<void>();
      var mountedRefresh = true;
      late StateSetter update;

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: Scaffold(
            appBar: AppBar(actions: const [StudioLoadingSlot()]),
            body: StatefulBuilder(
              builder: (_, setState) {
                update = setState;
                if (!mountedRefresh) {
                  return const Center(child: Text('Replaced'));
                }
                return StudioRefresh(
                  available: false,
                  onRefresh: () => complete.future,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: const [SizedBox(height: 120, child: Text('Item'))],
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(ListView)),
      );
      await gesture.moveBy(const Offset(0, 360));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(
        find.byKey(const ValueKey('studio-refresh-flight-wing')),
        findsOneWidget,
      );

      // Unmount mid-flight: overlay must be removed cleanly with zero errors.
      update(() => mountedRefresh = false);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('studio-refresh-flight-wing')),
        findsNothing,
      );
      expect(find.text('Replaced'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(tester.binding.transientCallbackCount, 0);
    },
  );

  testWidgets(
    'StudioRefresh respects enabled=false and reduced motion without stray tickers',
    (tester) async {
      var refreshes = 0;
      var enabled = false;
      var reduced = false;
      late StateSetter update;

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.light),
          home: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(disableAnimations: reduced),
                child: Scaffold(
                  appBar: AppBar(actions: const [StudioLoadingSlot()]),
                  body: StudioRefresh(
                    available: true,
                    enabled: enabled,
                    onRefresh: () async {
                      refreshes++;
                    },
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: const [SizedBox(height: 120, child: Text('Item'))],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );

      // Disabled pull does not reveal Wing or call onRefresh.
      final disabledGesture = await tester.startGesture(
        tester.getCenter(find.byType(ListView)),
      );
      await disabledGesture.moveBy(const Offset(0, 320));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('studio-refresh-indicator')),
        findsNothing,
      );
      await disabledGesture.up();
      await tester.pumpAndSettle();
      expect(refreshes, 0);

      // Reduced motion reveals static Wing inside opened gap with zero tickers.
      update(() {
        enabled = true;
        reduced = true;
      });
      await tester.pump();
      final reducedGesture = await tester.startGesture(
        tester.getCenter(find.byType(ListView)),
      );
      await reducedGesture.moveBy(const Offset(0, 260));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('studio-refresh-indicator')),
        findsOneWidget,
      );
      expect(tester.binding.transientCallbackCount, 0);
      await reducedGesture.up();
      await tester.pump();
      expect(
        find.byKey(const ValueKey('studio-refresh-indicator')),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pump();
      expect(refreshes, 1);
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
    },
  );

  testWidgets(
    'StudioSkeletonBar shares one synchronized pulse per page, stops on unmount, and respects reduced motion',
    (tester) async {
      var showSkeletons = true;
      var reduced = false;
      var tickerEnabled = true;
      late StateSetter update;

      await tester.pumpWidget(
        MaterialApp(
          theme: wingTheme(Brightness.dark),
          home: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(disableAnimations: reduced),
                child: TickerMode(
                  enabled: tickerEnabled,
                  child: Scaffold(
                    body: StudioPageLoading(
                      active: false,
                      label: 'Loading',
                      child: showSkeletons
                          ? const Column(
                              children: [
                                StudioSkeletonBar(
                                  key: ValueKey('sk-1'),
                                  height: 14,
                                  widthFactor: 0.6,
                                ),
                                StudioSkeletonBar(
                                  key: ValueKey('sk-2'),
                                  height: 12,
                                  widthFactor: 0.8,
                                ),
                                StudioSkeletonLine(
                                  key: ValueKey('sk-line'),
                                  style: TextStyle(fontSize: 16),
                                  widthFactor: 0.5,
                                  semanticsLabel: 'Loading title',
                                ),
                              ],
                            )
                          : const Text('Loaded'),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );

      await tester.pump();
      // Three skeleton placeholders inside StudioPageLoading share one ticker.
      expect(tester.binding.transientCallbackCount, 1);

      double barAlpha(Key key) {
        final box = tester.widget<DecoratedBox>(
          find.descendant(of: find.byKey(key), matching: find.byType(DecoratedBox)),
        );
        return (box.decoration as BoxDecoration).color!.a;
      }

      final startAlpha1 = barAlpha(const ValueKey('sk-1'));
      final startAlpha2 = barAlpha(const ValueKey('sk-2'));
      expect(startAlpha1, closeTo(startAlpha2, 0.001));

      // Half-cycle (800ms) peaks smoothly in unison across sibling bars.
      await tester.pump(const Duration(milliseconds: 800));
      final peakAlpha1 = barAlpha(const ValueKey('sk-1'));
      final peakAlpha2 = barAlpha(const ValueKey('sk-2'));
      expect(peakAlpha1, greaterThan(startAlpha1 + 0.15));
      expect(peakAlpha1, closeTo(peakAlpha2, 0.001));

      // Reduced motion stops the pulse and renders staticAlpha.
      update(() => reduced = true);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      expect(
        barAlpha(const ValueKey('sk-1')),
        closeTo(StudioSkeletonBar.staticAlpha, 0.01),
      );

      // Re-enabling motion resumes the single shared ticker; hidden ticker stops it.
      update(() => reduced = false);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 1);
      update(() => tickerEnabled = false);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      update(() => tickerEnabled = true);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 1);

      // Unmounting all skeletons stops the shared ticker immediately.
      update(() => showSkeletons = false);
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
      expect(find.text('Loaded'), findsOneWidget);
    },
  );
}

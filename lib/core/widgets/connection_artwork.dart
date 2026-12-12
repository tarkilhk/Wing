import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../models/connection_suggestion.dart';

/// Original Wing illustrations. All geometry is in a 360 by 156 view box.
/// The subject stays on the right so labels can grow independently.
class ConnectionArtwork extends StatelessWidget {
  const ConnectionArtwork(this.scene, {super.key, this.captioned = false});
  final ConnectionScene scene;
  final bool captioned;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _ScenePainter(scene, captioned),
      child: const SizedBox.expand(),
    ),
  );
}

class _ScenePainter extends CustomPainter {
  const _ScenePainter(this.scene, this.captioned);
  final ConnectionScene scene;
  final bool captioned;

  @override
  bool shouldRepaint(_ScenePainter old) =>
      old.scene != scene || old.captioned != captioned;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final stage = _Stage(canvas);
    final (sky, horizon, ground, ink) = switch (scene) {
      ConnectionScene.trail => (0x367e91, 0xffd398, 0xe18b64, 0x103842),
      ConnectionScene.sunrise => (0x656da1, 0xffbb8a, 0xf38467, 0x262942),
      ConnectionScene.harbor => (0x24587a, 0x95ccd5, 0xffdd95, 0x183853),
      ConnectionScene.library => (0x473455, 0xa36370, 0xe7a467, 0x412f49),
      ConnectionScene.mail => (0x345878, 0x8fc9ca, 0xffbf85, 0x24384d),
      ConnectionScene.garden => (0x368784, 0xf2d698, 0xf1ac7c, 0x123d3b),
      ConnectionScene.station => (0x74465d, 0xffad71, 0xffdd9e, 0x412837),
      ConnectionScene.studio => (0x665b92, 0xe1a195, 0xffd893, 0x31304a),
      ConnectionScene.beacon => (0x34447a, 0xb97a88, 0xffc589, 0x222d4b),
      ConnectionScene.desk => (0x1c6673, 0x8bbdac, 0xf4dfae, 0x103741),
      ConnectionScene.workshop => (0x34505d, 0x768886, 0xe09561, 0x23333b),
      ConnectionScene.orbit => (0x131f47, 0x3f5698, 0xe89999, 0x1c2447),
      ConnectionScene.bridge => (0x215175, 0x70b2c7, 0xffc08b, 0x19364c),
      ConnectionScene.chart => (0x333d73, 0x7770aa, 0xffb98c, 0x282443),
      ConnectionScene.market => (0x478395, 0xffd9aa, 0xc56755, 0x2b3745),
      ConnectionScene.palette => (0x904760, 0xe39683, 0xf5ce84, 0x42283f),
      ConnectionScene.night => (0x172449, 0x456396, 0xa68fa9, 0x161f3b),
      ConnectionScene.summit => (0x515186, 0xf2ac9e, 0xffcd92, 0x302d54),
    };
    final bounds = Offset.zero & size;
    canvas.save();
    canvas.clipRect(bounds);
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [stage.color(sky), stage.color(horizon), stage.color(ground)],
        ).createShader(bounds),
    );
    canvas.save();
    final scale = math.min(size.height / 156, size.width / 324);
    canvas.translate(size.width - 360 * scale, size.height - 156 * scale);
    canvas.scale(scale);
    stage.draw(scene, ink);
    canvas.restore();
    if (captioned) {
      // Fade into solid ink at the scene boundary even on wide screens.
      final fadeWidth = math.min(size.width, 360 * scale);
      canvas.drawRect(
        bounds,
        Paint()
          ..shader =
              LinearGradient(
                colors: [
                  stage.color(ink),
                  stage.color(ink).withValues(alpha: .97),
                  stage.color(ink).withValues(alpha: .76),
                  stage.color(ink).withValues(alpha: 0),
                ],
                stops: const [0, .38, .56, .77],
              ).createShader(
                Rect.fromLTWH(
                  size.width - fadeWidth,
                  0,
                  fadeWidth,
                  size.height,
                ),
              ),
      );
    }
    canvas.restore();
  }
}

class _Stage {
  _Stage(this.canvas);
  final Canvas canvas;
  final Paint _brush = Paint();
  final Paint _stroke = Paint()..strokeCap = StrokeCap.round;
  Color color(int rgb) => Color(0xff000000 | rgb);
  Paint paint(int rgb, [double opacity = 1]) =>
      _brush..color = color(rgb).withValues(alpha: opacity);
  void block(
    int c,
    double x,
    double y,
    double w,
    double h, [
    double radius = 0,
  ]) {
    final rect = Rect.fromLTWH(x, y, w, h);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(radius)),
      paint(c),
    );
  }

  void disk(int c, double x, double y, double r, [double alpha = 1]) =>
      canvas.drawCircle(Offset(x, y), r, paint(c, alpha));
  void line(
    int c,
    double x,
    double y,
    double u,
    double v, [
    double width = 1.5,
  ]) {
    canvas.drawLine(
      Offset(x, y),
      Offset(u, v),
      _stroke
        ..color = color(c)
        ..strokeWidth = width,
    );
  }

  void shape(int c, List<double> xy, [double opacity = 1]) {
    final path = Path()..moveTo(xy[0], xy[1]);
    for (var i = 2; i < xy.length; i += 2) {
      path.lineTo(xy[i], xy[i + 1]);
    }
    canvas.drawPath(path..close(), paint(c, opacity));
  }

  void sun(double x, double y, double radius) {
    disk(0xffe3a2, x, y, radius * 1.5, .24);
    disk(0xffefbe, x, y, radius);
  }

  void stars() {
    for (var i = 0; i < 31; i++) {
      disk(
        0xffedcf,
        (37 * i + 19) % 359.0,
        (i * 73 + 18) % 89.0,
        i % 4 == 0 ? 1.25 : .65,
        .86,
      );
    }
  }

  void birds(int ink) {
    for (final (x, y) in [(228.0, 29.0), (243.0, 20.0), (74.0, 43.0)]) {
      canvas.drawPath(
        Path()
          ..moveTo(x - 6, y - 2)
          ..quadraticBezierTo(x - 2, y - 2, x, y + 1)
          ..quadraticBezierTo(x + 2, y - 3, x + 6, y - 3),
        Paint()
          ..color = color(ink)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  void water(int c) {
    block(c, -1000, 94, 1500, 62);
    for (var i = 0; i < 27; i++) {
      final x = (122.47 * i) % 360, y = 98 + i * 2.1;
      line(0x80b8bb, x, y, x + 5 + i % 7 * 3, y, 1);
    }
    for (var i = 0; i < 5; i++) {
      line(
        0xf7cd95,
        292.0 + i % 2 * 7,
        98 + i * 4.0,
        326.0 - i * 2,
        98 + i * 4.0,
        2,
      );
    }
  }

  void hills() {
    shape(0x568796, [
      -1000,
      53,
      0,
      53,
      45,
      28,
      81,
      60,
      112,
      45,
      130,
      61,
      185,
      41,
      212,
      60,
      224,
      55,
      263,
      81,
      298,
      71,
      308,
      74,
      360,
      45,
      360,
      156,
      -1000,
      156,
    ]);
    shape(0x295568, [
      -1000,
      69,
      0,
      69,
      35,
      57,
      153,
      80,
      186,
      69,
      236,
      79,
      285,
      93,
      360,
      72,
      360,
      156,
      -1000,
      156,
    ]);
  }

  void pine(int c, double x, double y, double h) {
    for (var i = 0; i < 3; i++) {
      final w = h * (.14 + i * .035), base = y - h * (2 - i) * .23;
      shape(c, [x - w, base, x, base - h * .54, x + w, base]);
    }
  }

  void draw(ConnectionScene scene, int ink) {
    switch (scene) {
      case ConnectionScene.trail:
        sun(294, 57, 26);
        birds(ink);
        hills();
        shape(0x498879, [
          160,
          140,
          204,
          120,
          280,
          100,
          360,
          85,
          360,
          156,
          160,
          156,
        ]);
        shape(0x163e47, [
          -1000,
          55,
          0,
          55,
          54,
          78,
          72,
          72,
          145,
          89,
          182,
          83,
          249,
          110,
          360,
          136,
          360,
          156,
          -1000,
          156,
        ]);
        shape(0x0b303a, [248, 156, 360, 110, 360, 156]);
        canvas.drawPath(
          Path()
            ..moveTo(243, 156)
            ..cubicTo(300, 127, 353, 128, 293, 119)
            ..quadraticBezierTo(247, 113, 315, 100)
            ..quadraticBezierTo(260, 113, 302, 117)
            ..cubicTo(371, 127, 311, 132, 272, 156)
            ..close(),
          paint(0xffcb89),
        );
        for (final (x, y, h) in [
          (28, 100, 53),
          (55, 106, 38),
          (185, 99, 41),
          (204, 101, 31),
          (218, 106, 48),
          (231, 111, 33),
          (244, 112, 24),
          (334, 118, 33),
          (347, 111, 49),
          (358, 108, 60),
        ]) {
          pine(0x103741, x.toDouble(), y.toDouble(), h.toDouble());
        }
      case ConnectionScene.summit:
        sun(306, 46, 22);
        hills();
        shape(0x665a87, [124, 156, 206, 93, 267, 24, 360, 120, 360, 156]);
        shape(0xffebd0, [
          225,
          72,
          267,
          24,
          306,
          64,
          277,
          54,
          270,
          68,
          256,
          49,
          245,
          68,
        ]);
        shape(0x493f69, [
          267,
          24,
          360,
          120,
          360,
          156,
          253,
          156,
          285,
          100,
          264,
          82,
          273,
          61,
        ], .6);
        shape(ink, [
          -1000,
          96,
          0,
          96,
          82,
          77,
          278,
          147,
          360,
          104,
          360,
          156,
          -1000,
          156,
        ]);
        for (int i = 0; i < 7; i++) {
          pine(ink, 296 + i * 11.0, 146 - i * 5.0, 26 + (i % 3) * 8.0);
        }
      case ConnectionScene.harbor:
      case ConnectionScene.bridge:
      case ConnectionScene.beacon:
        sun(310, 61, 21);
        hills();
        water(0x37798c);
        birds(ink);
        if (scene == ConnectionScene.harbor) {
          shape(ink, [220, 112, 308, 112, 293, 122, 232, 122]);
          line(ink, 271, 29, 271, 112, 2);
          shape(0xffedc9, [266, 35, 266, 106, 216, 106]);
          shape(0xf0be7f, [266, 78, 266, 106, 216, 106]);
          shape(0xe98467, [276, 53, 302, 106, 276, 106]);
          shape(ink, [
            232,
            125,
            296,
            125,
            251,
            128,
            283,
            133,
            241,
            132,
            250,
            130,
          ], .52);
        } else if (scene == ConnectionScene.beacon) {
          shape(0xffe4a1, [281, 43, 360, 13, 360, 72], .55);
          shape(0xffe5c4, [257, 122, 266, 42, 283, 42, 293, 122]);
          shape(0xd3614f, [262, 73, 287, 73, 290, 91, 260, 91]);
          block(ink, 261, 47, 28, 5);
          block(ink, 265, 29, 20, 18);
          block(0xffdc80, 268, 32, 14, 12);
          shape(ink, [258, 29, 275, 17, 292, 29]);
          shape(ink, [
            193,
            156,
            241,
            117,
            285,
            107,
            321,
            120,
            360,
            143,
            360,
            156,
          ]);
        } else {
          for (final x in [150.0, 278.0]) {
            block(ink, x - 5, 35, 10, 88);
            block(ink, x - 9, 116, 18, 8);
            for (int i = 0; i <= 14; i++) {
              final d = i / 14.0;
              final y = 38 + 184 * d * (1 - d);
              line(ink, x + i * 9, y, x + i * 9, 92, 1);
              line(
                ink,
                x + i * 9,
                y,
                x + i * 9 + 9,
                38 + 184 * (d + 1 / 14) * (1 - d - 1 / 14),
                3,
              );
            }
          }
          block(ink, -1000, 91, 1400, 8);
        }
        shape(ink, [-1000, 115, 27, 115, 118, 156, -1000, 156]);
        shape(ink, [305, 156, 360, 129, 360, 156]);
      case ConnectionScene.sunrise:
      case ConnectionScene.night:
        if (scene == ConnectionScene.night) {
          stars();
          disk(0xffebc6, 297, 44, 23);
          disk(0x314772, 307, 36, 21);
        } else {
          sun(281, 72, 25);
          birds(ink);
        }
        block(ink, -1000, 110, 1400, 48);
        for (var j = 0; j < 3; j++) {
          for (var i = 0; i < 21; i++) {
            final x = i * 19.0 - j * 7,
                y =
                    78 +
                    j * 18 +
                    math.sin(i * 11 + j * 7) * 15 +
                    (i % 5) * 3 -
                    (i == 17 ? 25 : 0);
            final c = [0x955f7a, 0x564864, 0x232f4c][j];
            block(c, x, y, 20, 100);
            block(c, x + 3, y - 4, 11, 8);
            if (i % 3 == 0) line(c, x + 5, y, x + 5, y - 13);
            if (j > 0) {
              for (var n = 0; n < 12; n++) {
                if ((n * 7 + i) % 5 < 3) {
                  block(
                    0xffd792,
                    x + n % 3 * 5 + 3,
                    y + (n ~/ 3) * 7 + 5,
                    2,
                    3,
                  );
                }
              }
            }
          }
        }
      case ConnectionScene.orbit:
      case ConnectionScene.chart:
        stars();
        if (scene == ConnectionScene.orbit) {
          canvas.save();
          canvas.translate(284, 73);
          canvas.rotate(-.34);
          disk(0xefa88a, 0, 0, 36);
          canvas.clipPath(
            Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 36)),
          );
          for (int i = 0; i < 4; i++) {
            block(0xc56b76, -40, -22.0 + i * 16, 80, 6);
          }
          canvas.restore();
          canvas.save();
          canvas.translate(284, 73);
          canvas.rotate(-.34);
          canvas.drawArc(
            const Rect.fromLTWH(-66, -12, 132, 24),
            -.25,
            3.64,
            false,
            Paint()
              ..color = color(0xffdfab)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 6,
          );
          canvas.restore();
          disk(0x80c7cc, 331, 26, 7);
          disk(0xffe3bc, 227, 102, 5);
        } else {
          const values = [83.0, 69.0, 77.0, 49.0, 58.0, 23.0];
          for (int i = 0; i < 6; i++) {
            final x = 193 + i * 28.0;
            block(0x4c537d, x - 6, values[i] + 12, 13, 119 - values[i], 3);
            if (i > 0) line(0xffdc9a, x - 28, values[i - 1], x, values[i], 2);
            disk(0xffedbc, x, values[i], 4);
          }
        }
        shape(ink, [
          -1000,
          91,
          0,
          91,
          116,
          99,
          205,
          136,
          360,
          116,
          360,
          156,
          -1000,
          156,
        ]);
      default:
        interior(scene, ink);
    }
  }

  void interior(ConnectionScene scene, int ink) {
    block(ink, -1000, 114, 1400, 42);
    block(0x855353, -1000, 110, 1400, 10);
    if (scene == ConnectionScene.library || scene == ConnectionScene.studio) {
      block(ink, -1000, 8, 1185, 102);
      for (int i = 0; i < 20; i++) {
        block(
          [0x96586a, 0xcf8070, 0x376573, 0xd8a272, 0x694968][i % 5],
          6 + i % 10 * 17.0,
          28 + (i ~/ 10) * 51.0 - i % 5 * 2,
          13,
          29 + i % 5 * 2.0,
          2,
        );
      }
      block(0xb37567, -1000, 56, 1184, 6);
    } else {
      sun(62, 48, 22);
      hills();
      block(ink, -1000, 110, 1400, 46);
    }
    switch (scene) {
      case ConnectionScene.library:
        disk(0xffda90, 271, 73, 56, .12);
        shape(0xffcd82, [253, 55, 288, 55, 349, 134, 170, 134], .36);
        line(ink, 317, 110, 332, 41, 6);
        line(ink, 332, 41, 280, 25, 6);
        line(ink, 280, 25, 270, 36, 6);
        disk(0xf3bb7f, 331, 41, 6);
        disk(0xfff7b3, 270, 54, 11);
        shape(0x244958, [240, 54, 256, 32, 284, 32, 300, 54]);
        block(ink, 299, 104, 44, 6, 3);
        shape(0xffdeb0, [
          195,
          134,
          216,
          107,
          267,
          116,
          307,
          106,
          326,
          133,
          267,
          141,
        ]);
        shape(0xfff0c5, [
          267,
          116,
          295,
          100,
          304,
          99,
          320,
          128,
          293,
          130,
          267,
          141,
        ]);
        shape(0xf7bd88, [
          267,
          116,
          242,
          102,
          220,
          99,
          204,
          129,
          240,
          130,
          267,
          141,
        ]);
        for (int i = 0; i < 3; i++) {
          line(0xb97762, 282, 114 + i * 5.0, 302, 108 + i * 5.0);
          line(0xb97762, 252, 115 + i * 5.0, 221, 108 + i * 5.0);
        }
      case ConnectionScene.mail:
        birds(ink);
        block(0x32596a, 274, 73, 10, 70);
        block(0x21465b, 230, 53, 96, 49, 17);
        block(0x42788a, 228, 51, 54, 51, 18);
        block(ink, 234, 61, 42, 34, 10);
        block(0xfff1ce, 212, 70, 54, 33, 3);
        shape(0xe8a47d, [212, 71, 239, 91, 266, 71]);
        line(0xe76a55, 299, 82, 299, 26, 5);
        block(0xf58464, 298, 25, 26, 14, 2);
        disk(0xf6d786, 299, 82, 4);
      case ConnectionScene.garden:
      case ConnectionScene.studio:
        if (scene == ConnectionScene.studio) {
          block(0xffdda1, 212, 80, 75, 29, 3);
          for (int i = 0; i < 3; i++) {
            block(0xae6370, 203 + i % 2 * 6, 111 + i * 10.0, 90, 8, 2);
          }
        }
        for (int i = 0; i < 3; i++) {
          final x = 219 + i * 48.0 + (scene == ConnectionScene.studio ? 12 : 0),
              y = i == 1 ? 84.0 : 107.0;
          if (scene == ConnectionScene.studio && i < 2) continue;
          line(ink, x, y, x, y - 55, 3);
          for (int j = 0; j < 4; j++) {
            final d = j.isEven ? 1.0 : -1.0, top = y - j * 12;
            canvas.drawPath(
              Path()
                ..moveTo(x, top)
                ..quadraticBezierTo(x + d * 22, top - 1, x + d * 25, top - 25)
                ..quadraticBezierTo(x + d * 4, top - 24, x, top),
              paint(j.isEven ? 0x357564 : 0x71b488),
            );
          }
          shape(0xd57357, [
            x - 18,
            y,
            x + 18,
            y,
            x + 13,
            y + 31,
            x - 13,
            y + 31,
          ]);
          block(0xffbd83, x - 20, y, 40, 7, 2);
        }
        if (scene == ConnectionScene.studio) {
          for (int j = 0; j < 4; j++) {
            line(
              j.isEven ? 0x304368 : 0xfcc676,
              248,
              88,
              230 + j * 10.0,
              42 + j % 2 * 7.0,
              4,
            );
          }
        }
      case ConnectionScene.station:
        birds(ink);
        block(ink, 207, 0, 7, 110);
        block(ink, 333, 0, 7, 110);
        block(ink, 60, 36, 300, 6);
        block(0xfce6bf, 98, 73, 215, 43, 14);
        block(0xcc5a48, 98, 100, 215, 9);
        for (int i = 0; i < 8; i++) {
          block(ink, 111 + i * 25.0, 81, 17, 13, 3);
        }
        for (int i = 0; i < 3; i++) {
          line(0xe79368, 88, 122 + i * 11.0, 352, 122 + i * 11.0);
        }
        disk(ink, 275, 34, 25);
        disk(0xffefc9, 275, 34, 21);
        line(ink, 275, 34, 275, 20, 3);
        line(ink, 275, 34, 286, 40, 3);
      case ConnectionScene.desk:
        block(0xeee1be, 216, 29, 94, 100, 7);
        block(0xde7463, 216, 29, 94, 22, 6);
        for (int i = 0; i < 5; i++) {
          block(ink, 227 + i * 16.0, 22, 5, 15, 3);
        }
        for (int i = 0; i < 20; i++) {
          block(
            i == 12 ? 0xe06d52 : 0x438484,
            226 + i % 5 * 16.0,
            59 + i ~/ 5 * 16.0,
            11,
            11,
            3,
          );
        }
        line(0xffc36e, 287, 129, 333, 60, 8);
        line(ink, 284, 135, 288, 128, 4);
      case ConnectionScene.workshop:
        for (final (x, y, r) in [
          (252.0, 90.0, 31.0),
          (309.0, 48.0, 22.0),
          (319.0, 117.0, 16.0),
        ]) {
          final c = x == 252 ? 0xf0ab62 : 0x64b4ac;
          canvas.save();
          canvas.translate(x, y);
          for (int i = 0; i < 10; i++) {
            canvas.rotate(math.pi / 5);
            block(c, -r * .15, -r * 1.2, r * .3, r * .4, 2);
          }
          disk(c, 0, 0, r);
          disk(ink, 0, 0, r * .59);
          disk(c, 0, 0, r * .25);
          canvas.restore();
        }
      case ConnectionScene.market:
        block(ink, 204, 43, 136, 82, 3);
        block(0xe69c68, 198, 99, 148, 32, 4);
        for (int i = 0; i < 8; i++) {
          final c = i.isEven ? 0xc35559 : 0xffe2b0;
          final x = 192 + i * 20.0;
          shape(c, [x, 54, x + 10 - i * 2, 22, x + 28 - i * 2, 22, x + 20, 54]);
          disk(c, x + 10, 54, 10);
          disk([0xf5b659, 0xe2674e, 0x7bb381][i % 3], 212 + i * 17.0, 91, 9);
        }
        block(0x844447, 199, 108, 146, 4);
        block(0x844447, 199, 119, 146, 4);
      case ConnectionScene.palette:
        line(ink, 232, 140, 265, 17, 7);
        line(ink, 305, 140, 265, 17, 7);
        block(0xffefd4, 210, 31, 112, 81, 3);
        disk(0xef8762, 277, 56, 16);
        shape(0x51958c, [
          210,
          98,
          245,
          62,
          286,
          94,
          322,
          75,
          322,
          112,
          210,
          112,
        ]);
        shape(0x294c66, [
          210,
          107,
          243,
          85,
          296,
          103,
          322,
          85,
          322,
          112,
          210,
          112,
        ]);
        block(0x713f42, 201, 112, 130, 7, 2);
        line(0xffc667, 304, 131, 337, 72, 5);
        disk(ink, 338, 70, 5);
      default:
        break;
    }
  }
}

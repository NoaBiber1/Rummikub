import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// The correction screen's table, as seen from the player's chair: a wall, a
/// cream tabletop whose seams run toward the horizon, and the pool's tile
/// stacks standing along the horizon, softened by distance.
///
/// [horizon] is where the wall meets the table. Stacks stay [gap] clear of the
/// middle, where the deck stands. Coordinates come from a 900 px wide sketch
/// and scale with the width.
class TabletopPainter extends CustomPainter {
  const TabletopPainter({required this.horizon, this.gap = 0});

  final double horizon;
  final double gap;

  // (x, base, tiles) per stack in the sketch, whose horizon is at y = 92.
  static const _backStacks = [
    (38.0, 110.0, 4), (80.0, 116.0, 5), (146.0, 106.0, 3), (266.0, 112.0, 5),
    (308.0, 106.0, 4), (448.0, 114.0, 3), (588.0, 108.0, 5), (768.0, 112.0, 4),
    (834.0, 106.0, 3),
  ];
  static const _frontStacks = [
    (18.0, 134.0, 4), (58.0, 126.0, 5), (98.0, 136.0, 3), (190.0, 128.0, 6),
    (232.0, 136.0, 4), (326.0, 126.0, 3), (366.0, 134.0, 5), (408.0, 128.0, 4),
    (520.0, 136.0, 3), (562.0, 126.0, 6), (640.0, 134.0, 4), (680.0, 126.0, 3),
    (720.0, 136.0, 5), (806.0, 128.0, 5), (848.0, 136.0, 3),
  ];

  // Where each seam meets the horizon and the bottom edge, in sketch x.
  static const _seams = [
    (450.0, 450.0), (330.0, 190.0), (210.0, -60.0), (90.0, -300.0),
    (570.0, 710.0), (690.0, 960.0), (810.0, 1200.0),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final sx = w / 900;

    final wall = Rect.fromLTWH(0, 0, w, horizon);
    canvas.drawRect(
      wall,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFF7F5F2), Color(0xFFE9E6E0)],
        ).createShader(wall),
    );
    final panel = Paint()
      ..color = const Color(0x99DEDAD2)
      ..strokeWidth = 2;
    for (var x = 60 * sx; x < w; x += 90 * sx) {
      canvas.drawLine(Offset(x, 0), Offset(x, horizon), panel);
    }

    final table = Rect.fromLTRB(0, horizon - 4, w, h);
    canvas.drawRect(
      table,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFD6C8A8), Color(0xFFE6D8BC), Color(0xFFEFE3CA)],
          stops: [0, 0.4, 1],
        ).createShader(table),
    );
    final seam = Paint()
      ..color = const Color(0x80CDBD9B)
      ..strokeWidth = 1.5;
    for (final (top, bottom) in _seams) {
      canvas.drawLine(Offset(top * sx, horizon), Offset(bottom * sx, h), seam);
    }
    canvas.drawRect(
      Rect.fromLTWH(0, horizon - 4, w, 8),
      Paint()..color = const Color(0xB3CBBB99),
    );

    // Stacks keep a readable size on phones and do not balloon on wide
    // screens; farther ones are smaller and blurrier.
    final k = sx.clamp(0.6, 1.2);
    void stacks(List<(double, double, int)> row, double scale, double blur) {
      canvas.saveLayer(
        null,
        Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
      );
      for (final (x, base, count) in row) {
        final f = scale * k;
        final left = x * sx;
        if ((left + 22 * f - w / 2).abs() < gap / 2 + 22 * f) continue;
        paintPoolStack(
          canvas,
          Offset(left, horizon + (base - 92) * k),
          count,
          f,
        );
      }
      canvas.restore();
    }

    stacks(_backStacks, 0.6, 1.5);
    stacks(_frontStacks, 0.74, 1.1);
  }

  @override
  bool shouldRepaint(TabletopPainter old) =>
      old.horizon != horizon || old.gap != gap;
}

/// One standing stack of [count] face-down tiles whose bottom-left corner is
/// [base], at scale [f] (1 = 44 px wide).
void paintPoolStack(Canvas canvas, Offset base, int count, double f) {
  final width = 44 * f;
  final layer = 10 * f;
  final lip = 5 * f;
  final top = base.dy - count * layer;

  canvas.drawOval(
    Rect.fromCenter(
      center: Offset(base.dx + width / 2 + 3 * f, base.dy + 1.5 * f),
      width: width * 1.24,
      height: 6 * f,
    ),
    Paint()
      ..color = const Color(0x4D2B1D0B)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2),
  );
  final body = Rect.fromLTRB(base.dx, top, base.dx + width, base.dy);
  canvas.drawRect(
    body,
    Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFFF6F4EE), Color(0xFFE6E3D9)],
      ).createShader(body),
  );
  final outline = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1
    ..color = const Color(0xFFCDC9BD);
  canvas.drawRect(body, outline);
  final join = Paint()
    ..color = const Color(0xFFC4C0B3)
    ..strokeWidth = 1;
  for (var i = 1; i < count; i++) {
    final y = top + i * layer;
    canvas.drawLine(Offset(base.dx, y), Offset(base.dx + width, y), join);
  }
  final cap = Rect.fromLTWH(base.dx, top - lip, width, lip + 1);
  canvas.drawRect(cap, Paint()..color = Colors.white);
  canvas.drawRect(cap, outline..color = const Color(0xFFD6D2C7));
}

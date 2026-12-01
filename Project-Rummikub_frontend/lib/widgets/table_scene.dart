import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'tabletop.dart';

/// Where everything sits on the Play screen's tabletop, from one [Size].
///
/// Top to bottom: the header on the wall, the horizon with the pool's stacks
/// standing along it, the spot for the table photo seen in perspective
/// (narrow far edge, wide near edge), the player's rack in the foreground,
/// the Recognize button. Pure math, so it is tested without pumping widgets.
class SceneLayout {
  const SceneLayout._({
    required this.size,
    required this.compact,
    required this.header,
    required this.horizon,
    required this.board,
    required this.boardInset,
    required this.playerRack,
    required this.recognize,
    required this.startOver,
  });

  /// Below this height the scene scrolls instead of squeezing.
  static const minHeight = 620.0;

  /// Wider windows center the scene at this width.
  static const maxWidth = 1100.0;

  factory SceneLayout.of(Size size) {
    final w = size.width;
    final h = math.max(size.height, minHeight);
    final compact = w < 520;
    final pad = compact ? 10.0 : 20.0;
    const headerH = 116.0;
    const horizon = headerH + 12;

    // Bottom up: Start over, Recognize, the player's rack.
    final startOver = Rect.fromLTWH((w - 200) / 2, h - 36, 200, 32);
    final buttonW = math.min(w - 2 * pad, 360.0);
    final recognize = Rect.fromLTWH((w - buttonW) / 2, h - 94, buttonW, 56);
    final playerW = math.min(w - 2 * pad, 640.0);
    final playerH = (playerW / 4.4).clamp(70.0, 150.0);
    final playerRack = Rect.fromLTWH(
      (w - playerW) / 2,
      recognize.top - 16 - playerH,
      playerW,
      playerH,
    );

    // The photo spot starts below the nearest stacks.
    final boardTop = horizon + TabletopPainter.stackDepth(w) + 8;
    final boardBottom = playerRack.top - 14;
    final boardH = math.max(boardBottom - boardTop, 120.0);
    final side = (w * 0.07).clamp(0.0, 70.0);
    final boardW = w - 2 * (pad + side);
    final inset = math.min(boardW * 0.10, boardH * 0.16);
    final board = Rect.fromLTWH(pad + side, boardTop, boardW, boardH);

    return SceneLayout._(
      size: Size(w, h),
      compact: compact,
      header: Rect.fromLTWH(0, 0, w, headerH),
      horizon: horizon,
      board: board,
      boardInset: inset,
      playerRack: playerRack,
      recognize: recognize,
      startOver: startOver,
    );
  }

  final Size size;
  final bool compact;
  final Rect header;

  /// Where the wall meets the table.
  final double horizon;

  /// Bounding box of the table-photo spot.
  final Rect board;

  /// How far each far corner is pulled in from the near corner.
  final double boardInset;
  final Rect playerRack;
  final Rect recognize;
  final Rect startOver;
}

/// The spot on the table where the table photo goes: a dashed trapezoid,
/// like the correction screen's New set slot seen in perspective. [glow]
/// 0..1 turns it gold, as a drop target lights up.
class TableSpotPainter extends CustomPainter {
  const TableSpotPainter({required this.inset, this.glow = 0});

  /// How far the far corners are pulled in from the near ones.
  final double inset;
  final double glow;

  /// The trapezoid: also the hover hit area.
  static Path outline(Size size, double inset) {
    return roundedPolygon(
      [
        Offset(inset, 0),
        Offset(size.width - inset, 0),
        Offset(size.width, size.height),
        Offset(0, size.height),
      ],
      22,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Inside the bounds, so the hit clipper does not cut the stroke.
    final path = outline(Size(size.width - 4, size.height - 4), inset)
        .shift(const Offset(2, 2));

    canvas.drawPath(
      path,
      Paint()
        ..color = Color.lerp(
          const Color(0x2EFFFFFF),
          const Color(0x73FFF3C4),
          glow,
        )!,
    );
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5 + glow * 0.5
      ..strokeCap = StrokeCap.round
      ..color = Color.lerp(TableColors.dash, TableColors.hot, glow)!;
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 17) {
        canvas.drawPath(
          metric.extractPath(d, math.min(d + 10, metric.length)),
          stroke,
        );
      }
    }
  }

  @override
  bool shouldRepaint(TableSpotPainter old) =>
      old.inset != inset || old.glow != glow;
}

/// The player's empty wooden rack, as the correction screen draws it: a back
/// panel a little wider at the bottom and two shelves with their lips.
/// [glow] 0..1 lights a warm halo around it.
class WoodRackPainter extends CustomPainter {
  const WoodRackPainter({this.glow = 0});

  final double glow;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    canvas.drawOval(
      Rect.fromCenter(
          center: Offset(w / 2, h + 2), width: w * 1.05, height: 22),
      Paint()
        ..color = const Color(0x593B2A14)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    final inset = w * 0.02;
    final back = Path()
      ..moveTo(inset, 4)
      ..lineTo(w - inset, 4)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    if (glow > 0) {
      canvas.drawPath(
        back,
        Paint()
          ..color = const Color(0xFFFFE08A).withValues(alpha: 0.8 * glow)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 8 + 8 * glow),
      );
    }
    canvas.drawPath(
      back,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFA9763F), Color(0xFF8A5A2D)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      back,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0xFF8F5F31),
    );
    canvas.drawRect(
      Rect.fromLTRB(inset, 2, w - inset, 10),
      Paint()..color = const Color(0xF2C9965F),
    );

    // Two shelves, each a shaded groove above its lip; the front lip is
    // the taller one, as on the correction screen.
    final midTop = h * 0.40;
    final midBottom = midTop + math.max(10.0, h * 0.11);
    final frontTop = h * 0.76;
    final groove = Paint()..color = const Color(0x2E3B2A14);
    canvas.drawRRect(
      RRect.fromLTRBR(
          inset + 12, 14, w - inset - 12, midTop, const Radius.circular(4)),
      groove,
    );
    canvas.drawRRect(
      RRect.fromLTRBR(inset + 10, midBottom + 6, w - inset - 8, frontTop,
          const Radius.circular(4)),
      groove,
    );
    _lip(canvas, Rect.fromLTRB(6, midTop, w - 6, midBottom));
    _lip(canvas, Rect.fromLTRB(4, frontTop, w - 4, h - 2));
  }

  void _lip(Canvas canvas, Rect rect) {
    final lip = RRect.fromRectAndRadius(rect, const Radius.circular(10));
    canvas.drawRRect(
      lip.shift(const Offset(0, 2)),
      Paint()
        ..color = const Color(0x4D3B2A14)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    canvas.drawRRect(
      lip,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFFCF9A64),
            Color(0xFFB98552),
            Color(0xFFA8733F),
            Color(0xFF8C5B2E),
          ],
          stops: [0, 0.1, 0.25, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(WoodRackPainter old) => old.glow != glow;
}

/// [points] (a convex polygon, clockwise on screen) with every corner rounded
/// by [radius] using a quadratic curve through the corner.
Path roundedPolygon(List<Offset> points, double radius) {
  final n = points.length;
  final path = Path();
  for (var i = 0; i < n; i++) {
    final prev = points[(i + n - 1) % n];
    final corner = points[i];
    final next = points[(i + 1) % n];
    final before = corner + _toward(corner, prev, radius);
    final after = corner + _toward(corner, next, radius);
    if (i == 0) {
      path.moveTo(before.dx, before.dy);
    } else {
      path.lineTo(before.dx, before.dy);
    }
    path.quadraticBezierTo(corner.dx, corner.dy, after.dx, after.dy);
  }
  return path..close();
}

/// A vector from [from] toward [to], at most [length] long (never past the
/// midpoint, so short edges still round cleanly).
Offset _toward(Offset from, Offset to, double length) {
  final delta = to - from;
  final distance = delta.distance;
  if (distance == 0) return Offset.zero;
  return delta / distance * math.min(length, distance / 2);
}

/// Clips to the photo spot's outline, so hovering the corners of its
/// bounding box does not count as hovering the spot.
class TableSpotClipper extends CustomClipper<Path> {
  const TableSpotClipper(this.inset);

  final double inset;

  @override
  Path getClip(Size size) => TableSpotPainter.outline(size, inset);

  @override
  bool shouldReclip(TableSpotClipper old) => old.inset != inset;
}

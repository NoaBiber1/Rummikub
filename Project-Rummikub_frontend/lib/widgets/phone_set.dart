import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/models.dart';
import 'rummikub_tiles.dart';
import 'tabletop.dart';
import 'tile_widget.dart';

/// Where a set was tapped: on [tile], nearest to the gap in front of
/// [insertAt].
typedef PhoneSetSpot = ({int tile, int insertAt});

/// A set on the phone's table: its tiles, as large as a finger, on a faint
/// tray of their own that keeps them apart from the next set.
///
/// A set too long for [maxWidth] goes on in a second line of the same tray.
/// It is only its tiles, in red when it is not a valid set. The one the player
/// is busy with is larger ([grownTo]), for a finger to hit its tiles, and lies over the
/// table; with a [handle] it can be dragged. While it is [cutting], a dashed
/// line is in every gap. While two sets are [uniting], all of them are green,
/// and the one that joins stands out.
class PhoneSet extends StatelessWidget {
  const PhoneSet({
    super.key,
    required this.tileSet,
    required this.maxWidth,
    required this.onTap,
    required this.onDropped,
    this.open = false,
    this.grownTo,
    this.handle,
    this.dragged,
    this.cutting = false,
    this.uniting = false,
    this.target = false,
    this.selectedIds = const {},
    this.landedId,
    this.isUncertain,
    this.isInConflict,
  });

  final TileSet tileSet;
  final double maxWidth;
  final ValueChanged<PhoneSetSpot> onTap;

  /// Something was dropped on the set, to go in at index.
  final void Function(TileDrag drag, int index) onDropped;

  /// It is marked.
  final bool open;

  /// How wide its tiles are while it is grown.
  final double? grownTo;

  /// Where its handle is, if it has one: over its tiles or under them.
  final VerticalDirection? handle;

  /// The tile of it that is on its way with the pointer, from a copy of it.
  final Tile? dragged;

  /// The player is about to tap where the set is cut: a tap goes to the
  /// nearest gap, so it does not have to hit the line.
  final bool cutting;

  /// The player is about to tap the set that the open one joins.
  final bool uniting;

  /// What is held can be put here.
  final bool target;
  final Set<String> selectedIds;

  /// The tile that was put down last.
  final String? landedId;
  final bool Function(Tile tile)? isUncertain;
  final bool Function(Tile tile)? isInConflict;

  static const _uniteColor = Color(0xFF43A047);

  static const _gap = 2.0;
  static const _cutWidth = 3.0;

  /// From the tray's edge to its tiles, outline included.
  static const _inset = 6.0;

  /// The strip over or under a set's tiles, a finger high: all of it is the
  /// handle.
  static const _labelHeight = 38.0;
  static const _lineGap = 4.0;

  /// Between two trays.
  static const spacing = 8.0;

  /// A tile on a table [maxWidth] wide: 44 px, or a little less on a small
  /// phone, so that a group of three and one of four still lie side by side.
  static double tileWidthFor(double maxWidth) =>
      ((maxWidth - spacing - 4 * _inset - 5 * _gap) / 7).clamp(36.0, 44.0);

  static double _heightOf(double tileWidth) {
    final size = TileView.sizeOf(TileLook.flat);
    return tileWidth * size.height / size.width;
  }

  double get _tileWidth => grownTo ?? tileWidthFor(maxWidth);
  double get _pitch => _tileWidth + _gap;
  double get _tileHeight => _heightOf(_tileWidth);

  /// How large a set of [tiles] is, grown to [grownTo] or not.
  static Size sizeOf(
    int tiles,
    double maxWidth, {
    double? grownTo,
    bool handle = false,
  }) {
    final each = perLine(tiles, maxWidth);
    final width = grownTo ?? tileWidthFor(maxWidth);
    final lines = math.max(1, (tiles / each).ceil());
    // An empty set, and a handle, are at least two tiles wide.
    final wide = tiles == 0 || handle ? math.max(2, each) : each;
    return Size(
      wide * (width + _gap) - _gap + 2 * _inset,
      lines * (_heightOf(width) + _lineGap) -
          _lineGap +
          2 * _inset +
          (handle ? _labelHeight : 0),
    );
  }

  /// Where tile [index] of a set of [tiles] lies, from the corner of the tray.
  static Rect tileRect(
    int index,
    int tiles,
    double maxWidth, {
    double? grownTo,
    VerticalDirection? handle,
  }) {
    final each = perLine(tiles, maxWidth);
    final width = grownTo ?? tileWidthFor(maxWidth);
    final height = _heightOf(width);
    return Offset(
          _inset + index % each * (width + _gap),
          _inset +
              (handle == VerticalDirection.up ? _labelHeight : 0) +
              index ~/ each * (height + _lineGap),
        ) &
        Size(width, height);
  }

  /// How many tiles a line takes, so that all lines are about as long.
  static int perLine(int tiles, double maxWidth) {
    final pitch = tileWidthFor(maxWidth) + _gap;
    final most = math.max(1, (maxWidth - 2 * _inset + _gap) ~/ pitch);
    final lines = math.max(1, (tiles / most).ceil());
    return math.max(1, (tiles / lines).ceil());
  }

  /// The spot at [local], from the corner of the tray. Beside the tiles it is
  /// the nearest one.
  static PhoneSetSpot spotAt(
    Offset local,
    int count,
    double maxWidth, {
    double? grownTo,
    VerticalDirection? handle,
  }) {
    if (count == 0) return (tile: 0, insertAt: 0);
    final each = perLine(count, maxWidth);
    final first = tileRect(0, count, maxWidth, grownTo: grownTo, handle: handle);
    final lines = (count / each).ceil();
    final line = ((local.dy - first.top) / (first.height + _lineGap))
        .floor()
        .clamp(0, lines - 1);
    final x = (local.dx - first.left) / (first.width + _gap);
    final last = math.min(count, (line + 1) * each) - 1;
    final tile = (line * each + x.floor()).clamp(line * each, last);
    final insertAt = (line * each + x.round()).clamp(line * each, last + 1);
    return (tile: tile, insertAt: insertAt);
  }

  @override
  Widget build(BuildContext context) {
    final tiles = tileSet.tiles;
    final each = perLine(tiles.length, maxWidth);
    PhoneSetSpot spot(BuildContext tray, Offset global) {
      final box = tray.findRenderObject()! as RenderBox;
      return spotAt(
        box.globalToLocal(global),
        tiles.length,
        maxWidth,
        grownTo: grownTo,
        handle: handle,
      );
    }

    return Builder(
      builder: (tray) => DragTarget<TileDrag>(
        onWillAcceptWithDetails: (details) =>
            !(details.data.wholeSet && details.data.fromSetId == tileSet.id),
        onAcceptWithDetails: (details) =>
            onDropped(details.data, spot(tray, details.offset).insertAt),
        builder: (context, over, _) {
          final lit = target || over.isNotEmpty;
          final outline = uniting
              ? 3.0
              : lit || open || tileSet.isInvalid
              ? 2.0
              : 1.0;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) => onTap(spot(tray, details.globalPosition)),
            child: Container(
              padding: EdgeInsets.all(_inset - outline),
              decoration: BoxDecoration(
                boxShadow: grownTo != null
                    ? const [
                        BoxShadow(
                          color: Color(0x59000000),
                          blurRadius: 12,
                          offset: Offset(0, 4),
                        ),
                      ]
                    : null,
                color: over.isNotEmpty
                    ? const Color(0x99FFE08A)
                    : uniting
                    ? _uniteColor.withValues(alpha: open ? 0.45 : 0.12)
                    : lit
                    ? const Color(0x4DFFE08A)
                    : grownTo != null
                    ? TableColors.cream
                    : const Color(0x59FFFFFF),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: uniting
                      ? _uniteColor
                      : lit || open
                      ? TableColors.hot
                      : tileSet.isInvalid
                      ? kConflictTileColor
                      : const Color(0x40B09C74),
                  width: outline,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (handle == VerticalDirection.up) _label(),
                  if (tiles.isEmpty)
                    SizedBox(
                      width: 2 * _pitch,
                      height: _tileHeight,
                      child: const Center(
                        child: Text(
                          'Empty',
                          style: TextStyle(color: TableColors.muted),
                        ),
                      ),
                    ),
                  for (var from = 0; from < tiles.length; from += each) ...[
                    if (from > 0) const SizedBox(height: _lineGap),
                    _line(from, math.min(tiles.length, from + each)),
                  ],
                  if (handle == VerticalDirection.down) _label(),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _label() {
    final note = tileSet.isEmpty
        ? 'Empty set'
        : tileSet.isInvalid
        ? 'Not a valid set'
        : null;
    // As wide as the tiles, or as the note in an empty set.
    final wide = math.max(2, perLine(tileSet.tiles.length, maxWidth));
    return SizedBox(
      width: wide * _pitch - _gap,
      height: _labelHeight,
      child: TileDraggable(
        data: TileDrag.set(tileSet),
        look: TileLook.flat,
        tilesAt: Offset(
          0,
          handle == VerticalDirection.up
              ? _labelHeight
              : 2 * _inset -
                    sizeOf(tileSet.tiles.length, maxWidth, grownTo: grownTo).height,
        ),
        dimSource: false,
        child: ColoredBox(
          key: const Key('set_handle'),
          // Takes a finger beside the mark too.
          color: Colors.transparent,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const _Grip(),
              if (note != null) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      note,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: tileSet.isEmpty
                            ? TableColors.muted
                            : kConflictTileColor,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _line(int from, int to) {
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = from; i < to; i++) ...[
          if (i > from) const SizedBox(width: _gap),
          _tile(tileSet.tiles[i]),
        ],
      ],
    );
    if (!cutting) return row;
    // After the last tile of a line too, when the set goes on in the next.
    final last = to < tileSet.tiles.length ? to : to - 1;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        row,
        for (var at = from + 1; at <= last; at++)
          Positioned(
            key: ValueKey('cut-$at'),
            left: (at - from) * _pitch - (_gap + _cutWidth) / 2,
            top: -4,
            bottom: -2,
            width: _cutWidth,
            child: const IgnorePointer(
              child: CustomPaint(painter: _CutPainter()),
            ),
          ),
      ],
    );
  }

  Widget _tile(Tile tile) {
    final view = PhoneTile(
      key: ValueKey('tile-${tile.id}'),
      tile: tile,
      width: _tileWidth,
      look: TileLook.flat,
      data: TileDrag(tile, fromSetId: tileSet.id),
      selected: selectedIds.contains(tile.id),
      highlighted: tile.id == landedId,
      uncertain: isUncertain?.call(tile) ?? false,
      conflict: isInConflict?.call(tile) ?? false,
    );
    return tile.id == dragged?.id ? Opacity(opacity: 0.3, child: view) : view;
  }
}

/// A dashed line from top to bottom: the set can be cut here.
class _CutPainter extends CustomPainter {
  const _CutPainter();

  static const _dash = 6.0;
  static const _space = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = kConflictTileColor;
    for (var y = 0.0; y < size.height; y += _dash + _space) {
      canvas.drawRRect(
        RRect.fromLTRBR(
          0,
          y,
          size.width,
          math.min(y + _dash, size.height),
          Radius.circular(size.width / 2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_CutPainter old) => false;
}

/// A tile [width] wide that can be dragged; taps are left to what it lies in.
class PhoneTile extends StatelessWidget {
  const PhoneTile({
    super.key,
    required this.tile,
    required this.width,
    required this.look,
    required this.data,
    this.selected = false,
    this.highlighted = false,
    this.uncertain = false,
    this.conflict = false,
  });

  final Tile tile;
  final double width;
  final TileLook look;
  final TileDrag data;
  final bool selected;
  final bool highlighted;
  final bool uncertain;
  final bool conflict;

  @override
  Widget build(BuildContext context) {
    final size = TileView.sizeOf(look);
    return SizedBox(
      width: width,
      height: width * size.height / size.width,
      child: FittedBox(
        child: TileDraggable(
          data: data,
          look: look,
          child: TileView(
            tile: tile,
            look: look,
            selected: selected,
            highlighted: highlighted,
            uncertain: uncertain,
            conflict: conflict,
          ),
        ),
      ),
    );
  }
}

/// The mark on an open set's handle: hold it to drag the whole set.
class _Grip extends StatelessWidget {
  const _Grip();

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Hold and drag to move the set',
    child: Container(
      width: 52,
      height: 26,
      decoration: BoxDecoration(
        color: TableColors.cream,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: TableColors.dash),
      ),
      child: const RotatedBox(
        quarterTurns: 1,
        child: Icon(Icons.drag_indicator, size: 20, color: TableColors.brown),
      ),
    ),
  );
}

/// An empty place on the table, for a new set of the marked tile. It lies
/// across the foot of what is seen of the table, so that it is there on a full
/// one too, and moves nothing.
class PhoneNewPlace extends StatelessWidget {
  const PhoneNewPlace({super.key, required this.height, required this.onTap});

  final double height;
  final VoidCallback onTap;

  static double heightFor({required bool upright}) => upright ? 48 : 40;

  /// What it takes of the table's foot.
  static double roomFor({required bool upright}) =>
      heightFor(upright: upright) + (upright ? 12 : 6);

  @override
  Widget build(BuildContext context) => PhoneSettle(
    child: GestureDetector(
      key: const ValueKey('phone-new-place'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: CustomPaint(
        painter: const _PlacePainter(),
        child: SizedBox(
          height: height,
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.add, size: 24, color: TableColors.wood),
              SizedBox(width: 4),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'New set',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: TableColors.wood,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// [child] has just come up, maybe under a finger that is still tapping: it
/// takes no taps for a moment.
class PhoneSettle extends StatelessWidget {
  const PhoneSettle({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: const Duration(milliseconds: 300),
    child: child,
    builder: (context, passed, child) =>
        AbsorbPointer(absorbing: passed < 1, child: child),
  );
}

/// The outline of a tray with nothing on it, in the gold of the sets that the
/// tile can go to.
class _PlacePainter extends CustomPainter {
  const _PlacePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final tray = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(1),
      const Radius.circular(10),
    );
    canvas.drawRRect(tray, Paint()..color = const Color(0xF2FFF3D0));
    final line = Paint()
      ..color = TableColors.hot
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    final path = Path()..addRRect(tray);
    for (final metric in path.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += 11) {
        canvas.drawPath(metric.extractPath(at, at + 7), line);
      }
    }
  }

  @override
  bool shouldRepaint(_PlacePainter old) => false;
}

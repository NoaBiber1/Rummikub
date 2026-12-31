import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import 'rummikub_tiles.dart';
import 'tabletop.dart';
import 'tile_widget.dart';

/// Where a cut at [x] falls in a set of [tileCount] tiles: the index of the
/// first tile right of it. [x] runs from the left edge of the first tile and
/// snaps to the nearest gap between two tiles, or to either end of the set;
/// at an end (0 or [tileCount]) the whole set stays on one side and nothing
/// is cut.
int cutIndexAt(double x, int tileCount) {
  final gap = _TableSetState._gap;
  final pitch = TileView.sizeOf(TileLook.flat).width + gap;
  return ((x + gap / 2) / pitch).round().clamp(0, tileCount);
}

/// Whether a cut before tile [index] leaves tiles on both sides.
bool cutsSet(int index, int tileCount) => index > 0 && index < tileCount;

/// A set lying on the table: its tiles flat, side by side, turned a little the
/// way real sets never lie quite straight.
///
/// Everything is done by dragging, as at a real table; a tap does nothing but
/// show a tile's pencil on a touch screen. Dragged tiles and sets drop in
/// where the pointer is. Under the tiles, in the middle, is Split: pressed,
/// it marks a cut with a dashed line and scissors, and the tiles part there;
/// held, it slides sideways within the set and the cut follows it, snapping
/// to the gaps between tiles; let go, it cuts there (nothing, when the cut is
/// at either end). The strip above the tiles is the set's handle: dragged, it
/// carries the whole set as it lies. The handle's mark and Split show while the
/// pointer is on the set; a touch screen has no pointer, so there they always
/// do. An invalid set says so, outlined in red, with Auto-split under it when
/// it would help.
///
/// Nothing here changes the set's size on hover. If it did, the board would
/// reflow, the set would slide out from under the pointer and back: an endless
/// jump between rows.
class TableSet extends StatefulWidget {
  const TableSet({
    super.key,
    required this.tileSet,
    required this.onDropped,
    this.selectedTileIds = const {},
    this.isUncertain,
    this.isInConflict,
    this.onTileEdited,
    this.onTileDeleted,
    this.onAutoSplit,
    this.onSplit,
    this.onRemoveSet,
  });

  final TileSet tileSet;

  /// Something was dropped on this set, to go in at index. Also called for
  /// the set's own tiles.
  final void Function(TileDrag drag, int index) onDropped;

  /// Tiles that stand out (the one tapped in a photo).
  final Set<String> selectedTileIds;
  final bool Function(Tile tile)? isUncertain;

  /// Tiles there are too many of get a red outline (see [TileView.conflict]).
  final bool Function(Tile tile)? isInConflict;
  final void Function(Tile original, Tile updated)? onTileEdited;
  final ValueChanged<Tile>? onTileDeleted;
  final VoidCallback? onAutoSplit;

  /// Cuts this set before the tile at the given index (never 0 or the
  /// number of tiles). Without it there is no Split button.
  final ValueChanged<int>? onSplit;

  /// Takes this set off the table. Offered only while the set holds no tile.
  final VoidCallback? onRemoveSet;

  /// From a set's top-left corner to its first tile, below the label.
  static const tileOrigin = Offset(
    _TableSetState._pad + _TableSetState._border,
    _TableSetState._labelHeight + _TableSetState._pad + _TableSetState._border,
  );

  /// The size of a set of [tiles] tiles with its Split button (an invalid one
  /// may also have Auto-split under it).
  static Size sizeFor(int tiles) {
    final tile = TileView.sizeOf(TileLook.flat);
    return Size(
      tiles * (tile.width + kTileGap) + 2 * tileOrigin.dx,
      tileOrigin.dy * 2 -
          _TableSetState._labelHeight +
          tile.height +
          _TableSetState._splitHeight,
    );
  }

  /// Where the pointer holds [drag] (see [TileDraggable]'s anchor), from the
  /// top-left corner of a set made of its tiles; so a set put down on the
  /// table lies where its tiles were let go.
  static Offset grabPoint(TileDrag drag) {
    final size = TileView.sizeOf(TileLook.flat);
    // A whole set is held by the strip at its top-left corner.
    if (drag.wholeSet) return drag.grab ?? tileOrigin;
    if (drag.single == null) return tileOrigin + Offset(0, size.height / 2);
    return tileOrigin + Offset(size.width / 2, size.height / 2);
  }

  @override
  State<TableSet> createState() => _TableSetState();
}

class _TableSetState extends State<TableSet> {
  static const _pad = 6.0;
  static const _border = 2.0;
  static const _gap = kTileGap;

  /// The height of the strip that holds Split, under the tiles.
  static const _splitHeight = 26.0;

  /// The height of the set's label above the tiles, and of the strip with
  /// Auto-split under them.
  static const _labelHeight = 26.0;

  /// The size of the empty set's drop box.
  static const _emptySize = Size(108, 54);
  final _rowKey = GlobalKey();

  bool _hovered = false;

  /// A finger touched this set, on a computer that also has a mouse.
  bool _touched = false;

  /// Whether the set's tools are there to be used.
  bool get _toolsShown =>
      _hovered || _touched || _cutPointer != null || isTouchPlatform;

  /// The pointer holding Split down, and how far it has moved sideways since
  /// it was pressed (unclamped, so the button comes back with the pointer).
  int? _cutPointer;
  double _cutDrag = 0;

  /// Tiles from this index on are being dragged away.
  int? _pulledFrom;

  /// Up to ±1.4°, fixed per set so it does not wobble between builds; less for
  /// a long set, whose ends would reach into the next row.
  double get _tilt =>
      (widget.tileSet.id.hashCode % 9 - 4) / 4 * math.min(0.024, 7 / _boxWidth);

  double get _pitch => TileView.sizeOf(TileLook.flat).width + _gap;

  /// From the left edge of the first tile to the right edge of the last.
  double get _tilesWidth => widget.tileSet.tiles.length * _pitch - _gap;

  /// The width of the outlined box around the tiles.
  double get _boxWidth =>
      (widget.tileSet.tiles.isEmpty ? _emptySize.width : _tilesWidth) +
      2 * (_pad + _border);

  /// Where Split is, from the left edge of the first tile: in the middle of
  /// the tiles, or where it is held, kept within the set.
  double get _cutX => (_tilesWidth / 2 + (_cutPointer == null ? 0 : _cutDrag))
      .clamp(0.0, _tilesWidth);

  /// Where the held Split cuts (see [cutIndexAt]); null while it is not held.
  int? get _cut => _cutPointer == null
      ? null
      : cutIndexAt(_cutX, widget.tileSet.tiles.length);

  void _pressSplit(PointerDownEvent event) {
    if (_cutPointer != null || event.buttons != kPrimaryButton) return;
    setState(() {
      _cutPointer = event.pointer;
      _cutDrag = 0;
    });
  }

  void _slideSplit(PointerMoveEvent event) {
    if (event.pointer != _cutPointer) return;
    // Local, so it follows the pointer while the board is scaled down.
    setState(() => _cutDrag += event.localDelta.dx);
  }

  void _releaseSplit(PointerUpEvent event) {
    if (event.pointer != _cutPointer) return;
    final at = _cut!;
    setState(() => _cutPointer = null);
    if (cutsSet(at, widget.tileSet.tiles.length)) widget.onSplit?.call(at);
  }

  void _cancelSplit(PointerCancelEvent event) {
    if (event.pointer == _cutPointer) setState(() => _cutPointer = null);
  }

  /// Where a tile dropped at [pointer] goes: before the first tile whose
  /// center is right of it.
  int _dropIndex(Offset pointer) {
    final count = widget.tileSet.tiles.length;
    final box = _rowKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return count;
    final x = box.globalToLocal(pointer).dx - _pad;
    return (x / _pitch + 0.5).floor().clamp(0, count);
  }

  /// Whether dropping [drag] here changes anything; the set's own tiles only
  /// move within it when a joker gives them an order to keep.
  bool _takes(TileDrag? drag) =>
      drag != null &&
      (drag.fromSetId != widget.tileSet.id ||
          (drag.single != null &&
              widget.tileSet.tiles.any((t) => t.color == 'JOKER')));

  void _pull(int from, bool active) {
    if (mounted) setState(() => _pulledFrom = active ? from : null);
  }

  @override
  Widget build(BuildContext context) {
    final set = widget.tileSet;
    final tiles = set.tiles;
    final error = Theme.of(context).colorScheme.error;

    return MouseRegion(
      opaque: false,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _touched = false;
      }),
      // Its own tiles land here too, so letting one go over its set is not a
      // drop on the bare table. The set itself, held by its label, goes to
      // the table instead: nudged a little, it lies where it was let go.
      child: DragTarget<TileDrag>(
        onWillAcceptWithDetails: (details) => !(details.data.wholeSet &&
            details.data.fromSetId == widget.tileSet.id),
        onAcceptWithDetails: (details) =>
            widget.onDropped(details.data, _dropIndex(details.offset)),
        builder: (context, candidates, _) {
          final hot = candidates.any(_takes);
          return _touchable(Column(
            mainAxisSize: MainAxisSize.min,
            // Tiles start at the left edge, so a set put down lies where its
            // tiles were let go (see [TableSet.grabPoint]).
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _labelStrip(error),
              Transform.rotate(
                angle: _tilt,
                child: Container(
                  key: _rowKey,
                  padding: const EdgeInsets.all(_pad),
                  decoration: BoxDecoration(
                    color: hot ? const Color(0x40FFF3C4) : null,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: hot
                          ? TableColors.hot
                          // An empty set is waiting for tiles, not wrong.
                          : set.isInvalid && tiles.isNotEmpty
                              ? error.withValues(alpha: 0.75)
                              : Colors.transparent,
                      width: _border,
                    ),
                  ),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < tiles.length; i++)
                            Padding(
                              key: ValueKey('tile-${tiles[i].id}'),
                              padding: const EdgeInsets.only(right: _gap),
                              child: _tile(tiles, i),
                            ),
                          if (tiles.isEmpty)
                            const _DashedBox(
                              size: _emptySize,
                              child: Text(
                                'Drop tiles here',
                                style: TextStyle(
                                  color: TableColors.brown,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                        ],
                      ),
                      if (_cut case final cut?) _cutMark(cut, tiles.length),
                    ],
                  ),
                ),
              ),
              if (widget.onSplit != null && tiles.length > 1) _splitStrip(),
              if (widget.onAutoSplit != null ||
                  (set.isEmpty && widget.onRemoveSet != null))
                SizedBox(
                  height: _labelHeight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.onAutoSplit != null)
                        _Chip(
                          icon: Icons.auto_fix_high,
                          label: 'Auto-split',
                          tooltip: 'Split into valid sets',
                          onTap: widget.onAutoSplit!,
                        ),
                      if (set.isEmpty && widget.onRemoveSet != null)
                        _Chip(
                          key: const Key('remove_empty_set'),
                          icon: Icons.delete_outline,
                          label: 'Remove set',
                          tooltip: 'Remove this empty set',
                          onTap: widget.onRemoveSet!,
                        ),
                    ],
                  ),
                ),
            ],
          ));
        },
      ),
    );
  }

  Widget _touchable(Widget child) => Listener(
        onPointerDown: (event) {
          if (event.kind != PointerDeviceKind.mouse && !_touched) {
            setState(() => _touched = true);
          }
        },
        child: child,
      );

  /// A tool of the set, in its place but neither seen nor pressed until the
  /// set shows its tools.
  Widget _tool(Widget child) => IgnorePointer(
        ignoring: !_toolsShown,
        child: Opacity(opacity: _toolsShown ? 1 : 0, child: child),
      );

  Widget _tile(List<Tile> tiles, int i) {
    final tile = tiles[i];
    final edited = widget.onTileEdited;
    final deleted = widget.onTileDeleted;
    final cut = _cut;
    final pulled = _pulledFrom;
    // The tiles part where the held Split cuts.
    return Transform.translate(
      offset: Offset(
        cut == null || !cutsSet(cut, tiles.length) ? 0 : (i < cut ? -3 : 3),
        0,
      ),
      child: Opacity(
        opacity: pulled != null && i >= pulled ? 0.3 : 1,
        child: TileWidget(
          tile: tile,
          look: TileLook.flat,
          dragData: TileDrag(tile, fromSetId: widget.tileSet.id),
          selected: widget.selectedTileIds.contains(tile.id),
          uncertain: widget.isUncertain?.call(tile) ?? false,
          conflict: widget.isInConflict?.call(tile) ?? false,
          onEdit: edited == null ? null : (updated) => edited(tile, updated),
          onDelete: deleted == null ? null : () => deleted(tile),
        ),
      ),
    );
  }

  /// The dashed line and scissors where the held Split cuts: in the gap
  /// before tile [cut], from above the set down to the button. Faded at
  /// either end of the set, where letting go cuts nothing.
  Widget _cutMark(int cut, int count) {
    const width = 20.0;
    const above = 20.0;
    return Positioned(
      key: const Key('cut_line'),
      left: cut * _pitch - _gap / 2 - width / 2,
      top: -(_pad + _border) - above,
      bottom: -(_pad + _border) - 8,
      width: width,
      child: IgnorePointer(
        child: Opacity(
          opacity: cutsSet(cut, count) ? 1 : 0.35,
          child: const Column(
            children: [
              // Blades down, toward the line.
              RotatedBox(
                quarterTurns: 2,
                child: Icon(
                  Icons.content_cut,
                  size: above - 2,
                  color: TableColors.ink,
                ),
              ),
              SizedBox(height: 2),
              Expanded(
                child: CustomPaint(
                  size: Size(2, double.infinity),
                  painter: _DashedLinePainter(color: TableColors.ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The strip under the tiles, as wide as the set, with Split in it: in the
  /// middle, or where it is held. Pressing it takes the pointer at once, so
  /// sliding it never scrolls the board.
  Widget _splitStrip() {
    final held = _cutPointer != null;
    return SizedBox(
      width: _tilesWidth + 2 * (_pad + _border),
      height: _splitHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: _pad + _border + _cutX,
            top: 0,
            bottom: 0,
            child: FractionalTranslation(
              // Centered on the cut.
              translation: const Offset(-0.5, 0),
              child: Center(
                child: _tool(RawGestureDetector(
                  gestures: {
                    EagerGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                            EagerGestureRecognizer>(
                      EagerGestureRecognizer.new,
                      (_) {},
                    ),
                  },
                  child: Listener(
                    onPointerDown: _pressSplit,
                    onPointerMove: _slideSplit,
                    onPointerUp: _releaseSplit,
                    onPointerCancel: _cancelSplit,
                    child: _Chip(
                      key: const Key('split_set'),
                      icon: Icons.content_cut,
                      label: 'Split',
                      tooltip: 'Hold and slide to where the set should be '
                          'cut, then let go',
                      quiet: !_hovered && !held,
                      cursor: held
                          ? SystemMouseCursors.grabbing
                          : SystemMouseCursors.resizeLeftRight,
                    ),
                  ),
                )),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The strip above the tiles: all of it is the handle, so a set is easy to
  /// catch on a scaled-down board. Its mark is centered over the tiles, with a
  /// note when the set is not valid. A note wider than the set starts at its left edge instead, so the tiles
  /// still start there (see [TableSet.tileOrigin]).
  Widget _labelStrip(Color error) {
    final set = widget.tileSet;
    final note = !set.isInvalid
        ? null
        : set.isEmpty
            ? 'Empty set'
            : 'Not a valid set';
    final mark = _Chip(
      key: const Key('set_handle'),
      icon: Icons.drag_indicator,
      label: note,
      tooltip: 'Drag the whole set: onto another set to unite them, onto the '
          'pool to remove it',
      color: set.isInvalid && set.tiles.isNotEmpty ? error : TableColors.brown,
      quiet: !_hovered,
      cursor: SystemMouseCursors.grab,
    );
    return TileDraggable(
      data: TileDrag.set(set),
      look: TileLook.flat,
      tilesAt: TableSet.tileOrigin,
      dimSource: false,
      onActiveChanged: (active) => _pull(0, active),
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: ColoredBox(
          // Takes the pointer beside the label too.
          color: Colors.transparent,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: _boxWidth),
            child: SizedBox(
              height: _labelHeight,
              child: Align(
                widthFactor: 1,
                child: note == null ? _tool(mark) : mark,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A small cream label above or under a set, or only its [icon]. A [quiet] one
/// has no background until the set is hovered; its size stays the same.
class _Chip extends StatelessWidget {
  const _Chip({
    super.key,
    required this.icon,
    this.label,
    required this.tooltip,
    this.color = TableColors.brown,
    this.quiet = false,
    this.cursor = SystemMouseCursors.click,
    this.onTap,
  });

  final IconData icon;
  final String? label;
  final String tooltip;
  final Color color;
  final bool quiet;
  final MouseCursor cursor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final plain = quiet;
    return Tooltip(
      message: tooltip,
      triggerMode: TooltipTriggerMode.manual,
      child: Material(
        color: plain ? Colors.transparent : TableColors.cream,
        shape: StadiumBorder(
          side: BorderSide(
            color: plain ? Colors.transparent : TableColors.fieldBorder,
          ),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          mouseCursor: cursor,
          hoverColor: TableColors.tan,
          onTap: onTap,
          child: Padding(
            padding: label == null
                ? const EdgeInsets.symmetric(horizontal: 10, vertical: 3)
                : const EdgeInsets.fromLTRB(6, 3, 10, 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: color.withValues(alpha: plain ? 0.5 : 1),
                ),
                if (label case final label?) ...[
                  const SizedBox(width: 3),
                  Text(
                    label,
                    style: TextStyle(
                      color: color,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A vertical dashed line down the middle of its box.
class _DashedLinePainter extends CustomPainter {
  const _DashedLinePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = color;
    final x = size.width / 2;
    for (var y = 0.0; y < size.height; y += 8) {
      canvas.drawLine(
        Offset(x, y),
        Offset(x, (y + 4).clamp(0, size.height)),
        stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_DashedLinePainter old) => old.color != color;
}

class _DashedBox extends StatelessWidget {
  const _DashedBox({required this.size, required this.child});

  final Size size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: const _DashedBorderPainter(
        color: TableColors.dash,
        radius: 12,
        fill: Color(0x1AFFFFFF),
      ),
      child: SizedBox.fromSize(size: size, child: Center(child: child)),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter({
    required this.color,
    required this.radius,
    required this.fill,
  });

  final Color color;
  final double radius;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(1),
      Radius.circular(radius),
    );
    canvas.drawRRect(shape, Paint()..color = fill);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = color;
    for (final metric in (Path()..addRRect(shape)).computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 10) {
        canvas.drawPath(metric.extractPath(d, d + 5), stroke);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) =>
      old.color != color || old.radius != radius || old.fill != fill;
}

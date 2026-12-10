import 'package:flutter/material.dart';

import '../models/models.dart';
import 'rummikub_tiles.dart';
import 'tabletop.dart';
import 'tile_widget.dart';

/// Whether a set of [tileCount] tiles can be cut right after the tile at
/// [index]: anywhere but after the last tile, where nothing would move.
bool canSplitAfter(int index, int tileCount) => index < tileCount - 1;

/// A set lying on the table: its tiles flat, side by side, turned a little the
/// way real sets never lie quite straight.
///
/// Everything is done by dragging, as at a real table; a tap does nothing but
/// show a tile's pencil on a touch screen. Dragged tiles and sets drop in
/// where the pointer is. Between two tiles is a seam: the tiles part there
/// when hovered, and a drag from it pulls the right-hand part away (on a
/// touch screen, a long press there). The label under the set is its handle:
/// dragged, it carries the whole set. An invalid set is outlined in red, with
/// Auto-split when it would help.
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
    this.onTileEdited,
    this.onTileDeleted,
    this.onAutoSplit,
    this.onRemoveSet,
  });

  final TileSet tileSet;

  /// Something was dropped on this set, to go in at index. Also called for
  /// the set's own tiles.
  final void Function(TileDrag drag, int index) onDropped;

  /// Tiles that stand out (the one under review).
  final Set<String> selectedTileIds;
  final bool Function(Tile tile)? isUncertain;
  final void Function(Tile original, Tile updated)? onTileEdited;
  final ValueChanged<Tile>? onTileDeleted;
  final VoidCallback? onAutoSplit;

  /// Takes this set off the table. Offered only while the set holds no tile.
  final VoidCallback? onRemoveSet;

  /// From a set's top-left corner to its first tile.
  static const tileOrigin = Offset(
    _TableSetState._pad + _TableSetState._border,
    _TableSetState._pad + _TableSetState._border,
  );

  /// Where the pointer holds [drag] (see [TileDraggable]'s anchor), from the
  /// top-left corner of a set made of its tiles; so a set put down on the
  /// table lies where its tiles were let go.
  static Offset grabPoint(TileDrag drag) {
    final size = TileView.sizeOf(TileLook.flat);
    final pitch = size.width + _TableSetState._gap;
    if (drag.wholeSet) {
      return tileOrigin + Offset(drag.tiles.length * pitch / 2, size.height);
    }
    if (drag.single == null) return tileOrigin + Offset(0, size.height / 2);
    return tileOrigin + Offset(size.width / 2, size.height / 2);
  }

  @override
  State<TableSet> createState() => _TableSetState();
}

class _TableSetState extends State<TableSet> {
  static const _pad = 6.0;
  static const _border = 2.0;
  static const _gap = 3.0;
  static const _seamWidth = 16.0;
  final _rowKey = GlobalKey();

  bool _hovered = false;

  /// The seam under the pointer, as the index of the tile left of it.
  int? _seam;

  /// Tiles from this index on are being dragged away.
  int? _pulledFrom;

  /// About ±1.5°, fixed per set so it does not wobble between builds.
  double get _tilt => (widget.tileSet.id.hashCode % 9 - 4) * 0.0065;

  double get _pitch => TileView.sizeOf(TileLook.flat).width + _gap;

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
      onExit: (_) => setState(() => _hovered = false),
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
          return Column(
            mainAxisSize: MainAxisSize.min,
            // Tiles start at the left edge, so a set put down lies where its
            // tiles were let go (see [TableSet.grabPoint]).
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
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
                              size: Size(108, 54),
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
                      for (var i = 0; canSplitAfter(i, tiles.length); i++)
                        _seamAfter(tiles, i),
                    ],
                  ),
                ),
              ),
              SizedBox(
                height: 34,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _handle(error),
                    if (widget.onAutoSplit != null) ...[
                      const SizedBox(width: 6),
                      _Chip(
                        icon: Icons.auto_fix_high,
                        label: 'Auto-split',
                        tooltip: 'Split into valid sets',
                        onTap: widget.onAutoSplit!,
                      ),
                    ],
                    if (set.isEmpty && widget.onRemoveSet != null) ...[
                      const SizedBox(width: 6),
                      _Chip(
                        key: const Key('remove_empty_set'),
                        icon: Icons.delete_outline,
                        label: 'Remove set',
                        tooltip: 'Remove this empty set',
                        onTap: widget.onRemoveSet!,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _tile(List<Tile> tiles, int i) {
    final tile = tiles[i];
    final edited = widget.onTileEdited;
    final deleted = widget.onTileDeleted;
    final seam = _seam;
    final pulled = _pulledFrom;
    // The tiles part at the hovered seam.
    return Transform.translate(
      offset: Offset(seam == null ? 0 : (i <= seam ? -3 : 3), 0),
      child: Opacity(
        opacity: pulled != null && i >= pulled ? 0.3 : 1,
        child: TileWidget(
          tile: tile,
          look: TileLook.flat,
          dragData: TileDrag(tile, fromSetId: widget.tileSet.id),
          selected: widget.selectedTileIds.contains(tile.id),
          uncertain: widget.isUncertain?.call(tile) ?? false,
          onEdit: edited == null ? null : (updated) => edited(tile, updated),
          onDelete: deleted == null ? null : () => deleted(tile),
        ),
      ),
    );
  }

  /// The seam right of tile [i]: a drag from it pulls the tiles right of it
  /// away. A mouse finds it by hovering the set; on a touch screen it is
  /// always there, and a long press starts the pull.
  Widget _seamAfter(List<Tile> tiles, int i) {
    return Positioned(
      left: (i + 1) * _pitch - (_gap + _seamWidth) / 2,
      top: 0,
      bottom: 0,
      width: _seamWidth,
      child: IgnorePointer(
        ignoring: !_hovered && !isTouchPlatform,
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          onEnter: (_) => setState(() => _seam = i),
          onExit: (_) {
            if (_seam == i) setState(() => _seam = null);
          },
          child: Tooltip(
            message: 'Drag to pull these tiles away',
            // Above, clear of the set's label.
            preferBelow: false,
            verticalOffset: 40,
            // Hover only: on a touch screen a long press starts a drag.
            triggerMode: TooltipTriggerMode.manual,
            child: TileDraggable(
              data: TileDrag.part(
                tiles.sublist(i + 1),
                fromSetId: widget.tileSet.id,
              ),
              look: TileLook.flat,
              anchor: Alignment.centerLeft,
              dimSource: false,
              onActiveChanged: (active) => _pull(i + 1, active),
              // Transparent but hit: the seam itself is what is pressed.
              child: ColoredBox(
                key: Key('set_seam_$i'),
                color: const Color(0x00000000),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _handle(Color error) {
    final set = widget.tileSet;
    final label = set.isInvalid
        ? (set.isEmpty ? 'Empty set' : 'Not a valid set')
        : set.type == 'RUN'
            ? 'Run'
            : 'Group';
    return TileDraggable(
      data: TileDrag.set(set),
      look: TileLook.flat,
      anchor: Alignment.bottomCenter,
      dimSource: false,
      onActiveChanged: (active) => _pull(0, active),
      child: _Chip(
        key: const Key('set_handle'),
        icon: Icons.drag_indicator,
        label: label,
        tooltip: 'Drag the whole set: onto another set to unite them, '
            'onto the stacks to remove it',
        color: set.isInvalid && set.tiles.isNotEmpty ? error : TableColors.brown,
        quiet: !_hovered,
        cursor: SystemMouseCursors.grab,
      ),
    );
  }
}

/// A small cream label under a set. A [quiet] one is only its text until the
/// set is hovered; its size stays the same.
class _Chip extends StatelessWidget {
  const _Chip({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    this.color = TableColors.brown,
    this.quiet = false,
    this.cursor = SystemMouseCursors.click,
    this.onTap,
  });

  final IconData icon;
  final String label;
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
            padding: const EdgeInsets.fromLTRB(6, 4, 10, 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: color.withValues(alpha: plain ? 0.5 : 1),
                ),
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
            ),
          ),
        ),
      ),
    );
  }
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

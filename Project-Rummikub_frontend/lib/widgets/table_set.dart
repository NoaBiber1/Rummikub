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
/// Everything is done with the tiles themselves. Dragged tiles and sets drop
/// in where the pointer is. Between two tiles is a seam: the tiles part there
/// when hovered, a click cuts the set, and a drag pulls the right-hand part
/// away. The label under the set is its handle: dragged, it carries the whole
/// set. An invalid set is outlined in red, with Auto-split when it would help.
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
    this.inHand = false,
    this.isUncertain,
    this.onTileTap,
    this.onTileEdited,
    this.onTileDeleted,
    this.onHandleTap,
    this.onSplitAfter,
    this.onAutoSplit,
    this.onPlaceHere,
    this.onRemove,
  });

  final TileSet tileSet;

  /// Something was dropped on this set, to go in at index. Also called for
  /// the set's own tiles.
  final void Function(TileDrag drag, int index) onDropped;
  final Set<String> selectedTileIds;

  /// The whole set is in hand.
  final bool inHand;
  final bool Function(Tile tile)? isUncertain;
  final ValueChanged<Tile>? onTileTap;
  final void Function(Tile original, Tile updated)? onTileEdited;
  final ValueChanged<Tile>? onTileDeleted;

  /// Takes the whole set in hand.
  final VoidCallback? onHandleTap;

  /// The value is the index of the tile that stays last in this set.
  final ValueChanged<int>? onSplitAfter;
  final VoidCallback? onAutoSplit;

  /// Set while something is in hand: a slot at the end of the set places it.
  final VoidCallback? onPlaceHere;

  /// Takes the set off the table; offered while it is empty.
  final VoidCallback? onRemove;

  @override
  State<TableSet> createState() => _TableSetState();
}

class _TableSetState extends State<TableSet> {
  static const _pad = 6.0;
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
      // drop on the bare table.
      child: DragTarget<TileDrag>(
        onAcceptWithDetails: (details) =>
            widget.onDropped(details.data, _dropIndex(details.offset)),
        builder: (context, candidates, _) {
          final hot = candidates.any(_takes);
          return Column(
            mainAxisSize: MainAxisSize.min,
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
                      width: 2,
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
                          if (widget.onPlaceHere != null)
                            GhostTileSlot(
                              key: const Key('set_move_here'),
                              tooltip: 'Place it here',
                              size: TileView.sizeOf(TileLook.flat),
                              onTap: widget.onPlaceHere!,
                            )
                          else if (tiles.isEmpty)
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
                      if (widget.onSplitAfter != null)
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
                    if (tiles.isEmpty && widget.onRemove != null) ...[
                      const SizedBox(width: 6),
                      _Chip(
                        key: const ValueKey('remove-empty-set'),
                        icon: Icons.delete_outline,
                        label: 'Remove',
                        tooltip: 'Remove this empty set',
                        onTap: widget.onRemove!,
                      ),
                    ],
                    if (widget.onAutoSplit != null) ...[
                      const SizedBox(width: 6),
                      _Chip(
                        icon: Icons.auto_fix_high,
                        label: 'Auto-split',
                        tooltip: 'Split into valid sets',
                        onTap: widget.onAutoSplit!,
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
          onTap:
              widget.onTileTap == null ? null : () => widget.onTileTap!(tile),
          onEdit: edited == null ? null : (updated) => edited(tile, updated),
          onDelete: deleted == null ? null : () => deleted(tile),
        ),
      ),
    );
  }

  /// The seam right of tile [i]. Touch screens cannot hover, so there it works
  /// once the set or one of its tiles is in hand, and shows its scissors.
  Widget _seamAfter(List<Tile> tiles, int i) {
    final held = widget.inHand || widget.selectedTileIds.isNotEmpty;
    final hovered = _seam == i;
    return Positioned(
      left: (i + 1) * _pitch - (_gap + _seamWidth) / 2,
      top: 0,
      bottom: 0,
      width: _seamWidth,
      child: IgnorePointer(
        ignoring: !_hovered && !held,
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          onEnter: (_) => setState(() => _seam = i),
          onExit: (_) {
            if (_seam == i) setState(() => _seam = null);
          },
          child: Tooltip(
            message: 'Click to split here, or pull the rest away',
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
              child: GestureDetector(
                key: Key('set_seam_$i'),
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  setState(() => _seam = null);
                  widget.onSplitAfter!(i);
                },
                child: hovered || held
                    ? _SeamMark(hovered: hovered)
                    : const SizedBox.expand(),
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
        lit: widget.inHand,
        cursor: SystemMouseCursors.grab,
        onTap: widget.onHandleTap,
      ),
    );
  }
}

/// The cut in an open seam: a dashed line with scissors, or just small
/// scissors until it is hovered.
class _SeamMark extends StatelessWidget {
  const _SeamMark({required this.hovered});

  final bool hovered;

  @override
  Widget build(BuildContext context) {
    final size = hovered ? 22.0 : 16.0;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (hovered)
          const Positioned.fill(
            child: CustomPaint(painter: _CutLinePainter()),
          ),
        Positioned(
          left: (_TableSetState._seamWidth - size) / 2,
          bottom: hovered ? 18 : 2,
          width: size,
          height: size,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: TableColors.cream,
              shape: BoxShape.circle,
              border: Border.all(
                color: hovered ? TableColors.hot : TableColors.fieldBorder,
              ),
            ),
            child: Icon(
              Icons.content_cut,
              size: size * 0.6,
              color: TableColors.wood,
            ),
          ),
        ),
      ],
    );
  }
}

class _CutLinePainter extends CustomPainter {
  const _CutLinePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = TableColors.hot;
    final x = size.width / 2;
    for (var y = -4.0; y < size.height + 4; y += 8) {
      canvas.drawLine(Offset(x, y), Offset(x, y + 4), paint);
    }
  }

  @override
  bool shouldRepaint(_CutLinePainter old) => false;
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
    this.lit = false,
    this.cursor = SystemMouseCursors.click,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final Color color;
  final bool quiet;
  final bool lit;
  final MouseCursor cursor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final plain = quiet && !lit;
    return Tooltip(
      message: tooltip,
      triggerMode: TooltipTriggerMode.manual,
      child: Material(
        color: plain
            ? Colors.transparent
            : lit
                ? const Color(0xFFFFF3C4)
                : TableColors.cream,
        shape: StadiumBorder(
          side: BorderSide(
            color: plain
                ? Colors.transparent
                : lit
                    ? TableColors.hot
                    : TableColors.fieldBorder,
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

/// A free spot on the table for a new set: tap it for an empty set (or to
/// put the tile in hand there), or drop a tile on it.
class NewSetSlot extends StatelessWidget {
  const NewSetSlot({
    super.key,
    required this.onTap,
    required this.onTileDropped,
  });

  final VoidCallback onTap;
  final ValueChanged<TileDrag> onTileDropped;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 34),
      child: DragTarget<TileDrag>(
        onAcceptWithDetails: (details) => onTileDropped(details.data),
        builder: (context, candidates, _) => Tooltip(
          message: 'New set',
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: _DashedBox(
              size: const Size(140, 66),
              hot: candidates.isNotEmpty,
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add, size: 18, color: TableColors.brown),
                  SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      'New set',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: TableColors.brown,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A dashed, tile-sized spot that takes the tile in hand when tapped.
class GhostTileSlot extends StatelessWidget {
  const GhostTileSlot({
    super.key,
    required this.tooltip,
    required this.size,
    required this.onTap,
  });

  final String tooltip;
  final Size size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: _DashedBox(
          size: size,
          radius: 6,
          hot: true,
          child: const Icon(Icons.add, color: TableColors.brown),
        ),
      ),
    );
  }
}

class _DashedBox extends StatelessWidget {
  const _DashedBox({
    required this.size,
    required this.child,
    this.radius = 12,
    this.hot = false,
  });

  final Size size;
  final Widget child;
  final double radius;
  final bool hot;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DashedBorderPainter(
        color: hot ? TableColors.hot : TableColors.dash,
        radius: radius,
        fill: hot ? const Color(0x40FFF3C4) : const Color(0x1AFFFFFF),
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

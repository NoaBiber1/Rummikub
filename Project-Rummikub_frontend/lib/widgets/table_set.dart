import 'package:flutter/material.dart';

import '../models/models.dart';
import 'hover_reveal.dart';
import 'rummikub_tiles.dart';
import 'tile_widget.dart';

const _brown = Color(0xFF5B4630);
const _dash = Color(0xFFB09C74);
const _hot = Color(0xFFE0A93B);

/// A set lying on the table: its tiles flat, side by side, turned a little the
/// way real sets never lie quite straight.
///
/// Tiles dragged from the rack, the deck or another set drop in where the
/// pointer is. Hovering the set (or tapping it) shows its tools underneath;
/// an invalid set is outlined in red, with Auto-split when it would help.
class TableSet extends StatefulWidget {
  const TableSet({
    super.key,
    required this.tileSet,
    required this.onTileDropped,
    required this.onDelete,
    this.selectedTileId,
    this.isUncertain,
    this.onTileTap,
    this.onTileEdited,
    this.onTileDeleted,
    this.onSplitAfter,
    this.onAutoSplit,
    this.onUniteWithNext,
    this.onPlaceHere,
  });

  final TileSet tileSet;

  /// A dragged tile landed in this set, to go in at index.
  final void Function(TileDrag drag, int index) onTileDropped;
  final VoidCallback onDelete;
  final String? selectedTileId;
  final bool Function(Tile tile)? isUncertain;
  final ValueChanged<Tile>? onTileTap;
  final void Function(Tile original, Tile updated)? onTileEdited;
  final ValueChanged<Tile>? onTileDeleted;

  /// The value is the index of the tile that stays last in this set.
  final ValueChanged<int>? onSplitAfter;
  final VoidCallback? onAutoSplit;
  final VoidCallback? onUniteWithNext;

  /// Set while a tile is in hand: a slot at the end of the set places it.
  final VoidCallback? onPlaceHere;

  @override
  State<TableSet> createState() => _TableSetState();
}

class _TableSetState extends State<TableSet> {
  static const _pad = 6.0;
  static const _gap = 3.0;
  final _rowKey = GlobalKey();

  /// About ±1.5°, fixed per set so it does not wobble between builds.
  double get _tilt => (widget.tileSet.id.hashCode % 9 - 4) * 0.0065;

  /// Where a tile dropped at [pointer] goes: before the first tile whose
  /// center is right of it.
  int _dropIndex(Offset pointer) {
    final count = widget.tileSet.tiles.length;
    final box = _rowKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return count;
    final x = box.globalToLocal(pointer).dx - _pad;
    final pitch = TileView.sizeOf(TileLook.flat).width + _gap;
    return (x / pitch + 0.5).floor().clamp(0, count);
  }

  @override
  Widget build(BuildContext context) {
    final set = widget.tileSet;
    final tiles = set.tiles;
    final error = Theme.of(context).colorScheme.error;

    return HoverReveal(
      cursor: SystemMouseCursors.basic,
      opaque: false,
      builder: (context, revealed, _) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Transform.rotate(
            angle: _tilt,
            child: DragTarget<TileDrag>(
              onWillAcceptWithDetails: (details) =>
                  details.data.fromSetId != set.id,
              onAcceptWithDetails: (details) => widget.onTileDropped(
                details.data,
                _dropIndex(details.offset),
              ),
              builder: (context, candidates, _) {
                final hot = candidates.isNotEmpty;
                return Container(
                  key: _rowKey,
                  padding: const EdgeInsets.all(_pad),
                  decoration: BoxDecoration(
                    color: hot ? const Color(0x40FFF3C4) : null,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: hot
                          ? _hot
                          : set.isInvalid
                              ? error.withValues(alpha: 0.75)
                              : Colors.transparent,
                      width: 2,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < tiles.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(right: _gap),
                          child: _tile(tiles, i),
                        ),
                      if (widget.onPlaceHere != null)
                        GhostTileSlot(
                          key: const Key('set_move_here'),
                          tooltip: 'Move selected tile here',
                          size: TileView.sizeOf(TileLook.flat),
                          onTap: widget.onPlaceHere!,
                        )
                      else if (tiles.isEmpty)
                        const _DashedBox(
                          size: Size(108, 54),
                          child: Text(
                            'Drop tiles here',
                            style: TextStyle(color: _brown, fontSize: 12),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          SizedBox(
            height: 34,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (set.isInvalid)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Text(
                      tiles.isEmpty ? 'Empty set' : 'Not a valid set',
                      style: TextStyle(
                        color: error,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  )
                else if (revealed)
                  Text(
                    set.type == 'RUN' ? 'Run' : 'Group',
                    style: const TextStyle(color: _brown, fontSize: 12),
                  ),
                if (widget.onAutoSplit != null)
                  TextButton.icon(
                    onPressed: widget.onAutoSplit,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: _brown,
                    ),
                    icon: const Icon(Icons.auto_fix_high, size: 16),
                    label: const Text('Auto-split'),
                  ),
                if (revealed) ...[
                  if (widget.onUniteWithNext != null)
                    _SetAction(
                      key: const Key('set_unite'),
                      tooltip: 'Unite with the next set',
                      icon: Icons.call_merge,
                      onPressed: widget.onUniteWithNext!,
                    ),
                  _SetAction(
                    key: const Key('set_delete'),
                    tooltip: 'Delete set',
                    icon: Icons.delete_outline,
                    onPressed: widget.onDelete,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tile(List<Tile> tiles, int i) {
    final tile = tiles[i];
    final edited = widget.onTileEdited;
    final deleted = widget.onTileDeleted;
    final split = widget.onSplitAfter;
    return TileWidget(
      tile: tile,
      look: TileLook.flat,
      dragData: TileDrag(tile, fromSetId: widget.tileSet.id),
      selected: tile.id == widget.selectedTileId,
      uncertain: widget.isUncertain?.call(tile) ?? false,
      onTap: widget.onTileTap == null ? null : () => widget.onTileTap!(tile),
      onEdit: edited == null ? null : (updated) => edited(tile, updated),
      onDelete: deleted == null ? null : () => deleted(tile),
      onSplit: split == null || !canSplitAfter(i, tiles.length)
          ? null
          : () => split(i),
    );
  }
}

class _SetAction extends StatelessWidget {
  const _SetAction({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      iconSize: 18,
      color: _brown,
      style: IconButton.styleFrom(
        backgroundColor: const Color(0xCCFFFCF5),
        side: const BorderSide(color: Color(0xFFD8C7A3)),
      ),
      icon: Icon(icon),
      onPressed: onPressed,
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
                  Icon(Icons.add, size: 18, color: _brown),
                  SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      'New set',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _brown,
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
          child: const Icon(Icons.add, color: _brown),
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
        color: hot ? _hot : _dash,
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

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../logic/plural.dart';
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
/// Closed, it is only its tiles, in red when it is not a valid set. [open]
/// (it was tapped), it also shows its label, which is the handle to drag it
/// by, and a pair of scissors under every gap, which cut it there.
class PhoneSet extends StatelessWidget {
  const PhoneSet({
    super.key,
    required this.tileSet,
    required this.maxWidth,
    required this.onTap,
    required this.onDropped,
    required this.onSplit,
    this.open = false,
    this.target = false,
    this.selectedIds = const {},
    this.isUncertain,
    this.isInConflict,
  });

  final TileSet tileSet;
  final double maxWidth;
  final ValueChanged<PhoneSetSpot> onTap;

  /// Something was dropped on the set, to go in at index.
  final void Function(TileDrag drag, int index) onDropped;

  /// Cut in front of the tile at index.
  final ValueChanged<int> onSplit;
  final bool open;

  /// What is held can be put here.
  final bool target;
  final Set<String> selectedIds;
  final bool Function(Tile tile)? isUncertain;
  final bool Function(Tile tile)? isInConflict;

  static const _gap = 2.0;

  /// From the tray's edge to its tiles, outline included.
  static const _inset = 6.0;
  static const _labelHeight = 32.0;
  static const _cutHeight = 34.0;
  static const _lineGap = 4.0;

  /// Between two trays.
  static const spacing = 8.0;

  /// A tile on a table [maxWidth] wide: 44 px, or a little less on a small
  /// phone, so that a group of three and one of four still lie side by side.
  static double tileWidthFor(double maxWidth) =>
      ((maxWidth - spacing - 4 * _inset - 5 * _gap) / 7).clamp(36.0, 44.0);

  double get _tileWidth => tileWidthFor(maxWidth);
  double get _pitch => _tileWidth + _gap;

  double get _tileHeight {
    final size = TileView.sizeOf(TileLook.flat);
    return _tileWidth * size.height / size.width;
  }

  /// How many tiles a line takes, so that all lines are about as long.
  static int perLine(int tiles, double maxWidth) {
    final pitch = tileWidthFor(maxWidth) + _gap;
    final most = math.max(1, (maxWidth - 2 * _inset + _gap) ~/ pitch);
    final lines = math.max(1, (tiles / most).ceil());
    return math.max(1, (tiles / lines).ceil());
  }

  double get _lineHeight => _tileHeight + (open ? _cutHeight : 0) + _lineGap;

  /// The spot at [local], from the tray's inner top-left corner.
  PhoneSetSpot _spotAt(Offset local, int each) {
    final count = tileSet.tiles.length;
    if (count == 0) return (tile: 0, insertAt: 0);
    final top = open ? _labelHeight : 0.0;
    final lines = (count / each).ceil();
    final line = ((local.dy - top) / _lineHeight).floor().clamp(0, lines - 1);
    final x = local.dx / _pitch;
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
      return _spotAt(
        box.globalToLocal(global) - const Offset(_inset, _inset),
        each,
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
          final outline = lit || open || tileSet.isInvalid ? 2.0 : 1.0;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) => onTap(spot(tray, details.globalPosition)),
            child: Container(
              padding: EdgeInsets.all(_inset - outline),
              decoration: BoxDecoration(
                color: over.isNotEmpty
                    ? const Color(0x99FFE08A)
                    : lit
                    ? const Color(0x4DFFE08A)
                    : const Color(0x59FFFFFF),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: lit || open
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
                  if (open) _label(),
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
                    if (open) _cuts(from, math.min(tiles.length, from + each)),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _label() {
    final kind = tileSet.isEmpty
        ? 'Empty set'
        : tileSet.isInvalid
        ? 'Not a valid set'
        : tileSet.type == 'RUN'
        ? 'Run'
        : 'Group';
    // As wide as the tiles, or as the note in an empty set.
    final wide = math.max(2, perLine(tileSet.tiles.length, maxWidth));
    return SizedBox(
      width: wide * _pitch - _gap,
      height: _labelHeight,
      child: TileDraggable(
        data: TileDrag.set(tileSet),
        look: TileLook.flat,
        tilesAt: const Offset(0, _labelHeight),
        dimSource: false,
        child: Row(
          key: const Key('set_handle'),
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.drag_indicator,
              size: 20,
              color: TableColors.muted,
            ),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  _labelOf(kind),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: tileSet.isInvalid && !tileSet.isEmpty
                        ? kConflictTileColor
                        : TableColors.muted,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// "Run · 5 tiles"; the count only where the set is wide enough for it.
  String _labelOf(String kind) => tileSet.tiles.length < 4
      ? kind
      : '$kind · ${countOf(tileSet.tiles.length, 'tile')}';

  Widget _line(int from, int to) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = from; i < to; i++) ...[
        if (i > from) const SizedBox(width: _gap),
        _tile(tileSet.tiles[i]),
      ],
    ],
  );

  Widget _tile(Tile tile) => PhoneTile(
    key: ValueKey('tile-${tile.id}'),
    tile: tile,
    width: _tileWidth,
    look: TileLook.flat,
    data: TileDrag(tile, fromSetId: tileSet.id),
    selected: selectedIds.contains(tile.id),
    uncertain: isUncertain?.call(tile) ?? false,
    conflict: isInConflict?.call(tile) ?? false,
  );

  /// Scissors under every gap of the line, and under its end when the set
  /// goes on in the next one.
  Widget _cuts(int from, int to) {
    final width = (to - from) * _pitch - _gap;
    final last = to < tileSet.tiles.length ? to : to - 1;
    return SizedBox(
      width: width,
      height: _cutHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var at = from + 1; at <= last; at++)
            Positioned(
              left: math.min(
                (at - from) * _pitch - _gap / 2 - _pitch / 2,
                width - _pitch / 2,
              ),
              width: at == to ? _pitch / 2 : _pitch,
              top: 0,
              bottom: 0,
              child: Tooltip(
                message: 'Split here',
                child: GestureDetector(
                  key: ValueKey('cut-$at'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSplit(at),
                  child: const Center(
                    child: Icon(
                      Icons.content_cut,
                      size: 18,
                      color: TableColors.wood,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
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
    this.uncertain = false,
    this.conflict = false,
  });

  final Tile tile;
  final double width;
  final TileLook look;
  final TileDrag data;
  final bool selected;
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
            uncertain: uncertain,
            conflict: conflict,
          ),
        ),
      ),
    );
  }
}

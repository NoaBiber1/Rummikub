import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../logic/plural.dart';
import '../models/models.dart';
import '../models/tile_sorting.dart';
import 'rummikub_tiles.dart';
import 'tile_widget.dart';

/// Letters on the rack's wood.
const kRackInk = Color(0xFFF6E3C8);

/// The player's wooden rack: two shelves of upright tiles like the real one,
/// each tile on the shelf it was on in the rack photo ([Tile.rackRow]), in
/// photo order. Tiles dragged from the table or the deck can be dropped on
/// it; they go to the end. The front lip has the tile count, a sort button
/// and Clear. A rack too long for the window is drawn a little smaller, in the
/// same height, so the table above it stays as it is. Past [_leastScale] the
/// tiles stand on three lower shelves, still in that height (see
/// [_threeShelves]); a rack too full even for that scrolls sideways. As soon as
/// the tiles fit on two shelves again they go back to two, about even ones (see
/// [onTwoShelves]).
class RackWidget extends StatelessWidget {
  const RackWidget({
    super.key,
    required this.tiles,
    this.selectedTileId,
    this.onTileEdited,
    this.onTileDeleted,
    this.onClear,
    this.onSort,
    this.sortByValueNext = false,
    this.onTileDropped,
    this.onTwoShelves,
    this.isUncertain,
    this.isInConflict,
  });

  final List<Tile> tiles;

  /// The tile that stands out (the one tapped in a photo).
  final String? selectedTileId;
  final void Function(Tile original, Tile updated)? onTileEdited;
  final ValueChanged<Tile>? onTileDeleted;

  /// Shows a clear button that empties the rack (the rack itself stays).
  final VoidCallback? onClear;

  /// Shows a sort button that orders the rack.
  final VoidCallback? onSort;

  /// What the sort button does next: by value (groups side by side) when
  /// true, else by color (runs side by side). It says so in its tooltip.
  final bool sortByValueNext;

  /// Makes rack tiles draggable and the rack a drop target.
  final ValueChanged<TileDrag>? onTileDropped;

  /// The tiles stand on two shelves other than their own ([Tile.rackRow]): the
  /// first [int] of them on the top one. Tiles taken off three shelves leave
  /// their own two uneven, so those are given up. Called after the frame, for
  /// the owner to keep them so.
  final ValueChanged<int>? onTwoShelves;

  /// Tiles recognition was unsure of get an outline (see [TileView.uncertain]).
  final bool Function(Tile tile)? isUncertain;

  /// Tiles there are too many of get a red outline (see [TileView.conflict]).
  final bool Function(Tile tile)? isInConflict;

  static const _side = 26.0;
  static const _gap = 3.0;
  static const _midLip = 16.0;
  static const _frontLip = 36.0;
  static const _top = 10.0;
  static const _between = 4.0;
  static const _bottom = 8.0;
  static const _leastScale = 0.7;

  /// The smallest tiles on three shelves: about what the smallest on the table
  /// are (see `tableScale`).
  static const _leastOfThree = 0.5;

  /// The rack's height, whatever it holds.
  static double get height =>
      _top +
      2 * (TileView.sizeOf(TileLook.upright).height - TileView.uprightFoot) +
      _midLip +
      _between +
      _frontLip +
      _bottom;

  static double get _pitch => TileView.sizeOf(TileLook.upright).width + _gap;

  /// The rack's own width with [longest] tiles on its longer shelf, and room
  /// for one more.
  static double _widthFor(int longest) =>
      math.max(kRackRowCapacity, longest + 1) * _pitch + 2 * _side;

  /// Whether there are more tiles than a real rack takes, in a window where a
  /// real one fits: only then may they leave the shelves they are on.
  bool _overfull(double maxWidth) =>
      tiles.length > 2 * kRackRowCapacity &&
      maxWidth >= _widthFor(0) * _leastScale;

  /// How many tiles stand on each of three shelves, and how large they are
  /// drawn, for a rack too long for two in [maxWidth]; null when three do not
  /// hold it either, for no more tiles than a real rack takes (they stand as in
  /// the photo), and where even a real rack scrolls (a phone).
  ///
  /// The shelves fill up one after the other, so a tile dropped on the rack
  /// goes to the end and moves no other. They grow four places at a time, so
  /// they are about even and are seldom filled anew.
  ({int places, double scale})? _threeShelves(double maxWidth) {
    if (!_overfull(maxWidth)) return null;
    // All of it gets smaller but the front lip, whose buttons do not have to.
    final tall = (height - _bottom - _frontLip) /
        (_top +
            3 * (TileView.sizeOf(TileLook.upright).height -
                TileView.uprightFoot) +
            2 * (_midLip + _between));
    // One place more, for the next tile.
    final needed = (tiles.length + 1 + 2) ~/ 3;
    for (final places in [(needed + 3) ~/ 4 * 4, needed]) {
      final wide = (maxWidth - 2 * _side) / (places * _pitch);
      if (wide >= _leastOfThree) {
        return (places: places, scale: math.min(tall, wide));
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          var shelves = splitRackRows(tiles);
          var width =
              _widthFor(math.max(shelves[0].length, shelves[1].length));
          final half = (tiles.length + 1) ~/ 2;
          if (constraints.maxWidth < width * _leastScale &&
              constraints.maxWidth >= _widthFor(half) * _leastScale &&
              _overfull(constraints.maxWidth)) {
            shelves = [tiles.take(half).toList(), tiles.skip(half).toList()];
            width = _widthFor(half);
            if (onTwoShelves case final moved?) {
              SchedulerBinding.instance
                  .addPostFrameCallback((_) => moved(half));
            }
          }
          final scale = constraints.maxWidth / width;
          if (scale < 1 && scale >= _leastScale) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, _bottom),
              child: FittedBox(
                alignment: Alignment.bottomCenter,
                child: _box(shelves, width),
              ),
            );
          }
          if (scale < 1) {
            if (_threeShelves(constraints.maxWidth) case final three?) {
              return Padding(
                padding: const EdgeInsets.only(bottom: _bottom),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: _box(
                    [
                      for (var i = 0; i < 3; i++)
                        tiles.skip(i * three.places).take(three.places).toList(),
                    ],
                    three.places * _pitch * three.scale + 2 * _side,
                    scale: three.scale,
                  ),
                ),
              );
            }
          }
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: _bottom),
                  child: _box(shelves, width),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// The rack itself, [width] wide, with its [shelves] top first. [scale] is
  /// for the tiles and what is between them.
  Widget _box(List<List<Tile>> shelves, double width, {double scale = 1}) {
    final dropped = onTileDropped;

    Widget rack(bool glow) => CustomPaint(
          key: const Key('rack_tiles'),
          painter: WoodRackPainter(glow: glow),
          child: SizedBox(
            width: width,
            child: Padding(
              padding: EdgeInsets.only(top: _top * scale),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, shelf) in shelves.indexed) ...[
                    if (i > 0) SizedBox(height: _between * scale),
                    _shelf(i, shelf,
                        front: i == shelves.length - 1, scale: scale),
                  ],
                ],
              ),
            ),
          ),
        );

    if (dropped == null) return rack(false);
    return DragTarget<TileDrag>(
      onWillAcceptWithDetails: (details) => !details.data.fromRack,
      onAcceptWithDetails: (details) => dropped(details.data),
      builder: (context, candidates, _) => rack(candidates.isNotEmpty),
    );
  }

  /// One shelf: the tiles stand on it and its lip hides their feet. The front
  /// shelf's lip carries the tile count and the clear button.
  Widget _shelf(
    int row,
    List<Tile> shelfTiles, {
    required bool front,
    required double scale,
  }) {
    final lip = front ? _frontLip : _midLip * scale;
    final size = TileView.sizeOf(TileLook.upright);
    return SizedBox(
      key: Key('rack_row_$row'),
      height: (size.height - TileView.uprightFoot) * scale + lip,
      child: Stack(
        children: [
          Positioned(
            left: _side,
            top: 0,
            child: _scaled(scale, Row(
              children: [
                for (final tile in shelfTiles)
                  Padding(
                    key: ValueKey('tile-${tile.id}'),
                    padding: const EdgeInsets.only(right: _gap),
                    child: TileWidget(
                      tile: tile,
                      look: TileLook.upright,
                      dragData: onTileDropped == null ? null : TileDrag(tile),
                      selected: tile.id == selectedTileId,
                      uncertain: isUncertain?.call(tile) ?? false,
                      conflict: isInConflict?.call(tile) ?? false,
                      onEdit: onTileEdited == null
                          ? null
                          : (updated) => onTileEdited!(tile, updated),
                      onDelete: onTileDeleted == null
                          ? null
                          : () => onTileDeleted!(tile),
                    ),
                  ),
              ],
            )),
          ),
          Positioned(
            left: 4,
            right: 4,
            bottom: 0,
            height: lip,
            child:
                front ? _frontLipContent() : const IgnorePointer(child: WoodLip()),
          ),
        ],
      ),
    );
  }

  /// A shelf's [tiles] at [scale]; at 1 as they are.
  Widget _scaled(double scale, Widget tiles) => scale == 1
      ? tiles
      : SizedBox(
          height: TileView.sizeOf(TileLook.upright).height * scale,
          child: FittedBox(
            fit: BoxFit.fitHeight,
            alignment: Alignment.topLeft,
            child: tiles,
          ),
        );

  Widget _frontLipContent() {
    return WoodLip(
      child: Row(
        children: [
          const SizedBox(width: 18),
          const Text(
            'Rack',
            style: TextStyle(
              color: kRackInk,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(width: 10),
          Text(
            countOf(tiles.length, 'tile'),
            style: TextStyle(color: kRackInk.withValues(alpha: 0.85)),
          ),
          const Spacer(),
          if (onSort != null)
            Tooltip(
              message: sortByValueNext
                  ? 'Sort by number: groups side by side'
                  : 'Sort by color: runs side by side',
              child: TextButton.icon(
                key: const Key('rack_sort'),
                style: TextButton.styleFrom(
                  foregroundColor: kRackInk,
                  disabledForegroundColor: kRackInk.withValues(alpha: 0.35),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                icon: const Icon(Icons.sort, size: 18),
                label: const Text(
                  'Sort',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                onPressed: tiles.length < 2 ? null : onSort,
              ),
            ),
          if (onClear != null)
            IconButton(
              key: const Key('rack_clear'),
              tooltip: 'Clear rack',
              visualDensity: VisualDensity.compact,
              iconSize: 20,
              color: kRackInk,
              disabledColor: kRackInk.withValues(alpha: 0.35),
              icon: const Icon(Icons.delete_sweep),
              onPressed: tiles.isEmpty ? null : onClear,
            ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }
}

/// The wooden ledge in front of a shelf.
class WoodLip extends StatelessWidget {
  const WoodLip({super.key, this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFFCF9A64),
            Color(0xFFB98552),
            Color(0xFFA8733F),
            Color(0xFF8C5B2E),
          ],
          stops: [0, 0.1, 0.25, 1],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x4D3B2A14),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: child,
    );
  }
}

/// The rack's back panel, a little wider at the bottom, with its shadow on
/// the table. [glow] lights it while a tile is dragged over it.
class WoodRackPainter extends CustomPainter {
  const WoodRackPainter({this.glow = false});

  final bool glow;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    canvas.drawOval(
      Rect.fromCenter(
          center: Offset(w / 2, h + 4), width: w * 1.05, height: 26),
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
    if (glow) {
      canvas.drawPath(
        back,
        Paint()
          ..color = const Color(0xCCFFE08A)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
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
  }

  @override
  bool shouldRepaint(WoodRackPainter old) => old.glow != glow;
}

import 'dart:math' as math;

import 'package:flutter/material.dart';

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
/// same height, so the table above it stays as it is; past [_leastScale] it
/// scrolls sideways.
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
    this.isUncertain,
    this.isInConflict,
  });

  final List<Tile> tiles;

  /// The tile that stands out (the one under review).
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

  /// The rack's height, whatever it holds.
  static double get height =>
      _top +
      2 * (TileView.sizeOf(TileLook.upright).height - TileView.uprightFoot) +
      _midLip +
      _between +
      _frontLip +
      _bottom;

  @override
  Widget build(BuildContext context) {
    final shelves = splitRackRows(tiles);
    final pitch = TileView.sizeOf(TileLook.upright).width + _gap;
    final longest = math.max(shelves[0].length, shelves[1].length) + 1;
    final width = math.max(kRackRowCapacity, longest) * pitch + 2 * _side;
    final dropped = onTileDropped;

    Widget rack(bool glow) => CustomPaint(
          key: const Key('rack_tiles'),
          painter: WoodRackPainter(glow: glow),
          child: SizedBox(
            width: width,
            child: Padding(
              padding: const EdgeInsets.only(top: _top),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _shelf(0, shelves[0]),
                  const SizedBox(height: _between),
                  _shelf(1, shelves[1]),
                ],
              ),
            ),
          ),
        );

    final box = dropped == null
        ? rack(false)
        : DragTarget<TileDrag>(
            onWillAcceptWithDetails: (details) => !details.data.fromRack,
            onAcceptWithDetails: (details) => dropped(details.data),
            builder: (context, candidates, _) => rack(candidates.isNotEmpty),
          );

    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = constraints.maxWidth / width;
          if (scale < 1 && scale >= _leastScale) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, _bottom),
              child: FittedBox(
                alignment: Alignment.bottomCenter,
                child: box,
              ),
            );
          }
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: _bottom),
                  child: box,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// One shelf: the tiles stand on it and its lip hides their feet. The front
  /// shelf's lip carries the tile count and the clear button.
  Widget _shelf(int row, List<Tile> shelfTiles) {
    final front = row == 1;
    final lip = front ? _frontLip : _midLip;
    final size = TileView.sizeOf(TileLook.upright);
    return SizedBox(
      key: Key('rack_row_$row'),
      height: size.height - TileView.uprightFoot + lip,
      child: Stack(
        children: [
          Positioned(
            left: _side,
            top: 0,
            child: Row(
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
            ),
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

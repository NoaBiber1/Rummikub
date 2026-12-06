import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../logic/plural.dart';
import '../models/models.dart';
import '../models/tile_sorting.dart';
import 'rummikub_tiles.dart';
import 'table_set.dart';
import 'tile_widget.dart';

const _cream = Color(0xFFF6E3C8);

/// The player's wooden rack: two shelves of upright tiles like the real one,
/// each tile on the shelf it was on in the rack photo ([Tile.rackRow]), in
/// photo order. Tiles dragged from the table or the deck can be dropped on
/// it; they go to the end. A long rack scrolls sideways.
class RackWidget extends StatelessWidget {
  const RackWidget({
    super.key,
    required this.tiles,
    this.selectedTileId,
    this.onTileTap,
    this.onTileEdited,
    this.onTileDeleted,
    this.onClear,
    this.onSort,
    this.onPlaceHere,
    this.onTileDropped,
    this.isUncertain,
  });

  final List<Tile> tiles;
  final String? selectedTileId;
  final ValueChanged<Tile>? onTileTap;
  final void Function(Tile original, Tile updated)? onTileEdited;
  final ValueChanged<Tile>? onTileDeleted;

  /// Shows a clear button that empties the rack (the rack itself stays).
  final VoidCallback? onClear;

  /// Shows a button that orders the rack by color and number.
  final VoidCallback? onSort;

  /// Set while a tile is in hand: a slot after the last tile of the shelf the
  /// next tile lands on places it.
  final VoidCallback? onPlaceHere;

  /// Makes rack tiles draggable and the rack a drop target.
  final ValueChanged<TileDrag>? onTileDropped;

  /// Tiles recognition was unsure of get an outline (see [TileView.uncertain]).
  final bool Function(Tile tile)? isUncertain;

  static const _side = 26.0;
  static const _gap = 3.0;
  static const _midLip = 16.0;
  static const _frontLip = 36.0;

  @override
  Widget build(BuildContext context) {
    final shelves = splitRackRows(tiles);
    final slotShelf = shelves[0].length < kRackRowCapacity ? 0 : 1;
    final pitch = TileView.sizeOf(TileLook.upright).width + _gap;
    final longest = math.max(shelves[0].length, shelves[1].length) + 1;
    final width = math.max(kRackRowCapacity, longest) * pitch + 2 * _side;
    final dropped = onTileDropped;

    Widget rack(bool glow) => CustomPaint(
          key: const Key('rack_tiles'),
          painter: _WoodRackPainter(glow: glow),
          child: SizedBox(
            width: width,
            child: Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _shelf(0, shelves[0], showSlot: slotShelf == 0),
                  const SizedBox(height: 4),
                  _shelf(1, shelves[1], showSlot: slotShelf == 1),
                ],
              ),
            ),
          ),
        );

    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: constraints.maxWidth),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: dropped == null
                  ? rack(false)
                  : DragTarget<TileDrag>(
                      onWillAcceptWithDetails: (details) =>
                          !details.data.fromRack,
                      onAcceptWithDetails: (details) => dropped(details.data),
                      builder: (context, candidates, _) =>
                          rack(candidates.isNotEmpty),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  /// One shelf: the tiles stand on it and its lip hides their feet. The front
  /// shelf's lip carries the tile count and the clear button.
  Widget _shelf(int row, List<Tile> shelfTiles, {required bool showSlot}) {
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
                      onTap: onTileTap == null ? null : () => onTileTap!(tile),
                      onEdit: onTileEdited == null
                          ? null
                          : (updated) => onTileEdited!(tile, updated),
                      onDelete: onTileDeleted == null
                          ? null
                          : () => onTileDeleted!(tile),
                    ),
                  ),
                if (showSlot && onPlaceHere != null)
                  GhostTileSlot(
                    key: const Key('rack_move_here'),
                    tooltip: 'Place it on the rack',
                    size: size,
                    onTap: onPlaceHere!,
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
                front ? _frontLipContent() : const IgnorePointer(child: _Lip()),
          ),
        ],
      ),
    );
  }

  Widget _frontLipContent() {
    return _Lip(
      child: Row(
        children: [
          const SizedBox(width: 18),
          const Text(
            'Rack',
            style: TextStyle(
              color: _cream,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(width: 10),
          Text(
            countOf(tiles.length, 'tile'),
            style: TextStyle(color: _cream.withValues(alpha: 0.85)),
          ),
          const Spacer(),
          if (onSort != null)
            IconButton(
              key: const Key('rack_sort'),
              tooltip: 'Sort by color and number',
              visualDensity: VisualDensity.compact,
              iconSize: 20,
              color: _cream,
              disabledColor: _cream.withValues(alpha: 0.35),
              icon: const Icon(Icons.sort),
              onPressed: tiles.length < 2 ? null : onSort,
            ),
          if (onClear != null)
            IconButton(
              key: const Key('rack_clear'),
              tooltip: 'Clear rack',
              visualDensity: VisualDensity.compact,
              iconSize: 20,
              color: _cream,
              disabledColor: _cream.withValues(alpha: 0.35),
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
class _Lip extends StatelessWidget {
  const _Lip({this.child});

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
class _WoodRackPainter extends CustomPainter {
  const _WoodRackPainter({this.glow = false});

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
  bool shouldRepaint(_WoodRackPainter old) => old.glow != glow;
}

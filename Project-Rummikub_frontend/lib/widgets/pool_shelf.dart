import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/models.dart';
import 'rack_widget.dart';
import 'rummikub_tiles.dart';
import 'tile_deck.dart';
import 'tile_widget.dart';

const _colors = ['RED', 'BLUE', 'BLACK', 'YELLOW', 'JOKER'];

// A Rummikub set has two copies of each tile, and two jokers.
const _copies = 2;

/// The pool, opened: a low wooden shelf like the player's rack, with the tiles
/// of one [color] standing on it. Drag one out to add it, drop a tile or a set
/// on it to remove it. A second copy peeks out behind the first; a tile whose
/// copies are all in play leaves its place empty.
///
/// Where there is [inlineWidth] for it, it is one shelf of [inlineHeight] that
/// stands on the horizon in place of the pool's stacks; on a narrower screen
/// it has two shelves.
class PoolShelf extends StatelessWidget {
  const PoolShelf({
    super.key,
    required this.color,
    required this.onColor,
    required this.inPlay,
    required this.onClose,
    required this.onTileReturned,
    this.offerRemoval = false,
  });

  final String color;
  final ValueChanged<String> onColor;

  /// Copies of each (color, value) on the board and the rack.
  final Map<(String, int), int> inPlay;
  final VoidCallback onClose;
  final ValueChanged<TileDrag> onTileReturned;

  /// Something that lies in play is being dragged.
  final bool offerRemoval;

  static const _side = 16.0;
  static const _dot = 30.0;
  static const _dots = 5 * (_dot + 8);
  static const _close = 40.0;
  static const _gap = 3.0;
  static const _lip = 15.0;
  static const _inlineScale = 0.84;

  static const inlineHeight = 84.0;
  static double get inlineWidth =>
      2 * _side + _dots + 12 + 13 * _pitch * _inlineScale + _close;

  static double get _pitch => TileView.sizeOf(TileLook.upright).width + _gap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final inline = constraints.maxWidth >= inlineWidth;
        return DragTarget<TileDrag>(
          key: const Key('deck_tray'),
          onWillAcceptWithDetails: (details) => !details.data.fromDeck,
          onAcceptWithDetails: (details) => onTileReturned(details.data),
          builder: (context, candidates, _) => CustomPaint(
            painter: WoodRackPainter(glow: candidates.isNotEmpty),
            child: Stack(
              children: [
                Opacity(
                  opacity: offerRemoval ? 0.35 : 1,
                  child: inline ? _oneShelf() : _twoShelves(constraints),
                ),
                if (offerRemoval)
                  Positioned.fill(
                    child: Center(
                      child: DeckPill(
                        icon: Icons.delete_outline,
                        label: candidates.isNotEmpty
                            ? 'Let go to remove'
                            : 'Drop here to remove',
                        danger: candidates.isNotEmpty,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _oneShelf() => SizedBox(
        width: inlineWidth,
        height: inlineHeight,
        child: Stack(
          children: [
            Positioned(
              left: _side,
              top: 12,
              bottom: _lip + 2,
              child: _colorDots(),
            ),
            Positioned(
              left: _side + _dots + 12,
              top: 14,
              child: _tiles(1, 13, _inlineScale),
            ),
            Positioned(
              right: 10,
              top: 12,
              bottom: _lip + 2,
              child: Center(child: _closeButton()),
            ),
            const Positioned(
              left: 4,
              right: 4,
              bottom: 0,
              height: _lip,
              child: IgnorePointer(child: WoodLip()),
            ),
          ],
        ),
      );

  Widget _twoShelves(BoxConstraints constraints) {
    final width = math.min(constraints.maxWidth, 7 * _pitch + 2 * _side + 8);
    final scale = (width - 2 * _side - 8) / (7 * _pitch);
    final size = TileView.sizeOf(TileLook.upright) * scale;
    Widget shelf(int from, int to) => SizedBox(
          height: size.height - TileView.uprightFoot * scale + _lip + 4,
          child: Stack(
            children: [
              Positioned(
                left: _side,
                top: 4,
                child: _tiles(from, to, scale),
              ),
              const Positioned(
                left: 4,
                right: 4,
                bottom: 0,
                height: _lip,
                child: IgnorePointer(child: WoodLip()),
              ),
            ],
          ),
        );
    return SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(_side, 14, 10, 4),
            child: Row(
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: _colorDots(),
                  ),
                ),
                _closeButton(),
              ],
            ),
          ),
          shelf(1, 7),
          const SizedBox(height: 4),
          shelf(8, 13),
        ],
      ),
    );
  }

  Widget _closeButton() => SizedBox.square(
        dimension: _close,
        child: IconButton(
          key: const Key('deck_close'),
          tooltip: 'Close',
          padding: EdgeInsets.zero,
          icon: const Icon(Icons.close, color: kRackInk, size: 22),
          onPressed: onClose,
        ),
      );

  Widget _colorDots() => Row(
        mainAxisSize: MainAxisSize.min,
        children: [for (final c in _colors) _colorDot(c, c == color)],
      );

  Widget _colorDot(String c, bool on) {
    final name = c == 'JOKER' ? 'Joker' : c[0] + c.substring(1).toLowerCase();
    return Tooltip(
      message: name,
      child: Semantics(
        button: true,
        selected: on,
        label: name,
        child: GestureDetector(
          key: Key('deck_color_$c'),
          behavior: HitTestBehavior.opaque,
          onTap: () => onColor(c),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
              child: Container(
                width: _dot,
                height: _dot,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.white, Color(0xFFECEAE3)],
                  ),
                  border: Border.all(
                    color:
                        on ? const Color(0xFFFFD27A) : const Color(0xFF7A4E26),
                    width: on ? 3 : 1,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x4D2B1D0B),
                      blurRadius: 3,
                      offset: Offset(1, 2),
                    ),
                  ],
                ),
                child: c == 'JOKER'
                    ? Icon(
                        Icons.sentiment_satisfied_alt,
                        size: 19,
                        color: inkForTile(c),
                      )
                    : DecoratedBox(
                        decoration: BoxDecoration(
                          color: inkForTile(c),
                          shape: BoxShape.circle,
                        ),
                        child: const SizedBox.square(dimension: 13),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The tiles [from] to [to] of [color]; the joker stands alone.
  Widget _tiles(int from, int to, double scale) => Row(
        children: [
          if (color == 'JOKER')
            if (from == 1) _tile(0, scale) else const SizedBox()
          else
            for (var value = from; value <= to; value++) _tile(value, scale),
        ],
      );

  Widget _tile(int value, double scale) {
    final left = _copies - (inPlay[(color, value)] ?? 0);
    // A fixed id: the tile is a template, every drop makes a fresh one.
    final tile = Tile(id: 'deck-$color-$value', color: color, value: value);
    final size = TileView.sizeOf(TileLook.upright);
    return Padding(
      padding: EdgeInsets.only(right: _gap * scale),
      child: Tooltip(
        // Hover only: on a touch screen a long press is the start of a drag.
        triggerMode: TooltipTriggerMode.manual,
        message: left <= 0
            ? 'Both copies are already in play'
            : '$left of $_copies copies left',
        child: SizedBox.fromSize(
          size: size * scale,
          child: FittedBox(
            clipBehavior: Clip.none,
            child: TileDraggable(
              key: Key('deck_tile_${color}_$value'),
              data: TileDrag(tile, fromDeck: true),
              look: TileLook.flat,
              immediate: true,
              child: left <= 0
                  ? _EmptyPlace(tile)
                  : Stack(
                      clipBehavior: Clip.none,
                      children: [
                        if (left > 1)
                          Positioned(
                            left: 3,
                            top: -4,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: const Color(0xFFDAD6CA),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: SizedBox.fromSize(size: size),
                            ),
                          ),
                        MouseRegion(
                          cursor: SystemMouseCursors.grab,
                          child: TileView(tile: tile, look: TileLook.upright),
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

/// Where a tile stood whose copies are all in play.
class _EmptyPlace extends StatelessWidget {
  const _EmptyPlace(this.tile);

  final Tile tile;

  @override
  Widget build(BuildContext context) {
    final ink = kRackInk.withValues(alpha: 0.5);
    return Container(
      width: TileView.sizeOf(TileLook.upright).width,
      height: TileView.sizeOf(TileLook.upright).height,
      alignment: const Alignment(0, -0.1),
      decoration: BoxDecoration(
        color: const Color(0x33301A06),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0x40301A06)),
      ),
      child: tile.color == 'JOKER'
          ? Icon(Icons.sentiment_satisfied_alt, size: 28, color: ink)
          : Text(
              '${tile.value}',
              style: TextStyle(
                color: ink,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
    );
  }
}

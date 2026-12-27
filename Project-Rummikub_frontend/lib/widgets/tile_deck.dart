import 'package:flutter/material.dart';

import '../models/models.dart';
import 'rummikub_tiles.dart';
import 'tabletop.dart';
import 'tile_widget.dart';

const _deckColors = ['RED', 'BLUE', 'BLACK', 'YELLOW', 'JOKER'];

// A Rummikub set has two copies of each tile, and two jokers.
const _copies = 2;

/// The pool on a narrow screen: a few tile stacks beside the main button.
/// Tapping it opens the [DeckTray]; a tile or a set dropped on it goes back to
/// the pool, that is, it is removed. While something is dragged
/// ([offerRemoval]) it says so. A wide window shows the [TilePool] instead.
class DeckButton extends StatefulWidget {
  const DeckButton({
    super.key,
    required this.open,
    required this.onTap,
    required this.onTileReturned,
    this.offerRemoval = false,
  });

  /// The tray is open: the label offers to close it.
  final bool open;
  final VoidCallback onTap;
  final ValueChanged<TileDrag> onTileReturned;
  final bool offerRemoval;

  @override
  State<DeckButton> createState() => _DeckButtonState();
}

class _DeckButtonState extends State<DeckButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return DragTarget<TileDrag>(
      onWillAcceptWithDetails: (details) => !details.data.fromDeck,
      onAcceptWithDetails: (details) => widget.onTileReturned(details.data),
      builder: (context, candidates, _) {
        final returning = candidates.isNotEmpty;
        final glow = returning
            ? const Color(0xFFE57373)
            : _hovered || widget.open || widget.offerRemoval
                ? const Color(0xFFFFE08A)
                : null;
        final (icon, label) = returning
            ? (Icons.delete_outline, 'Let go to remove')
            : widget.offerRemoval
                ? (Icons.delete_outline, 'Drop here to remove')
                : widget.open
                    ? (Icons.close, 'Close')
                    : (Icons.add, 'Add tiles');
        return Tooltip(
          message: widget.open
              ? 'Close the tiles'
              : 'Add tiles: drag them onto a set or the rack. '
                  'Drop a tile here to remove it.',
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: SizedBox(
                height: 64,
                child: FittedBox(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CustomPaint(
                        size: const Size(124, 62),
                        painter: _DeckPainter(glow: glow),
                      ),
                      Transform.translate(
                        offset: const Offset(0, -10),
                        child: _Pill(
                          icon: icon,
                          label: label,
                          danger: returning,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label, this.danger = false});

  final IconData icon;
  final String label;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final ink = danger ? Colors.white : TableColors.brown;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: danger ? const Color(0xFFD32F2F) : const Color(0xFFFFFCF5),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: const Color(0xFFD8C7A3)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x332B1D0B),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 3, 12, 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: ink),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: ink,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Three stacks of the pool, crisp because they are the ones to touch, with a
/// halo of [glow] behind them.
class _DeckPainter extends CustomPainter {
  const _DeckPainter({this.glow});

  final Color? glow;

  @override
  void paint(Canvas canvas, Size size) {
    final glow = this.glow;
    if (glow != null) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(size.width / 2, size.height * 0.62),
          width: size.width * 1.05,
          height: size.height * 0.95,
        ),
        Paint()
          ..color = glow.withValues(alpha: 0.75)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
      );
    }
    const f = 0.8;
    for (final (x, count) in const [(4.0, 5), (44.0, 7), (84.0, 4)]) {
      paintPoolStack(canvas, Offset(x, size.height - 2), count, f);
    }
  }

  @override
  bool shouldRepaint(_DeckPainter old) => old.glow != glow;
}

/// New tiles, opened from the [DeckButton]: hover a color (tap it on a touch
/// screen) to lay out its tiles, then drag one onto a set, the table or the
/// rack. Two pips under each tile show how many of its
/// copies are not in play yet.
class DeckTray extends StatefulWidget {
  const DeckTray({
    super.key,
    required this.inPlay,
    required this.onClose,
  });

  /// Copies of each (color, value) on the board and the rack.
  final Map<(String, int), int> inPlay;

  final VoidCallback onClose;

  @override
  State<DeckTray> createState() => _DeckTrayState();
}

class _DeckTrayState extends State<DeckTray> {
  String? _color;

  void _show(String color) {
    if (_color != color) setState(() => _color = color);
  }

  @override
  Widget build(BuildContext context) {
    final color = _color;
    return Container(
      key: const Key('deck_tray'),
      constraints: const BoxConstraints(maxWidth: 760),
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.fromLTRB(14, 8, 6, 12),
      decoration: tableSheet(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in _deckColors) _swatch(c, c == color),
                  ],
                ),
              ),
              IconButton(
                key: const Key('deck_close'),
                tooltip: 'Close',
                icon: const Icon(Icons.close, color: TableColors.brown),
                onPressed: widget.onClose,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (color == null)
            const Padding(
              padding: EdgeInsets.only(bottom: 4),
              child: Text(
                'Hover a color to lay out its tiles, then drag one onto a '
                'set or the rack.',
                style: TextStyle(color: TableColors.brown),
              ),
            )
          else
            Wrap(
              spacing: 6,
              runSpacing: 8,
              children: [
                if (color == 'JOKER')
                  _tile('JOKER', 0)
                else
                  for (var value = 1; value <= 13; value++) _tile(color, value),
              ],
            ),
        ],
      ),
    );
  }

  Widget _swatch(String color, bool open) {
    final ink = inkForTile(color);
    final name = color == 'JOKER'
        ? 'Joker'
        : color[0] + color.substring(1).toLowerCase();
    return MouseRegion(
      onEnter: (_) => _show(color),
      child: Material(
        key: Key('deck_color_$color'),
        color: open ? ink.withValues(alpha: 0.12) : Colors.white,
        shape: StadiumBorder(
          side: BorderSide(
            color: open ? ink : const Color(0xFFE2D3B3),
            width: open ? 2 : 1,
          ),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () => _show(color),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 14, 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (color == 'JOKER')
                  Icon(Icons.sentiment_satisfied_alt, size: 16, color: ink)
                else
                  DecoratedBox(
                    decoration:
                        BoxDecoration(color: ink, shape: BoxShape.circle),
                    child: const SizedBox.square(dimension: 12),
                  ),
                const SizedBox(width: 6),
                Text(
                  name,
                  style: TextStyle(color: ink, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tile(String color, int value) {
    final left = _copies - (widget.inPlay[(color, value)] ?? 0);
    // A fixed id: the tile is a template, every drop makes a fresh one.
    final tile = Tile(id: 'deck-$color-$value', color: color, value: value);
    final view = TileView(
      key: Key('deck_tile_${color}_$value'),
      tile: tile,
      look: TileLook.flat,
    );
    return Tooltip(
      // Hover only: on a touch screen a long press is the start of a drag.
      triggerMode: TooltipTriggerMode.manual,
      message: left <= 0
          ? 'Both copies are already in play'
          : '$left of $_copies copies left',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Opacity(
            opacity: left <= 0 ? 0.4 : 1,
            child: TileDraggable(
              data: TileDrag(tile, fromDeck: true),
              look: TileLook.flat,
              immediate: true,
              child: view,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < _copies; i++)
                Container(
                  width: 6,
                  height: 6,
                  margin: const EdgeInsets.symmetric(horizontal: 1.5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < left ? TableColors.brown : null,
                    border: Border.all(
                        color: TableColors.brown.withValues(alpha: 0.5)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The pool on a wide window: every tile there is, at the side of the table,
/// always in the same place. Drag one out to add it; drop a tile or a set
/// here to remove it. Two pips beside each tile show how many of its copies
/// are not in play yet.
class TilePool extends StatelessWidget {
  const TilePool({
    super.key,
    required this.inPlay,
    required this.onTileReturned,
    this.offerRemoval = false,
  });

  /// Copies of each (color, value) on the board and the rack.
  final Map<(String, int), int> inPlay;
  final ValueChanged<TileDrag> onTileReturned;

  /// Something that lies in play is being dragged.
  final bool offerRemoval;

  static const _colors = ['BLACK', 'BLUE', 'RED', 'YELLOW'];

  /// 13 values and the joker.
  static const _rows = 14;
  static const _leastRow = 26.0;
  static const _mostRow = 46.0;

  @override
  Widget build(BuildContext context) {
    return DragTarget<TileDrag>(
      onWillAcceptWithDetails: (details) => !details.data.fromDeck,
      onAcceptWithDetails: (details) => onTileReturned(details.data),
      builder: (context, candidates, _) {
        final returning = candidates.isNotEmpty;
        return Stack(
          children: [
            Positioned.fill(
              child: Opacity(
                opacity: offerRemoval ? 0.25 : 1,
                child: _grid(),
              ),
            ),
            if (offerRemoval)
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: returning ? const Color(0x33D32F2F) : null,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: returning
                            ? const Color(0xFFD32F2F)
                            : TableColors.dash,
                        width: 2,
                      ),
                    ),
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: _Pill(
                          icon: Icons.delete_outline,
                          label: returning
                              ? 'Let go to remove'
                              : 'Drop here to remove',
                          danger: returning,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _grid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final row =
            (constraints.maxHeight / _rows).clamp(_leastRow, _mostRow);
        return SingleChildScrollView(
          child: Column(
            children: [
              for (var value = 1; value <= 13; value++)
                SizedBox(
                  height: row,
                  child: Row(
                    children: [
                      for (final color in _colors)
                        Expanded(child: _tile(color, value)),
                    ],
                  ),
                ),
              SizedBox(
                height: row,
                child: Row(
                  children: [
                    Expanded(child: _tile('JOKER', 0)),
                    const Expanded(
                      flex: 3,
                      child: Padding(
                        padding: EdgeInsets.only(left: 8),
                        child: Text(
                          'Joker',
                          style: TextStyle(
                            color: TableColors.brown,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _tile(String color, int value) {
    final left = _copies - (inPlay[(color, value)] ?? 0);
    // A fixed id: the tile is a template, every drop makes a fresh one.
    final tile = Tile(id: 'deck-$color-$value', color: color, value: value);
    return Tooltip(
      triggerMode: TooltipTriggerMode.manual,
      message: left <= 0
          ? 'Both copies are already in play'
          : '$left of $_copies copies left',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(2, 2, 0, 2),
        child: Row(
          children: [
            Expanded(
              child: Opacity(
                opacity: left <= 0 ? 0.35 : 1,
                child: TileDraggable(
                  data: TileDrag(tile, fromDeck: true),
                  look: TileLook.flat,
                  immediate: true,
                  child: _PoolTile(
                    key: Key('deck_tile_${color}_$value'),
                    tile: tile,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 3),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < _copies; i++)
                  Container(
                    width: 5,
                    height: 5,
                    margin: const EdgeInsets.symmetric(vertical: 1.5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i < left ? TableColors.brown : null,
                      border: Border.all(
                        color: TableColors.brown.withValues(alpha: 0.5),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A tile in the [TilePool]: its number on cream, as wide as its column.
class _PoolTile extends StatelessWidget {
  const _PoolTile({super.key, required this.tile});

  final Tile tile;

  @override
  Widget build(BuildContext context) {
    final ink = inkForTile(tile.color);
    return MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: const Color(0xFFD2CEC3)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x332B1D0B),
              blurRadius: 2,
              offset: Offset(1, 1),
            ),
          ],
        ),
        child: tile.color == 'JOKER'
            ? Icon(
                Icons.sentiment_satisfied_alt,
                size: 18,
                color: ink,
                semanticLabel: 'Joker',
              )
            // Not a Text: tests find the tiles in play by their number.
            : RichText(
                text: TextSpan(
                  text: '${tile.value}',
                  style: DefaultTextStyle.of(context).style.copyWith(
                        color: ink,
                        fontSize: 16,
                        height: 1,
                        fontWeight: FontWeight.w800,
                      ),
                ),
              ),
      ),
    );
  }
}

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/models.dart';
import 'rummikub_tiles.dart';
import 'tabletop.dart';

class TileEditResult {
  const TileEditResult.save({required this.color, required this.value})
      : delete = false;

  const TileEditResult.delete()
      : delete = true,
        color = 'RED',
        value = 1;

  final bool delete;
  final String color;
  final int value;
}

/// Spreads out one of every tile on a cream sheet beside [anchor]'s widget;
/// tapping one picks it. Null when tapped away.
///
/// With [ask] recognition was unsure of [tile]: the sheet asks whether it is
/// right, and Yes picks it as it is.
Future<TileEditResult?> showTilePicker(
  BuildContext anchor,
  Tile tile, {
  bool canRemove = true,
  bool ask = false,
}) {
  final overlay = Navigator.of(anchor, rootNavigator: true)
      .overlay!
      .context
      .findRenderObject()!;
  final box = anchor.findRenderObject()! as RenderBox;
  final near = MatrixUtils.transformRect(
    box.getTransformTo(overlay),
    Offset.zero & box.size,
  );
  return showGeneralDialog<TileEditResult>(
    context: anchor,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: const Color(0x1F3B2A14),
    transitionDuration: const Duration(milliseconds: 120),
    pageBuilder: (context, _, __) => Theme(
      data: tableTheme,
      child: CustomSingleChildLayout(
        delegate: _Beside(near, MediaQuery.paddingOf(context)),
        child: _TilePicker(tile: tile, canRemove: canRemove, ask: ask),
      ),
    ),
  );
}

/// Below [near], or above it when there is no room, inside the screen.
class _Beside extends SingleChildLayoutDelegate {
  const _Beside(this.near, this.padding);

  final Rect near;
  final EdgeInsets padding;

  static const _margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen().deflate(padding + const EdgeInsets.all(_margin));

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final minY = padding.top + _margin;
    final maxY = size.height - padding.bottom - _margin - childSize.height;
    final below = near.bottom + _margin;
    final above = near.top - _margin - childSize.height;
    final y = below <= maxY
        ? below
        : above >= minY
            ? above
            : maxY;
    final maxX = size.width - _margin - childSize.width;
    final x = near.center.dx - childSize.width / 2;
    return Offset(math.max(_margin, math.min(x, maxX)), y);
  }

  @override
  bool shouldRelayout(_Beside old) =>
      old.near != near || old.padding != padding;
}

class _TilePicker extends StatelessWidget {
  const _TilePicker({
    required this.tile,
    required this.canRemove,
    required this.ask,
  });

  final Tile tile;
  final bool canRemove;
  final bool ask;

  static const _gap = 4.0;
  static const _side = 14.0;
  static const _colors = ['RED', 'BLUE', 'BLACK', 'YELLOW'];

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // One row per color, or two on a phone, so tiles stay big enough.
        final width = math.min(constraints.maxWidth, 580.0);
        final perRow = width < 480 ? 7 : 13;
        final inner = width - 2 * _side - 2;
        final cell = math.min(
          ((inner - (perRow - 1) * _gap) / perRow).floorToDouble(),
          44.0,
        );
        return Container(
          key: const Key('tile_picker'),
          width: width,
          decoration: tableSheet(),
          child: Material(
            type: MaterialType.transparency,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(_side, 8, _side, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          ask
                              ? askAboutTile(tile)
                              : 'Which tile is it?',
                          style: const TextStyle(
                            color: TableColors.ink,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (ask)
                        FilledButton.icon(
                          key: const Key('tile_correct'),
                          onPressed: () => Navigator.of(context).pop(
                            TileEditResult.save(
                              color: tile.color,
                              value: tile.value,
                            ),
                          ),
                          icon: const Icon(Icons.check, size: 18),
                          label: const Text('Yes'),
                        ),
                      IconButton(
                        key: const Key('tile_picker_close'),
                        tooltip: 'Close',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          Icons.close,
                          color: TableColors.brown,
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  for (final color in _colors)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Wrap(
                        spacing: _gap,
                        runSpacing: _gap,
                        children: [
                          for (var value = 1; value <= 13; value++)
                            _choice(context, color, value, cell),
                        ],
                      ),
                    ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _choice(context, 'JOKER', 0, cell),
                      const Spacer(),
                      if (canRemove)
                        TextButton.icon(
                          key: const Key('tile_remove'),
                          style: TextButton.styleFrom(
                            foregroundColor:
                                Theme.of(context).colorScheme.error,
                          ),
                          onPressed: () => Navigator.of(context)
                              .pop(const TileEditResult.delete()),
                          icon: const Icon(Icons.delete_outline, size: 18),
                          label: const Text('Remove this tile'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _choice(BuildContext context, String color, int value, double cell) {
    final size = TileView.sizeOf(TileLook.flat);
    final name = color == 'JOKER' ? 'Joker' : '${color.toLowerCase()} $value';
    return Semantics(
      label: name,
      button: true,
      child: SizedBox(
        width: cell,
        height: cell * size.height / size.width,
        child: FittedBox(
          child: TileView(
            key: Key('pick_${color}_$value'),
            tile: Tile(id: 'pick-$color-$value', color: color, value: value),
            look: TileLook.flat,
            selected: tile.color == color && tile.value == value,
            onTap: () => Navigator.of(context).pop(
              TileEditResult.save(color: color, value: value),
            ),
          ),
        ),
      ),
    );
  }
}

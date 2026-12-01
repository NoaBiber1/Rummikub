import 'package:flutter/material.dart';

import '../models/models.dart';
import 'tabletop.dart';

/// Outline of tiles recognition was unsure of. Not amber: yellow tiles are
/// amber already.
const kUncertainTileColor = Colors.deepOrangeAccent;

Color colorForTile(String color) {
  switch (color) {
    case 'RED':
      return Colors.red.shade700;
    case 'BLUE':
      return Colors.blue.shade700;
    case 'BLACK':
      return Colors.grey.shade900;
    case 'YELLOW':
      return Colors.amber.shade600;
    case 'JOKER':
      return Colors.purple.shade700;
    default:
      return Colors.grey;
  }
}

/// Ink of the number on a real, cream-colored tile.
Color inkForTile(String color) => switch (color) {
      'RED' || 'JOKER' => const Color(0xFFD32F2F),
      'BLUE' => const Color(0xFF1565C0),
      'YELLOW' => const Color(0xFFE39A00),
      _ => const Color(0xFF222222),
    };

/// How a [TileView] is drawn.
enum TileLook {
  /// A block in the tile's color: results, history and steps.
  block,

  /// A real tile lying face up on the table, its front edge showing.
  flat,

  /// A real tile standing in the rack; the rack's lip hides its foot.
  upright,
}

class TileView extends StatelessWidget {
  const TileView({
    super.key,
    required this.tile,
    this.onTap,
    this.selected = false,
    this.highlighted = false,
    this.uncertain = false,
    this.look = TileLook.block,
  });

  final Tile tile;
  final VoidCallback? onTap;
  final bool selected;
  final bool highlighted;

  /// Recognition was unsure of this tile: outlined, with a `?` badge so the
  /// cue does not rely on color alone.
  final bool uncertain;

  final TileLook look;

  /// The size [look] draws a tile at, front edge included.
  static Size sizeOf(TileLook look) => switch (look) {
        TileLook.block => const Size(48, 64),
        TileLook.flat => const Size(46, 58),
        TileLook.upright => const Size(46, 72),
      };

  /// Part of an upright tile's foot hidden behind the rack's lip.
  static const uprightFoot = 10.0;

  @override
  Widget build(BuildContext context) {
    // Gold on real tiles, like a lit drop target.
    final ring = selected
        ? look == TileLook.block
            ? Theme.of(context).colorScheme.primary
            : TableColors.hot
        : highlighted
            ? Colors.lightGreenAccent
            : uncertain
                ? kUncertainTileColor
                : null;
    final view = look == TileLook.block
        ? _block(ring)
        : _TileFace(tile: tile, look: look, ring: ring, onTap: onTap);
    if (!uncertain) return view;
    return Tooltip(
      message: 'Not sure about this tile: check it',
      child: Stack(
        children: [
          view,
          Positioned(
            left: 3,
            bottom: switch (look) {
              TileLook.block => 3,
              TileLook.flat => 8,
              TileLook.upright => uprightFoot + 4,
            },
            child: const IgnorePointer(
              child: CircleAvatar(
                key: Key('tile_uncertain_badge'),
                radius: 7,
                backgroundColor: kUncertainTileColor,
                child: Text(
                  '?',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: Colors.black,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _block(Color? ring) {
    final background = colorForTile(tile.color);
    final foreground = tile.color == 'YELLOW' ? Colors.black87 : Colors.white;

    return Material(
      color: background,
      borderRadius: BorderRadius.circular(8),
      elevation: ring != null ? 4 : 1,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 48,
          height: 64,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: ring ?? Colors.transparent,
              width: ring != null ? 3 : 0,
            ),
          ),
          child: Center(
            child: Text(
              tile.color == 'JOKER' ? 'J' : '${tile.value}',
              style: TextStyle(
                color: foreground,
                fontWeight: FontWeight.bold,
                fontSize: 20,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A real tile: cream face, the number in its color over a dot, a soft shadow
/// to the lower right. Lying [TileLook.flat] it shows its front edge;
/// [TileLook.upright] keeps the number clear of the rack's lip. [ring] outlines
/// a selected, highlighted or uncertain tile.
class _TileFace extends StatelessWidget {
  const _TileFace({
    required this.tile,
    required this.look,
    this.ring,
    this.onTap,
  });

  final Tile tile;
  final TileLook look;
  final Color? ring;
  final VoidCallback? onTap;

  static const _side = Color(0xFFCDC8BB);
  static const _border = Color(0xFFD2CEC3);
  static const _face = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Colors.white, Color(0xFFECEAE3)],
  );

  @override
  Widget build(BuildContext context) {
    final flat = look == TileLook.flat;
    final ink = inkForTile(tile.color);
    final radius = BorderRadius.circular(6);
    final ring = this.ring;
    final mark = tile.color == 'JOKER'
        ? Icon(
            Icons.sentiment_satisfied_alt,
            size: flat ? 28 : 32,
            color: ink,
            semanticLabel: 'Joker',
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${tile.value}',
                maxLines: 1,
                style: TextStyle(
                  color: ink,
                  fontWeight: FontWeight.w800,
                  fontSize: flat ? 21 : 25,
                  height: 1,
                ),
              ),
              const SizedBox(height: 4),
              DecoratedBox(
                decoration: BoxDecoration(color: ink, shape: BoxShape.circle),
                child: const SizedBox.square(dimension: 6),
              ),
            ],
          );

    return SizedBox.fromSize(
      size: TileView.sizeOf(look),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: _side,
          borderRadius: radius,
          boxShadow: [
            ring == null
                ? const BoxShadow(
                    color: Color(0x4D2B1D0B),
                    blurRadius: 4,
                    offset: Offset(3, 3),
                  )
                : BoxShadow(color: ring.withValues(alpha: 0.6), blurRadius: 8),
          ],
        ),
        child: Padding(
          padding: EdgeInsets.only(bottom: flat ? 5 : 0),
          child: Material(
            type: MaterialType.transparency,
            child: Ink(
              decoration: BoxDecoration(
                gradient: _face,
                borderRadius: radius,
                border: Border.all(
                  color: ring ?? _border,
                  width: ring == null ? 0.8 : 2.5,
                ),
              ),
              child: InkWell(
                onTap: onTap,
                borderRadius: radius,
                // Low on the face, clear of the pencil at the top.
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    3,
                    3,
                    3,
                    flat ? 3 : TileView.uprightFoot,
                  ),
                  child: Align(
                    alignment: const Alignment(0, 0.45),
                    child: FittedBox(fit: BoxFit.scaleDown, child: mark),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A set on the results and history screens.
class BoardSetCard extends StatelessWidget {
  const BoardSetCard({
    super.key,
    required this.setIndex,
    required this.tileSet,
    this.highlightedTileIds = const {},
  });

  final int setIndex;
  final TileSet tileSet;
  final Set<String> highlightedTileIds;

  @override
  Widget build(BuildContext context) {
    final isInvalid = tileSet.isInvalid;
    final borderColor = isInvalid
        ? Theme.of(context).colorScheme.error
        : Theme.of(context).colorScheme.outlineVariant;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: borderColor, width: isInvalid ? 2 : 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: Text(
                'Set ${setIndex + 1}  ·  ${tileSet.type}',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: isInvalid
                          ? Theme.of(context).colorScheme.error
                          : null,
                    ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 8,
              children: [
                for (final tile in tileSet.tiles)
                  TileView(
                    tile: tile,
                    highlighted: highlightedTileIds.contains(tile.id),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Text(
          title,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          subtitle,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class GameBoardView extends StatelessWidget {
  const GameBoardView({
    super.key,
    required this.gameState,
    this.highlightedTileIds = const {},
  });

  final GameState gameState;
  final Set<String> highlightedTileIds;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          title: 'Board',
          subtitle: '${gameState.numberOfSets} sets',
        ),
        const SizedBox(height: 8),
        if (gameState.isBoardEmpty)
          Text(
            'No sets on the board.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          )
        else
          ...gameState.board.asMap().entries.map(
                (entry) => BoardSetCard(
                  setIndex: entry.key,
                  tileSet: entry.value,
                  highlightedTileIds: highlightedTileIds,
                ),
              ),
        const SizedBox(height: 24),
        SectionHeader(
          title: 'Rack',
          subtitle: '${gameState.rackSize} tiles',
        ),
        const SizedBox(height: 8),
        if (gameState.isRackEmpty)
          Text(
            'No tiles in the rack.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: gameState.rack
                .map(
                  (tile) => TileView(
                    tile: tile,
                    highlighted: highlightedTileIds.contains(tile.id),
                  ),
                )
                .toList(),
          ),
      ],
    );
  }
}

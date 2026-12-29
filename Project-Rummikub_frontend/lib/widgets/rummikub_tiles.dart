import 'package:flutter/material.dart';

import '../models/models.dart';
import 'tabletop.dart';

/// Outline of tiles recognition was unsure of. Not amber: yellow tiles are
/// amber already.
const kUncertainTileColor = Colors.deepOrangeAccent;

/// Outline of tiles there are too many of (a third copy, a third joker): the
/// red of an invalid set.
const kConflictTileColor = Color(0xFFB3261E);

/// A small round mark in a tile's lower corner, so a cue does not rely on
/// color alone.
class _Badge extends StatelessWidget {
  const _Badge({
    super.key,
    required this.text,
    required this.color,
    required this.ink,
  });

  final String text;
  final Color color;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CircleAvatar(
        radius: 7,
        backgroundColor: color,
        child: Text(
          text,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: ink,
          ),
        ),
      ),
    );
  }
}

/// What to ask about a tile recognition was unsure of: "Is this Red 5?".
String askAboutTile(Tile tile) => tile.color == 'JOKER'
    ? 'Is this a Joker?'
    : 'Is this ${tileName(tile)}?';

/// A tile in words: "Red 5", "Joker".
String tileName(Tile tile) => tile.color == 'JOKER'
    ? 'Joker'
    : '${tile.color[0]}${tile.color.substring(1).toLowerCase()} ${tile.value}';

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
    this.conflict = false,
    this.look = TileLook.block,
  });

  final Tile tile;
  final VoidCallback? onTap;
  final bool selected;
  final bool highlighted;

  /// Recognition was unsure of this tile: outlined, with a `?` badge so the
  /// cue does not rely on color alone.
  final bool uncertain;

  /// The position holds more of this tile than one Rummikub set has: outlined
  /// in red like an invalid set, with a `!` badge.
  final bool conflict;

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
            // Light green on colored blocks, a deeper green on cream tiles.
            ? look == TileLook.block
                ? Colors.lightGreenAccent
                : const Color(0xFF43A047)
            : conflict
                ? kConflictTileColor
                : uncertain
                    ? kUncertainTileColor
                    : null;
    final view = look == TileLook.block
        ? _block(ring)
        : _TileFace(tile: tile, look: look, ring: ring, onTap: onTap);
    if (!uncertain && !conflict) return view;
    final bottom = switch (look) {
      TileLook.block => 3.0,
      TileLook.flat => 8.0,
      TileLook.upright => uprightFoot + 4,
    };
    return Tooltip(
      message: conflict
          ? 'Too many copies of this tile: check it'
          : 'Not sure about this tile: tap to check it',
      child: Stack(
        children: [
          view,
          if (uncertain)
            Positioned(
              left: 3,
              bottom: bottom,
              child: const _Badge(
                key: Key('tile_uncertain_badge'),
                text: '?',
                color: kUncertainTileColor,
                ink: Colors.black,
              ),
            ),
          if (conflict)
            Positioned(
              right: 3,
              bottom: bottom,
              child: const _Badge(
                key: Key('tile_conflict_badge'),
                text: '!',
                color: kConflictTileColor,
                ink: Colors.white,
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

/// A set on the results screen: its real tiles lying on the table, under a
/// small label (red when the set is invalid).
class BoardSetCard extends StatelessWidget {
  const BoardSetCard({
    super.key,
    required this.setIndex,
    required this.tileSet,
    this.highlightedTileIds = const {},
    this.label,
  });

  final int setIndex;
  final TileSet tileSet;
  final Set<String> highlightedTileIds;

  /// The set's name ("Set 2"), shown before its kind; none when null.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final isInvalid = tileSet.isInvalid;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          [
            if (label != null) label!,
            switch (tileSet.type) {
              'RUN' => 'Run',
              'GROUP' => 'Group',
              _ => 'Not a valid set',
            },
          ].join('  ·  '),
          style: TextStyle(
            color: isInvalid ? const Color(0xFFB3261E) : TableColors.muted,
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 2,
          runSpacing: 4,
          children: [
            for (final tile in tileSet.tiles)
              TileView(
                tile: tile,
                look: TileLook.flat,
                highlighted: highlightedTileIds.contains(tile.id),
              ),
          ],
        ),
      ],
    );
  }
}

/// A game state as it lies on the table: the sets on a patch of tabletop,
/// then the player's rack ([RackStrip]). Tiles in [highlightedTileIds] get a green
/// ring (the tiles that came from the rack).
class GameBoardView extends StatelessWidget {
  const GameBoardView({
    super.key,
    required this.gameState,
    this.highlightedTileIds = const {},
    this.setLabels = const {},
  });

  final GameState gameState;
  final Set<String> highlightedTileIds;

  /// Set names by set id, so a solve's boards and steps agree; a set missing
  /// here shows only its kind.
  final Map<String, String> setLabels;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFFE6D8BC), TableColors.tableNear],
            ),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: TableColors.line),
          ),
          child: SizedBox(
            width: double.infinity,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: gameState.isBoardEmpty
                  ? const Text(
                      'No sets on the board.',
                      style: TextStyle(color: TableColors.muted),
                    )
                  : Wrap(
                      spacing: 22,
                      runSpacing: 14,
                      children: [
                        for (final (i, set) in gameState.board.indexed)
                          BoardSetCard(
                            setIndex: i,
                            tileSet: set,
                            highlightedTileIds: highlightedTileIds,
                            label: setLabels[set.id],
                          ),
                      ],
                    ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        RackStrip(
          tiles: gameState.rack,
          highlightedTileIds: highlightedTileIds,
        ),
      ],
    );
  }
}

/// A compact, read-only wooden rack: the tiles lie on one strip of wood and
/// wrap onto more rows, so it fits a phone (the correction screen's
/// `RackWidget` is two fixed shelves for editing).
class RackStrip extends StatelessWidget {
  const RackStrip({
    super.key,
    required this.tiles,
    this.highlightedTileIds = const {},
  });

  final List<Tile> tiles;
  final Set<String> highlightedTileIds;

  @override
  Widget build(BuildContext context) {
    const label = TextStyle(
      color: TableColors.rackLabel,
      fontWeight: FontWeight.w800,
      letterSpacing: 1.2,
    );
    final count = tiles.length;
    return DecoratedBox(
      key: const Key('rack_strip'),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [TableColors.woodHover, TableColors.wood],
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: TableColors.woodPressed),
        boxShadow: const [
          BoxShadow(
            color: Color(0x332B1D0B),
            blurRadius: 6,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: SizedBox(
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                TextSpan(
                  text: 'Rack',
                  style: label,
                  children: [
                    TextSpan(
                      text: '   $count tile${count == 1 ? '' : 's'}',
                      style: const TextStyle(fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              if (tiles.isEmpty)
                Text(
                  'No tiles in the rack.',
                  style: label.copyWith(
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0,
                  ),
                )
              else
                Wrap(
                  spacing: 3,
                  runSpacing: 6,
                  children: [
                    for (final tile in tiles)
                      TileView(
                        tile: tile,
                        look: TileLook.flat,
                        highlighted: highlightedTileIds.contains(tile.id),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

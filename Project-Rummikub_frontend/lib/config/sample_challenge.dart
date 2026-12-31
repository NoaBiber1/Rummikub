import '../models/models.dart';

/// A challenge to try the solving mode on when nobody has published one. It is
/// first on the list of community challenges, in builds made with
/// `--dart-define=SAMPLE_CHALLENGE=true` only: for a preview, never for the live
/// site. It lives in the app, and nothing about it is sent, scored or saved.
///
/// To take it out, delete this file and what no longer compiles without it.
const sampleChallengeOn = bool.fromEnvironment('SAMPLE_CHALLENGE');

const sampleChallengeId = 'sample';

/// Eleven sets and twelve rack tiles. Three of those go straight on the table,
/// and all six only when sets are rearranged ([_after]).
ArenaChallenge sampleChallenge() {
  final board = _sets('b', _before);
  final rack = _tiles('r', 'R6 R12 B2 B9 K3 K13 Y1 Y4 Y7 Y10 Y11 Y12');
  // The same tiles, as they lie at the end.
  final left = [for (final set in board) ...set.tiles, ...rack];
  final after = [
    for (final set in _sets('a', _after))
      set.copyWith(
        tiles: [
          for (final tile in set.tiles)
            left.removeAt(
              left.indexWhere(
                (own) => own.color == tile.color && own.value == tile.value,
              ),
            ),
        ],
      ),
  ];
  return ArenaChallenge(
    id: sampleChallengeId,
    title: 'Sample challenge',
    initialState: GameState(board: board, rack: rack),
    algorithmScore: 6,
    algorithmAfterState: GameState(board: after, rack: left),
  );
}

const _before =
    'R1 R2 R3, R11 B11 K11, B5 R5 Y5 K5, R8 R9 R10, R2 R3 R4 R5, B4 K4 Y4, '
    'B4 B5 B6 B7 B8, B6 B7 B8, R7 R8 R9 R10, K6 K7 K8, K5 K6 K7';

const _after =
    'R1 R2 R3, R11 B11 K11, B5 R5 Y5 K5, R8 R9 R10, R2 R3 R4 R5, B4 K4 Y4, '
    'B4 B5 B6 B7 B8, B7 B8 B9, R8 R9 R10, K5 K6 K7 K8, R6 B6 K6, R7 K7 Y7, '
    'Y10 Y11 Y12';

List<TileSet> _sets(String name, String sets) => [
  for (final (i, tiles) in sets.split(', ').indexed)
    TileSet(
      id: '$name$i',
      // What it is, is worked out from its tiles.
      type: 'INVALID',
      tiles: _tiles('$name$i-', tiles),
    ),
];

/// `R5` is the red 5.
List<Tile> _tiles(String name, String tiles) => [
  for (final (i, tile) in tiles.split(' ').indexed)
    Tile(
      id: '$name$i',
      color: const {
        'R': 'RED',
        'B': 'BLUE',
        'K': 'BLACK',
        'Y': 'YELLOW',
      }[tile[0]]!,
      value: int.parse(tile.substring(1)),
    ),
];

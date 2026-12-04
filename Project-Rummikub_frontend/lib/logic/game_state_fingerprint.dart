import '../models/models.dart';

/// Stable identity for a board+rack position, ignoring tile/set UUIDs.
///
/// Used so the same puzzle is one `global_arena` document instead of a new
/// challenge on every Solve.
class GameStateFingerprint {
  static String canonical(GameState state) {
    final sets = state.board.map(_setKey).toList()..sort();
    final rack = state.rack.map(_tileKey).toList()..sort();
    return '${sets.join('|')}||${rack.join(',')}';
  }

  /// Firestore document id for a solver-published challenge. The same position
  /// under the 30-point rule ([firstMeld]) is another challenge.
  ///
  /// Never a hash, so two positions never share an id and web and phones
  /// agree. A long position is spelled with one letter per color (`R7`); a
  /// full game (106 tiles) stays far below Firestore's 1500-byte id limit.
  /// Short positions keep the readable spelling the first challenges used.
  static String challengeId(GameState state, {bool firstMeld = false}) {
    final prefix = firstMeld ? 'open' : 'sol';
    final raw = canonical(state);
    if (raw.length <= 700) return '${prefix}_$raw';
    return '${prefix}_c_${_compact(state)}';
  }

  /// [challengeId] without the first-meld variant: the position itself, for
  /// what a player has already solved (`users/{uid}/positions`).
  static String positionId(GameState state) => challengeId(state);

  static String _tileKey(Tile tile) => '${tile.color}:${tile.value}';

  static String _setKey(TileSet set) => set.tiles.map(_tileKey).join(',');

  /// BLUE and BLACK share a first letter.
  static const _letters = {
    'RED': 'R',
    'BLUE': 'U',
    'BLACK': 'K',
    'YELLOW': 'Y',
    'JOKER': 'J',
  };

  static String _compact(GameState state) {
    String tile(Tile t) => '${_letters[t.color] ?? t.color}${t.value}';
    final sets = [for (final set in state.board) set.tiles.map(tile).join(',')]
      ..sort();
    final rack = state.rack.map(tile).toList()..sort();
    return '${sets.join('|')}||${rack.join(',')}';
  }
}

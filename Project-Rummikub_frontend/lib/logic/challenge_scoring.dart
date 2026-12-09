import '../models/models.dart';
import 'set_validator.dart';

/// Scoring for community "beat the algorithm" challenges. Port of the
/// backend's `challenge_scoring.py`, so the app can refuse an illegal board
/// and show the score at once. The score that counts is the backend's
/// (`/arena/submit`), which checks the board against the stored challenge.
class ChallengeScoring {
  /// Checks [played] is a legal result of [initial] and returns how many rack
  /// tiles it places. Every tile that started on the board must still be on
  /// it, and every other tile must come from the rack, unchanged. With
  /// [firstMeld] the 30-point rule applies. Throws a [FormatException] with
  /// the reason otherwise.
  static int countPlacedRackTiles(
    GameState initial,
    List<TileSet> played, {
    bool firstMeld = false,
  }) {
    final (valid, error) = SetValidator.validateBoard(played);
    if (!valid) throw FormatException(error);
    final finalTiles = [for (final set in played) ...set.tiles];
    final finalById = {for (final tile in finalTiles) tile.id: tile};
    if (finalById.length != finalTiles.length) {
      throw const FormatException(
          'A tile appears more than once on the board.');
    }

    final boardTiles = {
      for (final set in initial.board)
        for (final tile in set.tiles) tile.id: tile,
    };
    final rackTiles = {for (final tile in initial.rack) tile.id: tile};
    if (boardTiles.keys.any((id) => !finalById.containsKey(id))) {
      throw const FormatException(
        'Tiles that were on the board cannot be removed.',
      );
    }
    var placed = 0;
    for (final tile in finalTiles) {
      final original = boardTiles[tile.id] ?? rackTiles[tile.id];
      if (original == null ||
          original.color != tile.color ||
          original.value != tile.value) {
        throw const FormatException(
          'Only the challenge\'s own tiles can be played: tiles cannot be '
          'added or changed.',
        );
      }
      if (rackTiles.containsKey(tile.id)) placed++;
    }
    if (firstMeld) {
      final (valid, error) =
          SetValidator.validateOpening(initial.board, played);
      if (!valid) throw FormatException(error);
    }
    return placed;
  }

  /// `humanPlaced - aiPlaced`: positive beats the algorithm, 0 ties it.
  static int score(int humanPlaced, int aiPlaced) => humanPlaced - aiPlaced;
}

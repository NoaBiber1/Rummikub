import 'dart:math' as math;

import '../models/models.dart';

/// Local Rummikub set validation. Port of `validator.py` — do not invent extra rules.
class SetValidator {
  static const minSetSize = 3;
  static const maxGroupSize = 4;
  static const minTileValue = 1;
  static const maxTileValue = 13;

  /// A player's first meld must be worth at least this, from the rack alone.
  static const openingPoints = 30;

  /// A standard Rummikub set has two copies of every (color, value) and two
  /// jokers.
  static const maxCopies = 2;
  static const maxJokers = 2;

  static bool isJoker(Tile tile) => tile.color == 'JOKER' || tile.value == 0;

  /// Returns `(true, 'Board is valid')` or `(false, error)`.
  static (bool, String) validateBoard(List<TileSet> board) {
    for (var i = 0; i < board.length; i++) {
      final (ok, message) = validateSet(board[i], i);
      if (!ok) return (false, message);
    }
    return (true, 'Board is valid');
  }

  static bool isBoardValid(List<TileSet> board) => validateBoard(board).$1;

  /// The board and the rack together must fit in one physical tile set: a
  /// joker is exactly `JOKER` with value 0, and there are at most [maxJokers]
  /// jokers and [maxCopies] copies of each (color, value). Port of
  /// `validate_tile_counts` in `validator.py`.
  static (bool, String) validateTileCounts(GameState state) {
    final tiles = [
      for (final set in state.board) ...set.tiles,
      ...state.rack,
    ];
    for (final tile in tiles) {
      if ((tile.color == 'JOKER') != (tile.value == 0)) {
        return (
          false,
          'A tile is invalid: a JOKER must have value 0 and only a JOKER can '
              'have value 0 (found ${tile.color} ${tile.value}).',
        );
      }
    }

    final jokers = tiles.where((tile) => tile.color == 'JOKER').length;
    if (jokers > maxJokers) {
      return (
        false,
        'Found $jokers jokers; a Rummikub set has only $maxJokers.',
      );
    }

    final copies = <(String, int), int>{};
    for (final tile in tiles) {
      if (tile.color == 'JOKER') continue;
      final key = (tile.color, tile.value);
      copies[key] = (copies[key] ?? 0) + 1;
    }
    for (final MapEntry(key: (color, value), value: count) in copies.entries) {
      if (count > maxCopies) {
        return (
          false,
          'Found $count copies of $color $value; a Rummikub set has only '
              '$maxCopies.',
        );
      }
    }
    return (true, 'Tile counts fit one Rummikub set');
  }

  /// Which tiles break [validateTileCounts]'s copy limits, so the correction
  /// screen can outline them while the player edits: every (color, value)
  /// with more than [maxCopies] copies, and the jokers when there are more
  /// than [maxJokers], across the board and the rack together.
  static TileCountConflicts tileCountConflicts(GameState state) {
    final copies = <(String, int), int>{};
    var jokers = 0;
    for (final tile in [
      for (final set in state.board) ...set.tiles,
      ...state.rack,
    ]) {
      if (tile.color == 'JOKER') {
        jokers++;
      } else {
        final key = (tile.color, tile.value);
        copies[key] = (copies[key] ?? 0) + 1;
      }
    }
    return TileCountConflicts(
      copies: {
        for (final MapEntry(:key, :value) in copies.entries)
          if (value > maxCopies) key: value,
      },
      jokers: jokers > maxJokers ? jokers : 0,
    );
  }

  /// Points of a set, each joker counted as the tile it stands for; 0 if
  /// invalid. Where a joker's tile is ambiguous the better reading counts.
  /// Port of `meld_points` in `validator.py`.
  static int meldPoints(List<Tile> tiles) {
    if (tiles.length < minSetSize) return 0;
    final first = tiles.indexWhere((tile) => !isJoker(tile));
    if (first < 0) return 0;
    final n = tiles.length;
    var points = 0;
    if (_validateRun(tiles, '').$1) {
      final start = tiles[first].value - first;
      points = n * start + n * (n - 1) ~/ 2;
    }
    if (_validateGroup(tiles, '').$1 && tiles[first].value * n > points) {
      points = tiles[first].value * n;
    }
    return points;
  }

  /// A first meld: the sets on the table stay, new ones hold only rack tiles
  /// and are worth at least [openingPoints] together. [played] must already be
  /// a valid board made of the right tiles. Port of `validate_opening` in
  /// `validator.py`.
  static (bool, String) validateOpening(
    List<TileSet> initial,
    List<TileSet> played,
  ) {
    String key(TileSet set) =>
        ([for (final tile in set.tiles) tile.id]..sort()).join('\n');
    final remaining = <String, int>{};
    for (final set in initial) {
      remaining[key(set)] = (remaining[key(set)] ?? 0) + 1;
    }
    var points = 0;
    var newSets = 0;
    for (final set in played) {
      final left = remaining[key(set)] ?? 0;
      if (left > 0) {
        remaining[key(set)] = left - 1;
        continue;
      }
      newSets++;
      points += meldPoints(set.tiles);
    }
    if (remaining.values.any((left) => left > 0)) {
      return (
        false,
        'The first meld must leave the sets on the table as they are.',
      );
    }
    if (newSets > 0 && points < openingPoints) {
      return (
        false,
        'The first meld must be worth at least $openingPoints points '
            '(this one is worth $points).',
      );
    }
    return (true, 'The first meld is valid');
  }

  static (bool, String) validateSet(TileSet rummikubSet, int index) {
    // Its place on the board, never its id: players read this message.
    final label = 'Set ${index + 1}';
    final tiles = rummikubSet.tiles;

    if (tiles.length < minSetSize) {
      return (
        false,
        '$label is invalid: a set must contain at least $minSetSize tiles '
            '(found ${tiles.length}).',
      );
    }

    if (rummikubSet.type == 'RUN') {
      return _validateRun(tiles, label);
    }
    if (rummikubSet.type == 'GROUP') {
      return _validateGroup(tiles, label);
    }

    final (runOk, runError) = _validateRun(tiles, label);
    if (runOk) return (true, '');
    final (groupOk, groupError) = _validateGroup(tiles, label);
    if (groupOk) return (true, '');
    return (
      false,
      '$label is invalid: tiles do not form a valid RUN or GROUP. '
          'RUN check: $runError GROUP check: $groupError',
    );
  }

  /// Labels a set RUN, GROUP, or INVALID from its tiles (run preferred if both).
  static TileSet classifySet(TileSet rummikubSet) {
    final tiles = rummikubSet.tiles;
    if (tiles.length < minSetSize) {
      return rummikubSet.copyWith(type: 'INVALID');
    }
    if (_validateRun(tiles, '').$1) {
      return rummikubSet.copyWith(type: 'RUN');
    }
    if (_validateGroup(tiles, '').$1) {
      return rummikubSet.copyWith(type: 'GROUP');
    }
    return rummikubSet.copyWith(type: 'INVALID');
  }

  static GameState classifyGameState(GameState state) {
    return state.copyWith(
      board: state.board.map(classifySet).toList(),
    );
  }

  static bool setTilesAreValid(List<Tile> tiles) {
    if (tiles.length < minSetSize) return false;
    return _validateRun(tiles, '').$1 || _validateGroup(tiles, '').$1;
  }

  /// [tiles] in the order in which they are a run, or null when they are none
  /// in any order. Jokers fill the gaps; one to spare goes on after the last
  /// tile, or in front of the first when the run already ends at
  /// [maxTileValue].
  static List<Tile>? runOrder(List<Tile> tiles) {
    final jokers = tiles.where(isJoker).toList();
    final naturals = tiles.where((tile) => !isJoker(tile)).toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    if (naturals.isEmpty) return null;
    final run = [naturals.first];
    for (final tile in naturals.skip(1)) {
      final gap = tile.value - naturals.first.value - run.length;
      if (gap < 0 || gap > jokers.length) return null;
      run
        ..addAll(jokers.take(gap))
        ..add(tile);
      jokers.removeRange(0, gap);
    }
    final room = math.max(0, maxTileValue - naturals.last.value);
    run
      ..addAll(jokers.take(room))
      ..insertAll(0, jokers.skip(room));
    if (run.length < minSetSize || !_validateRun(run, '').$1) return null;
    return run;
  }

  /// Cuts [tiles] (kept in order) into the fewest valid sets, or null when no
  /// cut works. A piece may read in either direction; it is returned in the
  /// direction that validates.
  static List<List<Tile>>? splitIntoValidSets(List<Tile> tiles) {
    final n = tiles.length;
    // best[end]: fewest valid sets covering tiles[0, end); cutAt[end]: where
    // the last of those sets starts.
    final best = List<int?>.filled(n + 1, null)..[0] = 0;
    final cutAt = List<int>.filled(n + 1, 0);
    for (var end = minSetSize; end <= n; end++) {
      for (var start = 0; start <= end - minSetSize; start++) {
        final before = best[start];
        if (before == null) continue;
        final piece = tiles.sublist(start, end);
        if (!setTilesAreValid(piece) &&
            !setTilesAreValid(piece.reversed.toList())) {
          continue;
        }
        if (best[end] == null || before + 1 < best[end]!) {
          best[end] = before + 1;
          cutAt[end] = start;
        }
      }
    }
    if (n == 0 || best[n] == null) return null;
    final pieces = <List<Tile>>[];
    for (var end = n; end > 0; end = cutAt[end]) {
      final piece = tiles.sublist(cutAt[end], end);
      pieces.insert(
        0,
        setTilesAreValid(piece) ? piece : piece.reversed.toList(),
      );
    }
    return pieces;
  }

  static (bool, String) _validateRun(List<Tile> tiles, String label) {
    if (tiles.length > maxTileValue) {
      return (
        false,
        '$label is not a valid RUN: a run cannot contain more than '
            '$maxTileValue tiles (found ${tiles.length}).',
      );
    }

    final naturalIndices = <int>[];
    for (var i = 0; i < tiles.length; i++) {
      if (!isJoker(tiles[i])) naturalIndices.add(i);
    }
    if (naturalIndices.isEmpty) return (true, '');

    final colors = {for (final i in naturalIndices) tiles[i].color};
    if (colors.length > 1) {
      final colorList = (colors.toList()..sort()).join(', ');
      return (
        false,
        '$label is not a valid RUN: all non-Joker tiles must be the same color '
            '(found $colorList).',
      );
    }

    final firstIndex = naturalIndices.first;
    final startValue = tiles[firstIndex].value - firstIndex;
    final endValue = startValue + tiles.length - 1;

    if (startValue < minTileValue || endValue > maxTileValue) {
      final outOfRange = startValue < minTileValue ? startValue : endValue;
      return (
        false,
        '$label is not a valid RUN: Joker placement would require a tile with '
            'value $outOfRange, which is outside the valid range '
            '$minTileValue-$maxTileValue.',
      );
    }

    for (final index in naturalIndices) {
      final expected = startValue + index;
      final actual = tiles[index].value;
      if (actual != expected) {
        return (
          false,
          '$label is not a valid RUN: values must be strictly consecutive '
              'in board order (expected $expected at position ${index + 1}, '
              'found $actual).',
        );
      }
    }

    return (true, '');
  }

  static (bool, String) _validateGroup(List<Tile> tiles, String label) {
    if (tiles.length > maxGroupSize) {
      return (
        false,
        '$label is not a valid GROUP: a group cannot contain more than '
            '$maxGroupSize tiles, one per color (found ${tiles.length}).',
      );
    }

    final naturals = tiles.where((tile) => !isJoker(tile)).toList();
    if (naturals.isEmpty) return (true, '');

    final values = {for (final tile in naturals) tile.value};
    if (values.length > 1) {
      final valueList = (values.toList()..sort()).join(', ');
      return (
        false,
        '$label is not a valid GROUP: all non-Joker tiles must have the same '
            'value (found $valueList).',
      );
    }

    final seenColors = <String>{};
    for (final tile in naturals) {
      if (seenColors.contains(tile.color)) {
        return (
          false,
          '$label is not a valid GROUP: colors must be strictly unique '
              '(duplicate ${tile.color}).',
        );
      }
      seenColors.add(tile.color);
    }

    return (true, '');
  }
}

/// The tiles that make a position impossible with one physical Rummikub set
/// (see [SetValidator.tileCountConflicts]).
class TileCountConflicts {
  const TileCountConflicts({this.copies = const {}, this.jokers = 0});

  static const none = TileCountConflicts();

  /// Copies found of each (color, value) that has too many.
  final Map<(String, int), int> copies;

  /// Jokers found when there are too many; 0 when they fit.
  final int jokers;

  bool get isEmpty => copies.isEmpty && jokers == 0;
  bool get isNotEmpty => !isEmpty;

  /// Whether [tile] is one of the tiles there are too many of.
  bool includes(Tile tile) => tile.color == 'JOKER'
      ? jokers > 0
      : copies.containsKey((tile.color, tile.value));
}

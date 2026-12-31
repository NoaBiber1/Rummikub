import '../logic/set_validator.dart';
import 'tile.dart';

const _colorOrder = ['BLACK', 'BLUE', 'RED', 'YELLOW'];

int _colorRank(Tile tile) {
  final rank = _colorOrder.indexOf(tile.color);
  return rank < 0 ? _colorOrder.length : rank;
}

/// Orders tiles by color (Black, Blue, Red, Yellow), then by value (1-13).
/// Jokers go last. Returns a new list.
List<Tile> sortTiles(Iterable<Tile> tiles) {
  final sorted = tiles.toList();
  sorted.sort((a, b) {
    final aJoker = a.color == 'JOKER';
    final bJoker = b.color == 'JOKER';
    if (aJoker != bJoker) return aJoker ? 1 : -1;
    final byColor = _colorRank(a).compareTo(_colorRank(b));
    return byColor != 0 ? byColor : a.value.compareTo(b.value);
  });
  return sorted;
}

/// Tiles a rack shelf takes before new tiles start the next one.
const kRackRowCapacity = 14;

/// Gives every rack tile a shelf. A tile keeps its own [Tile.rackRow], else
/// the one it had in [previous] (tile id -> row, so a solved rack keeps the
/// photo's layout); the rest fill the top shelf up to [kRackRowCapacity], then
/// the bottom one, and past that go to the shorter shelf, so a rack fuller than
/// a real one grows evenly. Returns a new list in the same order.
List<Tile> withRackRows(
  List<Tile> rack, {
  Map<String, int> previous = const {},
}) {
  int? known(Tile t) => t.rackRow ?? previous[t.id];
  final counts = [
    for (final row in [0, 1]) rack.where((t) => known(t) == row).length,
  ];
  final placed = <Tile>[];
  for (final tile in rack) {
    var row = known(tile);
    if (row == null) {
      final [top, bottom] = counts;
      row = top < kRackRowCapacity
          ? 0
          : bottom < kRackRowCapacity || bottom < top
              ? 1
              : 0;
      counts[row]++;
    }
    placed.add(tile.rackRow == row ? tile : tile.copyWith(rackRow: row));
  }
  return placed;
}

/// The rack's two shelves, top first, each in rack order. Tiles without a
/// shelf are placed as [withRackRows] would.
List<List<Tile>> splitRackRows(List<Tile> rack) {
  final placed = withRackRows(rack);
  return [
    for (final row in [0, 1]) placed.where((t) => t.rackRow == row).toList(),
  ];
}

/// Sorts a set's tiles. With a joker see [arrangeRun].
List<Tile> sortSetTiles(List<Tile> tiles) =>
    tiles.any((t) => t.color == 'JOKER') ? arrangeRun(tiles) : sortTiles(tiles);

/// Puts tiles that are a run in some order in that order, jokers in the gaps.
/// A valid set stays as it is, since a joker's position in it is meaningful,
/// and so do tiles that make no run in any order.
List<Tile> arrangeRun(List<Tile> tiles) => SetValidator.setTilesAreValid(tiles)
    ? tiles
    : SetValidator.runOrder(tiles) ?? tiles;

/// Orders tiles by value (1-13), then by color, so equal values (groups) lie
/// side by side. Jokers go last. Returns a new list.
List<Tile> sortTilesByValue(Iterable<Tile> tiles) {
  final sorted = tiles.toList();
  sorted.sort((a, b) {
    final aJoker = a.color == 'JOKER';
    final bJoker = b.color == 'JOKER';
    if (aJoker != bJoker) return aJoker ? 1 : -1;
    final byValue = a.value.compareTo(b.value);
    return byValue != 0 ? byValue : _colorRank(a).compareTo(_colorRank(b));
  });
  return sorted;
}

/// How many tiles of a [sorted] rack go on the top shelf: the break between
/// two colors ([byValue] false) or two values (true) nearest the middle,
/// with both shelves within [kRackRowCapacity] (for a rack fuller than a real
/// one: within two tiles of the middle); else the middle itself.
int rackShelfCut(List<Tile> sorted, {required bool byValue}) {
  final n = sorted.length;
  if (n <= 1) return n;
  Object key(Tile t) =>
      t.color == 'JOKER' ? 'JOKER' : (byValue ? t.value : t.color);
  final half = (n + 1) ~/ 2;
  final capacity = n > 2 * kRackRowCapacity ? half + 2 : kRackRowCapacity;
  bool fits(int cut) => cut <= capacity && n - cut <= capacity;
  int? best;
  for (var cut = 1; cut < n; cut++) {
    if (key(sorted[cut - 1]) == key(sorted[cut]) || !fits(cut)) continue;
    if (best == null || (cut - half).abs() < (best - half).abs()) best = cut;
  }
  // A break far from the middle leaves one shelf nearly bare: split evenly.
  if (best != null && (best - half).abs() <= n ~/ 4) return best;
  return half;
}

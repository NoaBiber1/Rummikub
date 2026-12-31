import 'package:flutter_test/flutter_test.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/models/tile_sorting.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';

Tile t(String color, int value, [String? id]) =>
    Tile(id: id, color: color, value: value);

String label(Tile tile) => '${tile.color}${tile.value}';

void main() {
  group('sortTiles', () {
    test('orders by color Black, Blue, Red, Yellow, then value, jokers last',
        () {
      final sorted = sortTiles([
        t('JOKER', 0),
        t('YELLOW', 2),
        t('RED', 9),
        t('BLUE', 13),
        t('BLACK', 5),
        t('RED', 1),
        t('BLACK', 1),
      ]);
      expect(sorted.map(label), [
        'BLACK1',
        'BLACK5',
        'BLUE13',
        'RED1',
        'RED9',
        'YELLOW2',
        'JOKER0',
      ]);
    });

    test('does not modify the input list', () {
      final input = [t('RED', 5), t('RED', 1)];
      sortTiles(input);
      expect(input.map(label), ['RED5', 'RED1']);
    });
  });

  group('sortSetTiles', () {
    test('sorts a set without jokers', () {
      expect(
        sortSetTiles([t('RED', 5), t('RED', 3), t('RED', 4)]).map(label),
        ['RED3', 'RED4', 'RED5'],
      );
    });

    // `J` is a joker, a number a red tile, and `b9` a blue 9.
    List<Tile> hand(String names) => [
          for (final name in names.split(' '))
            if (name == 'J')
              t('JOKER', 0)
            else if (name.startsWith('b'))
              t('BLUE', int.parse(name.substring(1)))
            else
              t('RED', int.parse(name)),
        ];
    String shown(List<Tile> tiles) => [
          for (final tile in tiles)
            tile.color == 'JOKER'
                ? 'J'
                : '${tile.color == 'BLUE' ? 'b' : ''}${tile.value}',
        ].join(' ');

    for (final (name, given, sorted) in [
      ('a joker fills the gap', '5 J 3', '3 J 5'),
      ('two jokers in one gap', 'J 7 J 4', '4 J J 7'),
      ('two jokers in two gaps', 'J J 7 5 3', '3 J 5 J 7'),
      ('one of two is to spare', '6 J 3 J 4', '3 4 J 6 J'),
      ('a joker to spare goes last', '7 J 5 6', '5 6 7 J'),
      ('or first, when a 13 is last', '13 J 11 12', 'J 11 12 13'),
    ]) {
      test('orders a run with a joker: $name', () {
        expect(shown(sortSetTiles(hand(given))), sorted);
      });
    }

    test('spare jokers lie on both sides when only one fits behind', () {
      expect(shown(sortSetTiles(hand('12 J 10 J 11'))), 'J 10 11 12 J');
    });

    test('leaves a joker where it makes the set valid', () {
      for (final valid in [
        '3 J 5',
        'J 4 5 6',
        '4 5 6 J',
        'J 11 12 13',
        '5 J J',
        'J J',
      ]) {
        expect(shown(sortSetTiles(hand(valid))), valid);
      }
      // A group has no order to put right.
      expect(shown(sortSetTiles(hand('9 J b9'))), '9 J b9');
    });

    test('leaves a set with a joker that is valid in no order', () {
      for (final invalid in [
        '9 J 3', // Too wide a gap.
        '5 J 4 4', // Twice the same tile.
        '6 J b5 4', // Two colors.
        '5 J', // Too short.
        'J 13 12 11 10 9 8 7 6 5 4 3 2 1', // No room for the joker.
      ]) {
        expect(shown(sortSetTiles(hand(invalid))), invalid);
      }
    });
  });

  group('GameProvider auto-sort', () {
    test('leaves the rack in detection order', () {
      final provider = GameProvider();
      provider.updateGameState(
        GameState(
          board: const [],
          rack: [t('YELLOW', 1), t('JOKER', 0), t('BLACK', 7), t('BLACK', 2)],
        ),
        fromVision: true,
      );
      expect(provider.gameState.rack.map(label),
          ['YELLOW1', 'JOKER0', 'BLACK7', 'BLACK2']);
    });

    test('a tile added, replaced or removed keeps its place on the rack', () {
      final provider = GameProvider();
      provider.updateRack([t('BLUE', 4, 'a'), t('RED', 8, 'b')]);

      provider.addTileToRack(t('BLACK', 12, 'c'));
      expect(provider.gameState.rack.map(label), ['BLUE4', 'RED8', 'BLACK12']);

      provider.replaceTile(
        provider.gameState.rack.firstWhere((x) => x.id == 'b'),
        t('BLACK', 1, 'b'),
      );
      expect(
          provider.gameState.rack.map(label), ['BLUE4', 'BLACK1', 'BLACK12']);

      provider.deleteTile(provider.gameState.rack.first);
      expect(provider.gameState.rack.map(label), ['BLACK1', 'BLACK12']);
    });

    test('sorts a set after a tile is edited or deleted', () {
      final provider = GameProvider();
      provider.updateBoard([
        TileSet(
          id: 's1',
          type: 'INVALID',
          tiles: [t('RED', 3, 'x'), t('RED', 4, 'y'), t('RED', 9, 'z')],
        ),
      ]);

      provider.replaceTile(
        provider.gameState.board.first.tiles.last,
        t('RED', 5, 'z'),
        setId: 's1',
      );
      expect(provider.gameState.board.first.tiles.map(label),
          ['RED3', 'RED4', 'RED5']);

      provider.replaceTile(
        provider.gameState.board.first.tiles.first,
        t('RED', 6, 'x'),
        setId: 's1',
      );
      expect(provider.gameState.board.first.tiles.map(label),
          ['RED4', 'RED5', 'RED6']);
      expect(provider.gameState.board.first.type, 'RUN');

      provider.deleteTile(provider.gameState.board.first.tiles.first,
          setId: 's1');
      expect(provider.gameState.board.first.tiles.map(label), ['RED5', 'RED6']);
    });

    test('puts a run with a joker in order after every kind of edit', () {
      TileSet red(String id, List<int> values) => TileSet(
            id: id,
            type: 'INVALID',
            tiles: [
              for (final v in values)
                v == 0 ? t('JOKER', 0, '$id-J') : t('RED', v, '$id-$v'),
            ],
          );
      GameProvider on(List<TileSet> board) =>
          GameProvider()..updateBoard(board);
      List<String> first(GameProvider p) =>
          [for (final tile in p.gameState.board.first.tiles) label(tile)];

      var p = on([
        red('a', [3, 4]),
        red('b', [0, 7, 6]),
      ]);
      p.mergeSets('b', 'a');
      expect(first(p), ['RED3', 'RED4', 'JOKER0', 'RED6', 'RED7']);
      expect(p.gameState.board.single.type, 'RUN');

      p = on([
        red('a', [3, 0, 9]),
      ]);
      p.replaceTile(p.gameState.board.first.tiles.last, t('RED', 1, 'a-9'),
          setId: 'a');
      expect(first(p), ['RED1', 'JOKER0', 'RED3']);

      p = on([
        red('a', [5, 0, 3, 9]),
      ]);
      p.deleteTile(p.gameState.board.first.tiles.last, setId: 'a');
      expect(first(p), ['RED3', 'JOKER0', 'RED5']);

      // A tile moved out, which leaves a run.
      p = on([
        red('a', [5, 0, 3, 9]),
      ]);
      p.moveTile(
        tileId: 'a-9',
        fromSetId: 'a',
        destination: TileDestination.newSet,
      );
      expect(first(p), ['RED3', 'JOKER0', 'RED5']);

      p = on([
        red('a', [5, 0, 3, 9, 10]),
      ]);
      p.splitSet('a', 3);
      expect(first(p), ['RED3', 'JOKER0', 'RED5']);
      expect(p.gameState.board, hasLength(2));

      // Let go on its own set, a tile of a run goes back to its place.
      p = on([
        red('a', [3, 0, 5, 6]),
      ]);
      final before = p.revision;
      p.moveTile(
        tileId: 'a-6',
        fromSetId: 'a',
        destination: TileDestination.insertIntoSet('a', 0),
      );
      expect(first(p), ['RED3', 'JOKER0', 'RED5', 'RED6']);
      expect(p.revision, before);
      p.undo();
      expect(p.gameState.board, isEmpty);
    });

    test('sorts a set when it is updated with an added tile', () {
      final provider = GameProvider();
      final set = TileSet(
        id: 's1',
        type: 'INVALID',
        tiles: [t('BLUE', 7), t('BLUE', 9)],
      );
      provider.updateBoard([set]);
      provider.updateSetOnBoard(
        's1',
        set.copyWith(tiles: [...set.tiles, t('BLUE', 8)]),
      );
      expect(provider.gameState.board.first.tiles.map(label),
          ['BLUE7', 'BLUE8', 'BLUE9']);
    });
  });
}

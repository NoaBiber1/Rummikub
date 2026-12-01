import 'package:flutter_test/flutter_test.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';

void main() {
  Tile tile(String id, String color, int value) =>
      Tile(id: id, color: color, value: value);

  /// Board: [before] (valid run), [merged] (run + group touching), [after].
  GameProvider boardWithMergedSet() {
    final provider = GameProvider();
    provider.updateGameState(
      GameState(
        board: [
          TileSet(
            id: 'before',
            type: 'INVALID',
            tiles: [
              tile('b1', 'BLACK', 1),
              tile('b2', 'BLACK', 2),
              tile('b3', 'BLACK', 3),
            ],
          ),
          TileSet(
            id: 'merged',
            type: 'INVALID',
            tiles: [
              tile('r1', 'RED', 1),
              tile('r2', 'RED', 2),
              tile('r3', 'RED', 3),
              tile('u5', 'BLUE', 5),
              tile('k5', 'BLACK', 5),
              tile('y5', 'YELLOW', 5),
            ],
          ),
          TileSet(
            id: 'after',
            type: 'INVALID',
            tiles: [tile('x9', 'YELLOW', 9)],
          ),
        ],
        rack: const [],
      ),
    );
    return provider;
  }

  List<List<String>> boardIds(GameProvider provider) => [
        for (final set in provider.gameState.board)
          [for (final t in set.tiles) t.id],
      ];

  test('splitSet cuts before the index and keeps the set in place', () {
    final provider = boardWithMergedSet();
    provider.splitSet('merged', 3);

    expect(boardIds(provider), [
      ['b1', 'b2', 'b3'],
      ['r1', 'r2', 'r3'],
      ['u5', 'k5', 'y5'],
      ['x9'],
    ]);
    final board = provider.gameState.board;
    expect(board[1].id, 'merged');
    expect(board[1].type, 'RUN');
    expect(board[2].type, 'GROUP');
  });

  test('splitSet ignores cuts at either end', () {
    final provider = boardWithMergedSet();
    provider.splitSet('merged', 0);
    provider.splitSet('merged', 6);

    expect(provider.gameState.board, hasLength(3));
  });

  test('splitting after tile i (index i + 1) keeps tile i on the left', () {
    final provider = boardWithMergedSet();
    // The UI's scissors on the first tile of `before`.
    provider.splitSet('before', 0 + 1);

    expect(boardIds(provider), [
      ['b1'],
      ['b2', 'b3'],
      ['r1', 'r2', 'r3', 'u5', 'k5', 'y5'],
      ['x9'],
    ]);
    final board = provider.gameState.board;
    expect(board[0].id, 'before');
    expect(board[1].id, isNot('before'));
    expect(board[1].type, 'INVALID');
  });

  group('mergeSets', () {
    GameProvider boardOf(List<TileSet> sets) =>
        GameProvider()..updateGameState(GameState(board: sets, rack: const []));

    TileSet set(String id, List<Tile> tiles) =>
        TileSet(id: id, type: 'INVALID', tiles: tiles);

    test('joins a set into another, sorted, and keeps its id', () {
      final provider = boardOf([
        set('a', [tile('r3', 'RED', 3), tile('r1', 'RED', 1)]),
        set('b', [tile('r2', 'RED', 2), tile('r4', 'RED', 4)]),
        set('c', [tile('x9', 'YELLOW', 9)]),
      ]);

      provider.mergeSets('b', 'a');

      expect(boardIds(provider), [
        ['r1', 'r2', 'r3', 'r4'],
        ['x9'],
      ]);
      expect(provider.gameState.board.map((s) => s.id), ['a', 'c']);
      expect(provider.gameState.board.first.type, 'RUN');
    });

    test('an illegal result comes out INVALID', () {
      final provider = boardOf([
        set('a', [tile('r1', 'RED', 1), tile('r2', 'RED', 2)]),
        set('b', [tile('u9', 'BLUE', 9)]),
      ]);

      provider.mergeSets('b', 'a');

      expect(boardIds(provider), [
        ['u9', 'r1', 'r2'],
      ]);
      expect(provider.gameState.board.single.type, 'INVALID');
    });

    test('does nothing for the same set or an unknown id', () {
      final provider = boardOf([
        set('a', [tile('r1', 'RED', 1)]),
        set('b', [tile('r2', 'RED', 2)]),
      ]);

      provider.mergeSets('b', 'b');
      provider.mergeSets('nope', 'b');
      provider.mergeSets('a', 'nope');

      expect(boardIds(provider), [
        ['r1'],
        ['r2'],
      ]);
    });

    test('an empty set is dropped and the target is left as it was', () {
      final provider = boardOf([
        // Deliberately unsorted: merging with nothing must not reorder it.
        set('a',
            [tile('r3', 'RED', 3), tile('r1', 'RED', 1), tile('r2', 'RED', 2)]),
        set('b', const []),
      ]);

      provider.mergeSets('b', 'a');

      expect(boardIds(provider), [
        ['r3', 'r1', 'r2'],
      ]);
    });

    test('an empty set takes the tiles of the one put on it', () {
      final provider = boardOf([
        set('a', const []),
        set('b', [tile('r3', 'RED', 3), tile('r1', 'RED', 1)]),
      ]);

      provider.mergeSets('b', 'a');

      expect(boardIds(provider), [
        ['r3', 'r1'],
      ]);
      expect(provider.gameState.board.single.id, 'a');
    });

    test('two empty sets leave a single empty set', () {
      final provider = boardOf([set('a', const []), set('b', const [])]);

      provider.mergeSets('b', 'a');

      expect(provider.gameState.board, hasLength(1));
      expect(provider.gameState.board.single.tiles, isEmpty);
      expect(provider.gameState.board.single.type, 'INVALID');
    });

    test('notifies listeners once', () {
      final provider = boardOf([
        set('a', [tile('r1', 'RED', 1)]),
        set('b', [tile('r2', 'RED', 2)]),
      ]);
      var notifications = 0;
      provider.addListener(() => notifications++);

      provider.mergeSets('b', 'a');

      expect(notifications, 1);
    });

    test('joins a set further down, or one above', () {
      final provider = boardOf([
        set('a', [tile('r4', 'RED', 4)]),
        set('b', [tile('x9', 'YELLOW', 9)]),
        set('c', [tile('r3', 'RED', 3), tile('r5', 'RED', 5)]),
      ]);

      provider.mergeSets('a', 'c');

      expect(boardIds(provider), [
        ['x9'],
        ['r3', 'r4', 'r5'],
      ]);
      expect(provider.correctionEdits, {'merge': 1});
    });
  });

  group('tails and whole sets', () {
    test('a tail pulled onto the table becomes a set at that spot', () {
      final provider = boardWithMergedSet();
      provider.moveTiles(
        tileIds: ['u5', 'k5', 'y5'],
        fromSetId: 'merged',
        destination: TileDestination.newSetAt(0),
      );

      expect(boardIds(provider), [
        ['u5', 'k5', 'y5'],
        ['b1', 'b2', 'b3'],
        ['r1', 'r2', 'r3'],
        ['x9'],
      ]);
      expect(provider.correctionEdits, {'split': 1});
    });

    test('a tail joins another set in one move', () {
      final provider = boardWithMergedSet();
      provider.moveTiles(
        tileIds: ['k5', 'y5'],
        fromSetId: 'merged',
        destination: TileDestination.insertIntoSet('after', 0),
      );

      expect(boardIds(provider).last, ['k5', 'y5', 'x9']);
      expect(provider.correctionEdits, {'move': 1});
    });

    test('all the tiles of a set put on the table move the set itself', () {
      final provider = boardWithMergedSet();
      provider.moveTile(
        tileId: 'x9',
        fromSetId: 'after',
        destination: TileDestination.newSetAt(0),
      );

      expect(
        provider.gameState.board.map((s) => s.id),
        ['after', 'before', 'merged'],
      );
    });

    test('moveSet reorders; putting a set back where it was is no edit', () {
      final provider = boardWithMergedSet();
      provider.moveSet('before', 1);
      expect(provider.correctionEdits, isEmpty);

      provider.moveSet('before', 3);
      expect(
        provider.gameState.board.map((s) => s.id),
        ['merged', 'after', 'before'],
      );
      expect(provider.correctionEdits, {'move_set': 1});
    });

    test('a removed tail leaves the rest; a removed last tile its set', () {
      final provider = boardWithMergedSet();
      provider.deleteTiles(['u5', 'k5', 'y5'], setId: 'merged');
      provider.deleteTiles(['x9'], setId: 'after');

      expect(boardIds(provider), [
        ['b1', 'b2', 'b3'],
        ['r1', 'r2', 'r3'],
      ]);
      expect(provider.correctionEdits, {'delete': 2});
    });

    test('a tile let go on its own set is no edit, unless a joker moves', () {
      final provider = GameProvider()
        ..updateGameState(GameState(board: [
          TileSet(id: 'j', type: 'INVALID', tiles: [
            tile('r4', 'RED', 4),
            tile('r5', 'RED', 5),
            tile('jk', 'JOKER', 0),
          ]),
        ], rack: const []));
      void drop(int index) => provider.moveTile(
            tileId: 'jk',
            fromSetId: 'j',
            destination: TileDestination.insertIntoSet('j', index),
          );

      drop(3);
      expect(provider.correctionEdits, isEmpty);
      drop(0);
      expect(boardIds(provider), [
        ['jk', 'r4', 'r5'],
      ]);
      expect(provider.correctionEdits, {'move': 1});
    });
  });

  test('autoSplitSet cuts a set into valid sets', () {
    final provider = boardWithMergedSet();

    expect(provider.autoSplitSet('merged'), isTrue);
    expect(boardIds(provider), [
      ['b1', 'b2', 'b3'],
      ['r1', 'r2', 'r3'],
      ['u5', 'k5', 'y5'],
      ['x9'],
    ]);
    expect(
      provider.gameState.board.map((s) => s.type),
      ['RUN', 'RUN', 'GROUP', 'INVALID'],
    );
  });

  test('autoSplitSet leaves a set that cannot be cut', () {
    final provider = boardWithMergedSet();

    expect(provider.autoSplitSet('after'), isFalse);
    expect(provider.autoSplitSet('before'), isFalse);
    expect(provider.gameState.board, hasLength(3));
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';

Tile tile(String id, String color, int value, {double? confidence}) =>
    Tile(id: id, color: color, value: value, confidence: confidence);

/// Set ids with their tile ids, in board order.
List<String> boardOf(GameProvider p) => [
      for (final set in p.gameState.board)
        '${set.id}:${set.tiles.map((t) => t.id).join(',')}',
    ];

List<String> rackOf(GameProvider p) =>
    [for (final t in p.gameState.rack) t.id];

GameState start() => GameState(
      board: [
        TileSet(id: 's1', type: 'RUN', tiles: [
          tile('r3', 'RED', 3),
          tile('r4', 'RED', 4),
          tile('r5', 'RED', 5),
        ]),
        TileSet(id: 's2', type: 'GROUP', tiles: [
          tile('b7', 'BLUE', 7),
          tile('k7', 'BLACK', 7),
          tile('y7', 'YELLOW', 7),
          tile('d7', 'RED', 7),
        ]),
      ],
      rack: [
        tile('y9', 'YELLOW', 9),
        tile('k2', 'BLACK', 2),
        tile('b1', 'BLUE', 1),
      ],
    );

GameProvider fresh() => GameProvider()..updateGameState(start());

void main() {
  test('a fresh game has nothing to undo', () {
    final p = fresh();
    expect(p.canUndo, isFalse);
    p.undo(); // A no-op, not an error.
    expect(boardOf(p), ['s1:r3,r4,r5', 's2:b7,k7,y7,d7']);
  });

  test('undo brings back a removed tile, in place', () {
    final p = fresh();
    p.deleteTiles(['r4'], setId: 's1');
    expect(boardOf(p).first, 's1:r3,r5');

    p.undo();

    expect(boardOf(p), ['s1:r3,r4,r5', 's2:b7,k7,y7,d7']);
    expect(rackOf(p), ['y9', 'k2', 'b1']);
    expect(p.canUndo, isFalse);
  });

  test('undo brings back a removed set and its place on the table', () {
    final p = fresh();
    p.pinSets({'s1': const Offset(10, 10), 's2': const Offset(200, 10)});
    p.removeSetFromBoard('s2');
    expect(p.setPosition('s2'), isNull);

    p.undo();

    expect(boardOf(p), ['s1:r3,r4,r5', 's2:b7,k7,y7,d7']);
    expect(p.setPosition('s2'), const Offset(200, 10));
  });

  test('undo brings back a cleared rack', () {
    final p = fresh();
    p.updateRack(const []);
    expect(p.gameState.rack, isEmpty);

    p.undo();

    expect(rackOf(p), ['y9', 'k2', 'b1']);
    expect(
      p.gameState.rack.map((t) => t.rackRow),
      everyElement(isNotNull),
    );
  });

  test('several undos walk back one edit at a time', () {
    final p = fresh();
    p.deleteTile(p.gameState.rack.first); // y9
    p.moveTile(
      tileId: 'k2',
      destination: TileDestination.insertIntoSet('s1', 0),
    );
    p.removeSetFromBoard('s2');

    p.undo();
    expect(boardOf(p), ['s1:k2,r3,r4,r5', 's2:b7,k7,y7,d7']);
    p.undo();
    expect(boardOf(p), ['s1:r3,r4,r5', 's2:b7,k7,y7,d7']);
    expect(rackOf(p), ['k2', 'b1']);
    p.undo();
    expect(rackOf(p), ['y9', 'k2', 'b1']);
    expect(p.canUndo, isFalse);
  });

  test('undo records nothing itself', () {
    final p = fresh();
    p.deleteTile(p.gameState.rack.first);
    p.undo();
    expect(p.canUndo, isFalse);
  });

  test('ending the game, or a new position, clears the history', () {
    final p = fresh()..deleteTile(start().rack.first);
    expect(p.canUndo, isTrue);
    p.endGame();
    expect(p.canUndo, isFalse);

    p
      ..updateGameState(start())
      ..deleteTile(start().rack.first)
      ..updateGameState(start(), fromVision: true);
    expect(p.canUndo, isFalse);

    p
      ..deleteTile(start().rack.first)
      ..beginManualEntry();
    expect(p.canUndo, isFalse);

    p
      ..addTileToRack(tile('n', 'RED', 1))
      ..beginArena(start());
    expect(p.canUndo, isFalse);
  });

  test('the history keeps the last historyLimit edits', () {
    final p = GameProvider()..updateGameState(GameState.empty());
    const edits = GameProvider.historyLimit + 10;
    for (var i = 0; i < edits; i++) {
      p.addTileToRack(tile('t$i', 'RED', i % 13 + 1));
    }
    var undone = 0;
    while (p.canUndo) {
      p.undo();
      undone++;
    }
    expect(undone, GameProvider.historyLimit);
    // The oldest edits stay: the rack goes back only as far as the cap.
    expect(p.gameState.rack, hasLength(edits - GameProvider.historyLimit));
  });

  test('snapshots are copies, not the live lists', () {
    final p = fresh();
    p.deleteTiles(['r4'], setId: 's1');
    p.deleteTiles(['r3'], setId: 's1');
    p.undo();
    p.undo();
    expect(boardOf(p), ['s1:r3,r4,r5', 's2:b7,k7,y7,d7']);
    // What undo restored cannot be changed behind the provider's back.
    expect(() => p.gameState.rack.add(tile('x', 'RED', 1)),
        throwsUnsupportedError);
  });

  test('undo after sortRack restores the rack order and shelves', () {
    final p = fresh();
    final before = [
      for (final t in p.gameState.rack) '${t.id}@${t.rackRow}',
    ];
    p.sortRack(byValue: false);
    expect(rackOf(p), isNot(['y9', 'k2', 'b1']));

    p.undo();

    expect([for (final t in p.gameState.rack) '${t.id}@${t.rackRow}'],
        before);
  });

  test('undo after placeSet puts the set back where it was', () {
    final p = fresh();
    p.pinSets({'s1': const Offset(10, 10), 's2': const Offset(200, 10)});
    expect(p.canUndo, isFalse, reason: 'pinning is not an edit');

    p.placeSet('s1', const Offset(400, 300));
    expect(p.setPosition('s1'), const Offset(400, 300));

    p.undo();

    expect(p.setPosition('s1'), const Offset(10, 10));
    expect(p.canUndo, isFalse, reason: 'one drop, one step');
  });

  test('undoing a tile edit restores the tile and its review state', () {
    final p = GameProvider()
      ..updateGameState(GameState(
        board: [],
        rack: [tile('u', 'RED', 6, confidence: 0.3)],
      ));
    final original = p.gameState.rack.single;
    expect(p.isUncertain(original), isTrue);

    p.replaceTile(original, original.copyWith(value: 9));
    expect(p.isUncertain(p.gameState.rack.single), isFalse);

    p.undo();

    final back = p.gameState.rack.single;
    expect(back.value, 6);
    expect(p.isUncertain(back), isTrue);
  });

  test('dropEmptySets records nothing', () {
    final p = GameProvider()
      ..updateGameState(GameState(board: [
        TileSet(id: 'e', type: 'INVALID', tiles: []),
        start().board.first,
      ], rack: const []));
    p.dropEmptySets();
    expect(p.canUndo, isFalse);
  });

  test('changing First meld records nothing', () {
    final p = fresh();
    p.firstMeld = false;
    p.firstMeld = true;
    expect(p.canUndo, isFalse);
  });

  test('undoing a Solve goes back to before it in one step, First meld too',
      () {
    final p = fresh();
    expect(p.firstMeld, isTrue);
    p.deleteTile(p.gameState.rack.last); // An edit before the solve: b1.

    GameState solution(List<String> played) {
      final rack = [
        for (final t in p.gameState.rack)
          if (!played.contains(t.id)) t,
      ];
      return GameState(board: [
        ...start().board,
        TileSet(id: 'new-${played.join()}', type: 'INVALID', tiles: [
          for (final t in p.gameState.rack)
            if (played.contains(t.id)) t,
        ]),
      ], rack: rack);
    }

    // What the correction screen and the results page do: the best move,
    // the player opened, then they look at the other moves.
    final best = solution(['y9', 'k2']);
    final second = solution(['y9']);
    final third = solution(['k2']);
    p.applySolution(best, first: true);
    p.firstMeld = false;
    p.applySolution(second);
    p.applySolution(third);
    expect(boardOf(p).last, 'new-k2:k2');

    p.undo();

    expect(boardOf(p), ['s1:r3,r4,r5', 's2:b7,k7,y7,d7']);
    expect(rackOf(p), ['y9', 'k2']);
    expect(p.firstMeld, isTrue);

    // The edit before the solve is still there to undo.
    expect(p.canUndo, isTrue);
    p.undo();
    expect(rackOf(p), ['y9', 'k2', 'b1']);
    expect(p.canUndo, isFalse);
  });

  test('undoing an ordinary edit keeps a First meld change made since', () {
    final p = fresh();
    p.deleteTile(p.gameState.rack.first);
    p.firstMeld = false;
    p.undo();
    expect(p.firstMeld, isFalse);
  });

  test('revision changes with every change to the position', () {
    final p = fresh();
    final r0 = p.revision;
    p.deleteTile(p.gameState.rack.first);
    final r1 = p.revision;
    p.undo();
    expect([r0 < r1, r1 < p.revision], [true, true]);
    final r2 = p.revision;
    p.firstMeld = false;
    expect(p.revision, r2, reason: 'not a change to the position');
  });
}

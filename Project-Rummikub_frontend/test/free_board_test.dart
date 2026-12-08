import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/widgets/free_board.dart';

Tile tile(String id, String color, int value) =>
    Tile(id: id, color: color, value: value);

void main() {
  const set = Size(200, 100);

  bool overlapping(List<Rect> rects) {
    for (var i = 0; i < rects.length; i++) {
      for (var j = i + 1; j < rects.length; j++) {
        if (rects[i].overlaps(rects[j])) return true;
      }
    }
    return false;
  }

  group('placeSets', () {
    test('sets nobody placed fill rows, each row centered', () {
      final rects = placeSets(
        sizes: [set, set, set],
        wanted: [null, null, null],
        width: 500,
      );
      // Two fit on a row (200 + 16 + 200), the third starts the next one.
      expect(rects[0].top, rects[1].top);
      expect(rects[2].top, greaterThan(rects[0].bottom));
      expect((rects[0].left - (500 - rects[1].right)).abs(), lessThan(0.01));
      expect(rects[2].center.dx, closeTo(250, 0.01));
      expect(overlapping(rects), isFalse);
    });

    test('a placed set lies exactly where it was put', () {
      final rects = placeSets(
        sizes: [set, set],
        wanted: [const Offset(300, 400), null],
        width: 1000,
      );
      expect(rects[0].topLeft, const Offset(300, 400));
      // The other takes the first free spot, from the top left.
      expect(rects[1].topLeft, Offset.zero);
    });

    test('a set put on top of another is nudged to the nearest free spot', () {
      final rects = placeSets(
        sizes: [set, set],
        wanted: [const Offset(100, 100), const Offset(150, 120)],
        width: 1000,
      );
      expect(rects[0].topLeft, const Offset(100, 100));
      expect(overlapping(rects), isFalse);
      expect(
          (rects[1].topLeft - const Offset(150, 120)).distance, lessThan(150));
    });

    test('a set past the edge is kept on the table', () {
      final rects = placeSets(
        sizes: [set],
        wanted: [const Offset(950, -40)],
        width: 1000,
      );
      expect(rects.single.topLeft, const Offset(800, 0));
    });

    test('many sets never overlap', () {
      final rects = placeSets(
        sizes: [for (var i = 0; i < 30; i++) Size(80.0 + i * 7 % 150, 90)],
        wanted: [
          for (var i = 0; i < 30; i++)
            i.isEven ? Offset(i * 23 % 600, i * 31 % 300) : null,
        ],
        width: 700,
      );
      expect(overlapping(rects), isFalse);
      for (final rect in rects) {
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(700.01));
      }
    });
  });

  group('GameProvider set positions', () {
    GameProvider withSets() => GameProvider()
      ..updateGameState(GameState(
        board: [
          TileSet(id: 'run', type: 'RUN', tiles: [
            tile('r1', 'RED', 1),
            tile('r2', 'RED', 2),
            tile('r3', 'RED', 3),
            tile('r4', 'RED', 4),
          ]),
          TileSet(id: 'g', type: 'INVALID', tiles: [tile('k9', 'BLACK', 9)]),
        ],
        rack: [tile('b5', 'BLUE', 5)],
      ));

    test('a tile put down on the table starts a set at that spot', () {
      final provider = withSets();
      provider.moveTile(
        tileId: 'b5',
        destination: TileDestination.newSetHere(const Offset(40, 300)),
      );
      final created = provider.gameState.board.last;
      expect(created.tiles.single.id, 'b5');
      expect(provider.setPosition(created.id), const Offset(40, 300));
    });

    test('a whole set put down moves there; the board order stays', () {
      final provider = withSets();
      provider.moveTiles(
        tileIds: ['k9'],
        fromSetId: 'g',
        destination: TileDestination.newSetHere(const Offset(500, 20)),
      );
      expect(provider.gameState.board.map((s) => s.id), ['run', 'g']);
      expect(provider.setPosition('g'), const Offset(500, 20));
      expect(provider.correctionEdits, {'move_set': 1});
    });

    test('pinning keeps every set where it lies; gone sets are forgotten', () {
      final provider = withSets();
      provider.pinSets({
        'run': const Offset(10, 10),
        'g': const Offset(400, 10),
        'nope': Offset.zero,
      });
      expect(provider.setPosition('run'), const Offset(10, 10));
      expect(provider.setPosition('nope'), isNull);

      provider.mergeSets('g', 'run');
      expect(provider.setPosition('g'), isNull);
      expect(provider.setPosition('run'), const Offset(10, 10));
    });

    test('a set cut from a placed one lies next to it', () {
      final provider = withSets();
      provider.placeSet('run', const Offset(50, 60));
      provider.splitSet('run', 2);
      final tail = provider.gameState.board[1];
      expect(tail.tiles.map((t) => t.id), ['r3', 'r4']);
      // Wanted where the set was: the board nudges it to the nearest spot.
      expect(provider.setPosition(tail.id), const Offset(50, 60));
    });

    test('a new photo or a new game starts a fresh table', () {
      final provider = withSets();
      provider.placeSet('run', const Offset(50, 60));
      provider.updateGameState(provider.gameState, fromVision: true);
      expect(provider.setPosition('run'), isNull);

      provider.placeSet('run', const Offset(50, 60));
      provider.endGame();
      expect(provider.setPosition('run'), isNull);
    });
  });
}

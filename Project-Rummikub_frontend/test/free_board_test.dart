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

    test('centering never pushes a set onto a taller one beside it', () {
      // A short set, a tall one right of it, and a third that fits under
      // the short one, beside the tall one: its top is not the row's top.
      final rects = placeSets(
        sizes: const [Size(100, 50), Size(100, 100), Size(100, 40)],
        wanted: [null, null, null],
        width: 300,
      );
      expect(rects[2].top, greaterThan(rects[0].top));
      expect(rects[2].top, lessThan(rects[1].bottom));
      expect(overlapping(rects), isFalse);
      // Still centered as a block: equal margins left and right.
      final left = rects.map((r) => r.left).reduce((a, b) => a < b ? a : b);
      final right = rects.map((r) => r.right).reduce((a, b) => a > b ? a : b);
      expect((left - (300 - right)).abs(), lessThan(0.01));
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

    test('with a height, a set let go below it is kept above it', () {
      final rects = placeSets(
        sizes: [set],
        wanted: [const Offset(300, 950)],
        width: 1000,
        height: 400,
      );
      expect(rects.single.topLeft, const Offset(300, 300));
    });

    test('with a height, scattered sets move together only to make room', () {
      // Room for four (two rows of two); three lie scattered.
      List<Rect> lay(List<Offset?> wanted) => placeSets(
            sizes: [for (final _ in wanted) set],
            wanted: wanted,
            width: 460,
            height: 230,
          );
      const scattered = [Offset(0, 60), Offset(250, 0), Offset(250, 125)];
      final three = lay(scattered);
      expect([for (final r in three) r.topLeft], scattered);

      final four = lay([...scattered, null]);
      expect(overlapping(four), isFalse);
      for (final rect in four) {
        expect(rect.bottom, lessThanOrEqualTo(230.01));
      }
    });

    test('a fresh table is spread over all of it, in even rows', () {
      List<Rect> lay(int count, double height) => placeSets(
            sizes: [for (var i = 0; i < count; i++) set],
            wanted: List.filled(count, null),
            width: 1000,
            height: height,
          );
      // Five would fill the first row and leave one alone in the second.
      final rects = lay(5, 420);
      expect(overlapping(rects), isFalse);
      final rows = <int, int>{};
      for (final rect in rects) {
        rows.update((rect.top + 6) ~/ 60, (n) => n + 1, ifAbsent: () => 1);
      }
      expect(rows.values.every((n) => n <= 3), isTrue);
      // Not bunched at the top.
      final top = rects.map((r) => r.top).reduce((a, b) => a < b ? a : b);
      final bottom =
          rects.map((r) => r.bottom).reduce((a, b) => a > b ? a : b);
      expect(top, inInclusiveRange(5, 100));
      expect(420 - bottom, inInclusiveRange(5, 100));

      // A full one still ends where the table does.
      final full = lay(12, 340);
      expect(overlapping(full), isFalse);
      for (final rect in full) {
        expect(rect.bottom, lessThanOrEqualTo(340.01));
        expect(rect.right, lessThanOrEqualTo(1000.01));
      }
    });

    test('a table too full for its height runs past it', () {
      final rects = placeSets(
        sizes: [set, set, set],
        wanted: [null, null, null],
        width: 210,
        height: 230,
      );
      expect(overlapping(rects), isFalse);
      expect(rects.last.bottom, greaterThan(230));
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

  group('arrangeSplit', () {
    const width = 1000.0;
    Rect r(double x, double y, double w, [double h = 100]) =>
        Rect.fromLTWH(x, y, w, h);

    /// Lays out set 's' cut into 's' and 't' of widths [head] and [tail].
    Map<String, Offset>? cut(
      Map<String, Rect> before, {
      double head = 150,
      double tail = 150,
      double tailHeight = 100,
      double width = width,
    }) =>
        arrangeSplit(
          split: SplitLayout('s', ['s', 't']),
          before: before,
          sizes: {
            for (final MapEntry(key: id, value: rect) in before.entries)
              if (id != 's') id: rect.size,
            's': Size(head, 100),
            't': Size(tail, tailHeight),
          },
          width: width,
        );

    test('with room in the row, nothing else moves', () {
      final spots = cut({
        'a': r(0, 0, 200),
        's': r(216, 0, 300),
        'b': r(700, 0, 200),
        'c': r(0, 116, 200),
      })!;
      expect(spots['s'], const Offset(216, 0));
      expect(spots['t'], const Offset(382, 0));
      expect(spots['a'], Offset.zero);
      expect(spots['b'], const Offset(700, 0));
      expect(spots['c'], const Offset(0, 116));
    });

    test('sets to the right move right only as far as needed', () {
      final spots = cut({
        'a': r(0, 0, 200),
        's': r(216, 0, 300),
        'b': r(532, 0, 200),
        'far': r(780, 0, 100),
      })!;
      expect(spots['t'], const Offset(382, 0));
      expect(spots['b'], const Offset(548, 0));
      // Already further apart than a gap: it stays.
      expect(spots['far'], const Offset(780, 0));
      expect(spots['a'], Offset.zero);
    });

    test('a row pushed past the edge moves left; nothing changes sides', () {
      final spots = cut(
        {
          'a': r(20, 0, 200),
          's': r(236, 0, 300),
          'b': r(552, 0, 200),
        },
        head: 160,
        tail: 160,
        width: 780,
      )!;
      expect(spots['a'], const Offset(12, 0));
      expect(spots['s'], const Offset(228, 0));
      expect(spots['t'], const Offset(404, 0));
      expect(spots['b'], const Offset(580, 0));
    });

    test(
        'a piece that does not fit goes under the first, the sets below '
        'move down together only if it is in their way', () {
      final before = {
        'a': r(0, 0, 200),
        's': r(216, 0, 300),
        'b': r(532, 0, 200),
        'c': r(216, 116, 200),
        'd': r(500, 116, 200),
        'e': r(0, 232, 200),
      };
      final spots = cut(before, head: 250, tail: 250, width: 760)!;
      expect(spots['a'], Offset.zero);
      expect(spots['s'], const Offset(216, 0));
      expect(spots['b'], const Offset(532, 0));
      expect(spots['t'], const Offset(216, 116));
      expect(spots['c'], const Offset(216, 232));
      expect(spots['d'], const Offset(500, 232));
      expect(spots['e'], const Offset(0, 348));

      // Nothing under the first piece: nothing moves down.
      final free = cut(
        {...before}
          ..remove('c')
          ..remove('d'),
        head: 250,
        tail: 250,
        width: 760,
      )!;
      expect(free['t'], const Offset(216, 116));
      expect(free['e'], const Offset(0, 232));
    });

    test('a piece taller than the set pushes the sets below down', () {
      final spots = cut(
        {
          's': r(0, 0, 300),
          'c': r(0, 116, 200),
        },
        tailHeight: 140,
      )!;
      expect(spots['t'], const Offset(166, 0));
      expect(spots['c'], const Offset(0, 156));
    });

    test('nothing tidy: the board places the pieces itself', () {
      expect(cut({'s': r(0, 0, 300)}, tail: 1200), isNull);
      // A set the board never laid out.
      expect(
        arrangeSplit(
          split: SplitLayout('s', ['s', 't']),
          before: {'s': r(0, 0, 300)},
          sizes: {
            's': const Size(150, 100),
            't': const Size(150, 100),
            'new': const Size(100, 100),
          },
          width: width,
        ),
        isNull,
      );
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

    test('a cut waits for the board to lay it out, then every set stays', () {
      final provider = withSets();
      provider.splitSet('run', 2);
      final split = provider.pendingSplit!;
      final tail = provider.gameState.board[1].id;
      expect(split.originId, 'run');
      expect(split.pieceIds, ['run', tail]);

      provider.placeSplit(split, {
        'run': const Offset(10, 0),
        tail: const Offset(120, 0),
        'g': const Offset(300, 0),
      });
      expect(provider.pendingSplit, isNull);
      expect(provider.setPosition(tail), const Offset(120, 0));
      expect(provider.setPosition('g'), const Offset(300, 0));

      // One edit: undo puts the uncut set back, laid out by the board.
      provider.undo();
      expect(provider.gameState.board, hasLength(2));
      expect(provider.setPosition('run'), isNull);
    });

    test('a cut not laid out before the next edit is dropped', () {
      final provider = withSets();
      provider.splitSet('run', 2);
      final split = provider.pendingSplit!;
      provider.mergeSets('g', 'run');
      expect(provider.pendingSplit, isNull);

      provider.placeSplit(split, {'run': const Offset(10, 0)});
      expect(provider.setPosition('run'), isNull);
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

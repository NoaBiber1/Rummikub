import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';
import 'package:rummikub_assistant/widgets/rummikub_tiles.dart';
import 'package:rummikub_assistant/widgets/table_set.dart';

final splitButton = find.byKey(const Key('split_set'));
final cutLine = find.byKey(const Key('cut_line'));

/// From one tile's left edge to the next one's.
double get pitch => TileView.sizeOf(TileLook.flat).width + 3;

void main() {
  Tile tile(String id, String color, int value) =>
      Tile(id: id, color: color, value: value);

  TileSet set(String type, List<Tile> tiles) =>
      TileSet(id: 'set', type: type, tiles: tiles);

  group('cutIndexAt', () {
    // The gap before tile k is at k * pitch - 1.5 from the first tile's left.
    test('snaps to the nearest gap', () {
      expect(cutIndexAt(2 * pitch - 1.5, 4), 2);
      expect(cutIndexAt(2 * pitch - 1.5 - pitch * 0.4, 4), 2);
      expect(cutIndexAt(2 * pitch - 1.5 + pitch * 0.4, 4), 2);
      expect(cutIndexAt(pitch - 1.5, 4), 1);
      expect(cutIndexAt(3 * pitch - 1.5, 4), 3);
    });

    test('the middle of a set cuts it in half, or one past half', () {
      double middle(int n) => (n * pitch - 3) / 2;
      expect(cutIndexAt(middle(2), 2), 1);
      expect(cutIndexAt(middle(4), 4), 2);
      expect(cutIndexAt(middle(3), 3), 2);
      expect(cutIndexAt(middle(5), 5), 3);
    });

    test('either end of the set is 0 or the tile count', () {
      expect(cutIndexAt(0, 4), 0);
      expect(cutIndexAt(4 * pitch - 3, 4), 4);
      expect(cutIndexAt(-50, 4), 0);
      expect(cutIndexAt(1000, 4), 4);
    });

    test('only a cut with tiles on both sides cuts', () {
      expect(cutsSet(0, 4), isFalse);
      expect(cutsSet(1, 4), isTrue);
      expect(cutsSet(3, 4), isTrue);
      expect(cutsSet(4, 4), isFalse);
    });
  });

  group('CorrectionScreen split', () {
    Future<GameProvider> pumpScreen(WidgetTester tester, TileSet board) async {
      final provider = GameProvider()
        ..updateGameState(GameState(board: [board], rack: const []));
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: provider,
          child: const MaterialApp(home: CorrectionScreen()),
        ),
      );
      return provider;
    }

    List<List<String>> boardIds(GameProvider provider) => [
          for (final s in provider.gameState.board)
            [for (final t in s.tiles) t.id],
        ];

    final four = [
      tile('a', 'BLACK', 10),
      tile('b', 'BLUE', 12),
      tile('c', 'RED', 6),
      tile('d', 'RED', 13),
    ];

    final five = [...four, tile('e', 'YELLOW', 9)];

    /// Holds Split down, slides it [by] and lets go.
    Future<void> slideSplit(WidgetTester tester, Offset by) async {
      final gesture = await tester.startGesture(tester.getCenter(splitButton));
      await tester.pump();
      await gesture.moveBy(by);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    testWidgets(
        'Split sits under the middle of the set, and nothing else '
        'cuts it', (tester) async {
      final provider = await pumpScreen(tester, set('INVALID', four));

      final first = tester.getRect(find.text('10'));
      final last = tester.getRect(find.text('13'));
      final split = tester.getRect(splitButton);
      expect(
          split.center.dx, closeTo((first.center.dx + last.center.dx) / 2, 4));
      expect(split.top, greaterThan(first.bottom));
      // No cut is marked until Split is pressed.
      expect(cutLine, findsNothing);
      expect(boardIds(provider), [
        ['a', 'b', 'c', 'd'],
      ]);
    });

    testWidgets('a click on Split cuts the set in the middle', (tester) async {
      final provider = await pumpScreen(tester, set('INVALID', four));

      await tester.tap(splitButton);
      await tester.pumpAndSettle();

      expect(boardIds(provider), [
        ['a', 'b'],
        ['c', 'd'],
      ]);
      expect(provider.correctionEdits, {'split': 1});
    });

    testWidgets(
        'pressing Split marks the cut and parts the tiles there, '
        'without resizing the set', (tester) async {
      final provider = await pumpScreen(tester, set('INVALID', four));
      final size = tester.getSize(find.byKey(const ValueKey('set')));
      final left = tester.getCenter(find.text('12')).dx;
      final right = tester.getCenter(find.text('6')).dx;

      final gesture = await tester.startGesture(tester.getCenter(splitButton));
      await tester.pump();

      expect(cutLine, findsOneWidget);
      // The line runs through the gap between the 12 and the 6.
      expect(tester.getCenter(cutLine).dx, closeTo((left + right) / 2, 3));
      expect(tester.getSize(find.byKey(const ValueKey('set'))), size);
      expect(tester.getCenter(find.text('12')).dx, lessThan(left));
      expect(tester.getCenter(find.text('6')).dx, greaterThan(right));

      // Taken away (here: cancelled) instead of let go, it cuts nothing.
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(cutLine, findsNothing);
      expect(boardIds(provider), hasLength(1));
      expect(provider.correctionEdits, isEmpty);
    });

    testWidgets('held, Split slides with the pointer and the cut follows it',
        (tester) async {
      final provider = await pumpScreen(tester, set('INVALID', five));
      final start = tester.getCenter(splitButton).dx;

      final gesture = await tester.startGesture(tester.getCenter(splitButton));
      await tester.pump();
      await gesture.moveBy(Offset(-pitch, 0));
      await tester.pump();

      expect(tester.getCenter(splitButton).dx, closeTo(start - pitch, 0.5));
      // Between the 12 and the 6.
      final line = tester.getCenter(cutLine).dx;
      final gapX = (tester.getRect(find.text('12')).center.dx +
              tester.getRect(find.text('6')).center.dx) /
          2;
      expect(line, closeTo(gapX, 3));

      await gesture.up();
      await tester.pumpAndSettle();
      expect(boardIds(provider), [
        ['a', 'b'],
        ['c', 'd', 'e'],
      ]);
    });

    testWidgets('Split stays within the set it cuts', (tester) async {
      await pumpScreen(tester, set('INVALID', four));
      final firstLeft = tester.getRect(find.text('10')).center.dx - pitch / 2;
      final lastRight = tester.getRect(find.text('13')).center.dx + pitch / 2;

      final gesture = await tester.startGesture(tester.getCenter(splitButton));
      await tester.pump();
      await gesture.moveBy(const Offset(600, 0));
      await tester.pump();
      expect(tester.getCenter(splitButton).dx, lessThanOrEqualTo(lastRight));

      await gesture.moveBy(const Offset(-1200, 0));
      await tester.pump();
      expect(tester.getCenter(splitButton).dx, greaterThanOrEqualTo(firstLeft));

      await gesture.cancel();
      await tester.pumpAndSettle();
    });

    testWidgets('let go at either end of the set, Split cuts nothing',
        (tester) async {
      final provider = await pumpScreen(tester, set('INVALID', four));

      await slideSplit(tester, const Offset(600, 0));
      await slideSplit(tester, const Offset(-600, 0));

      expect(boardIds(provider), [
        ['a', 'b', 'c', 'd'],
      ]);
      expect(provider.correctionEdits, isEmpty);
    });

    testWidgets('valid sets can be split too', (tester) async {
      final provider = await pumpScreen(
        tester,
        set('RUN', [
          tile('r1', 'RED', 1),
          tile('r2', 'RED', 2),
          tile('r3', 'RED', 3),
          tile('r4', 'RED', 4),
        ]),
      );

      await slideSplit(tester, Offset(-pitch, 0));

      expect(boardIds(provider), [
        ['r1'],
        ['r2', 'r3', 'r4'],
      ]);
    });

    testWidgets('a set of one tile has no Split', (tester) async {
      await pumpScreen(tester, set('INVALID', [tile('a', 'RED', 1)]));

      expect(splitButton, findsNothing);
    });

    testWidgets('Auto-split cuts a run and group apart', (tester) async {
      final provider = await pumpScreen(
        tester,
        set('INVALID', [
          tile('r1', 'RED', 1),
          tile('r2', 'RED', 2),
          tile('r3', 'RED', 3),
          tile('u5', 'BLUE', 5),
          tile('k5', 'BLACK', 5),
          tile('y5', 'YELLOW', 5),
        ]),
      );

      await tester.tap(find.text('Auto-split'));
      await tester.pump();

      expect(
        provider.gameState.board.map((s) => s.type),
        ['RUN', 'GROUP'],
      );
    });

    testWidgets('valid sets show no Auto-split', (tester) async {
      await pumpScreen(
        tester,
        set('RUN', [
          tile('r1', 'RED', 1),
          tile('r2', 'RED', 2),
          tile('r3', 'RED', 3),
        ]),
      );

      expect(find.text('Auto-split'), findsNothing);
    });
  });
}

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';
import 'package:rummikub_assistant/widgets/table_set.dart';

Finder seam(int i) => find.byKey(Key('set_seam_$i'));

TestGesture? _mouse;

/// Moves one mouse pointer (added on first use, removed after the test) over
/// [target]; a second pointer per test would trip the mouse tracker.
Future<void> hover(WidgetTester tester, Finder target) async {
  var mouse = _mouse;
  if (mouse == null) {
    final added = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await added.addPointer(location: Offset.zero);
    addTearDown(() async {
      await added.removePointer();
      _mouse = null;
    });
    mouse = _mouse = added;
  }
  await mouse.moveTo(tester.getCenter(target));
  // A seam takes the pointer only once its set is hovered: one frame each.
  await tester.pump();
  await tester.pump();
}

void main() {
  Tile tile(String id, String color, int value) =>
      Tile(id: id, color: color, value: value);

  TileSet set(String type, List<Tile> tiles) =>
      TileSet(id: 'set', type: type, tiles: tiles);

  test('canSplitAfter allows every tile except the last', () {
    expect(canSplitAfter(0, 3), isTrue);
    expect(canSplitAfter(1, 3), isTrue);
    expect(canSplitAfter(2, 3), isFalse);
    // A single tile has nothing to move right.
    expect(canSplitAfter(0, 1), isFalse);
    expect(canSplitAfter(0, 0), isFalse);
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

    final five = [
      tile('a', 'BLACK', 10),
      tile('b', 'BLUE', 12),
      tile('c', 'RED', 6),
      tile('d', 'RED', 13),
      tile('e', 'YELLOW', 9),
    ];

    testWidgets('a click between two tiles cuts the set there', (tester) async {
      final provider = await pumpScreen(tester, set('INVALID', five));

      expect(find.text('Auto-split'), findsNothing);
      // One seam between each pair, none after the last tile.
      expect(seam(3), findsOneWidget);
      expect(seam(4), findsNothing);
      expect(find.byIcon(Icons.content_cut), findsNothing);

      await hover(tester, seam(2));
      expect(find.byIcon(Icons.content_cut), findsOneWidget);
      await tester.tap(seam(2));
      await tester.pump();

      expect(boardIds(provider), [
        ['a', 'b', 'c'],
        ['d', 'e'],
      ]);
      expect(provider.correctionEdits, {'split': 1});
    });

    testWidgets('the tiles part at a hovered seam without resizing the set',
        (tester) async {
      await pumpScreen(tester, set('INVALID', five));
      final size = tester.getSize(find.byKey(const ValueKey('set')));
      final left = tester.getCenter(find.text('6')).dx;
      final right = tester.getCenter(find.text('13')).dx;

      await hover(tester, seam(2));

      expect(tester.getSize(find.byKey(const ValueKey('set'))), size);
      expect(tester.getCenter(find.text('6')).dx, lessThan(left));
      expect(tester.getCenter(find.text('13')).dx, greaterThan(right));
    });

    testWidgets('a tap between tiles of a set not in hand does not cut it',
        (tester) async {
      // Touch screens cannot hover: a stray tap must not split anything.
      final provider = await pumpScreen(tester, set('INVALID', five));

      await tester.tap(seam(2), warnIfMissed: false);
      await tester.pump();

      expect(provider.gameState.board, hasLength(1));
    });

    testWidgets('pulling the tail away onto the table splits the set',
        (tester) async {
      final provider = await pumpScreen(tester, set('INVALID', five));
      await hover(tester, seam(1));

      final gesture = await tester.startGesture(tester.getCenter(seam(1)));
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(360, 120));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(boardIds(provider), [
        ['a', 'b'],
        ['c', 'd', 'e'],
      ]);
      expect(provider.correctionEdits, {'split': 1});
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

      await hover(tester, seam(1));
      await tester.tap(seam(1));
      await tester.pump();

      expect(boardIds(provider), [
        ['r1', 'r2'],
        ['r3', 'r4'],
      ]);
    });

    testWidgets(
        'a set with a tile in hand can be cut by touch, which clears '
        'the hand', (tester) async {
      final provider = await pumpScreen(
        tester,
        set('INVALID', [
          tile('a', 'RED', 1),
          tile('b', 'RED', 2),
          tile('c', 'RED', 3),
        ]),
      );

      await tester.tap(find.text('2'));
      await tester.pump();
      expect(find.byIcon(Icons.content_cut), findsNWidgets(2));

      await tester.tap(seam(1));
      await tester.pump();

      expect(boardIds(provider), [
        ['a', 'b'],
        ['c'],
      ]);
      expect(find.byKey(const Key('tile_edit')), findsNothing);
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

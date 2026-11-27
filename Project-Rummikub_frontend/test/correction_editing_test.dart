import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';
import 'package:rummikub_assistant/widgets/table_set.dart';

Tile tile(String id, String color, int value) =>
    Tile(id: id, color: color, value: value);

Future<GameProvider> pumpScreen(
  WidgetTester tester, {
  List<TileSet> board = const [],
  List<Tile> rack = const [],
}) async {
  tester.view.physicalSize = const Size(1600, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final provider = GameProvider()
    ..updateGameState(GameState(board: board, rack: rack));
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: provider,
      child: const MaterialApp(home: CorrectionScreen()),
    ),
  );
  return provider;
}

List<List<String>> boardIds(GameProvider provider) => [
      for (final set in provider.gameState.board)
        [for (final t in set.tiles) t.id],
    ];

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
  await tester.pump();
}

/// Drags [from] onto [to] the way a finger does: press and hold (touch
/// screens start a tile drag with a long press), then move and let go.
Future<void> dragTo(WidgetTester tester, Finder from, Finder to) async {
  final gesture = await tester.startGesture(tester.getCenter(from));
  await tester.pump(const Duration(milliseconds: 600));
  await gesture.moveBy(const Offset(0, -24));
  await tester.pump();
  await gesture.moveTo(tester.getCenter(to));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

Finder setOf(String value) =>
    find.ancestor(of: find.text(value), matching: find.byType(TableSet));

void main() {
  final run = TileSet(
    id: 'run',
    type: 'RUN',
    tiles: [
      tile('r4', 'RED', 4),
      tile('r5', 'RED', 5),
      tile('r6', 'RED', 6),
    ],
  );

  group('tile in hand', () {
    testWidgets('no + slots with nothing selected', (tester) async {
      await pumpScreen(tester, board: [run], rack: [tile('r3', 'RED', 3)]);

      expect(find.byType(TableSet), findsOneWidget);
      expect(find.byKey(const Key('set_move_here')), findsNothing);
      expect(find.byKey(const Key('rack_move_here')), findsNothing);
    });

    testWidgets('a rack tile in hand gets a slot in every set, not the rack',
        (tester) async {
      await pumpScreen(tester, board: [run], rack: [tile('r3', 'RED', 3)]);

      await tester.tap(find.text('3'));
      await tester.pump();

      expect(find.byKey(const Key('set_move_here')), findsOneWidget);
      expect(find.byKey(const Key('rack_move_here')), findsNothing);
    });

    testWidgets('selecting a set tile shows its actions and the rack slot',
        (tester) async {
      await pumpScreen(tester, board: [run]);

      await tester.tap(find.text('5'));
      await tester.pump();

      expect(find.byKey(const Key('tile_edit')), findsOneWidget);
      expect(find.byKey(const Key('tile_delete')), findsOneWidget);
      expect(find.byKey(const Key('tile_split')), findsOneWidget);
      expect(find.byKey(const Key('rack_move_here')), findsOneWidget);
      // Its own set has no slot: the tile is already there.
      expect(find.byKey(const Key('set_move_here')), findsNothing);
    });
  });

  group('New set spot', () {
    testWidgets('adds an empty set at the end without a selection',
        (tester) async {
      final provider = await pumpScreen(tester, board: [run]);

      await tester.tap(find.byKey(const Key('add_set')));
      await tester.pump();

      final board = provider.gameState.board;
      expect(board, hasLength(2));
      expect(board.last.tiles, isEmpty);
      expect(board.last.type, 'INVALID');
      expect(find.text('Empty set'), findsOneWidget);
    });

    testWidgets('works on an empty board and can add several', (tester) async {
      final provider = await pumpScreen(tester);

      await tester.tap(find.byKey(const Key('add_set')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('add_set')));
      await tester.pump();

      expect(provider.gameState.board, hasLength(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('puts the tile in hand into a new set', (tester) async {
      final provider =
          await pumpScreen(tester, board: [run], rack: [tile('k9', 'BLACK', 9)]);

      await tester.tap(find.text('9'));
      await tester.pump();
      await tester.tap(find.byKey(const Key('add_set')));
      await tester.pump();

      expect(boardIds(provider), [
        ['r4', 'r5', 'r6'],
        ['k9'],
      ]);
      expect(provider.gameState.rack, isEmpty);
    });

    testWidgets('an empty set can be filled from the deck or deleted',
        (tester) async {
      final provider = await pumpScreen(tester);
      await tester.tap(find.byKey(const Key('add_set')));
      await tester.pump();

      await tester.tap(find.byKey(const Key('deck')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('deck_color_BLUE')));
      await tester.pump();
      for (final value in [1, 2, 3]) {
        await tester.tap(find.byKey(Key('deck_tile_BLUE_$value')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('set_move_here')));
        await tester.pump();
      }

      expect(provider.gameState.board.single.tiles, hasLength(3));
      expect(provider.gameState.board.single.type, 'RUN');

      await tester.tap(find.byKey(const Key('add_set')));
      await tester.pump();
      expect(provider.gameState.board, hasLength(2));
      await hover(tester, find.text('Empty set'));
      await tester.tap(find.byKey(const Key('set_delete')));
      await tester.pump();
      expect(provider.gameState.board, hasLength(1));
    });

    testWidgets('an empty set blocks Solve until it is filled or deleted',
        (tester) async {
      await pumpScreen(tester, board: [run]);
      await tester.tap(find.byKey(const Key('add_set')));
      await tester.pump();

      final solve = find.widgetWithText(FloatingActionButton, 'Solve');
      expect(tester.widget<FloatingActionButton>(solve).onPressed, isNull);
      expect(find.textContaining('at least 3 tiles'), findsOneWidget);
    });
  });

  group('Set tools', () {
    final a = TileSet(
      id: 'a',
      type: 'INVALID',
      tiles: [tile('r3', 'RED', 3), tile('r1', 'RED', 1)],
    );
    final b = TileSet(
      id: 'b',
      type: 'INVALID',
      tiles: [tile('r2', 'RED', 2), tile('r4', 'RED', 4)],
    );
    final c = TileSet(id: 'c', type: 'INVALID', tiles: [tile('x9', 'BLUE', 9)]);

    testWidgets('show only on the hovered set', (tester) async {
      await pumpScreen(tester, board: [a, b, c]);
      expect(find.byKey(const Key('set_delete')), findsNothing);

      await hover(tester, find.text('1'));
      expect(find.byKey(const Key('set_delete')), findsOneWidget);
      expect(find.byTooltip('Unite with the next set'), findsOneWidget);
    });

    testWidgets('the last set has no unite button', (tester) async {
      await pumpScreen(tester, board: [a, b, c]);

      await hover(tester, find.text('9'));

      expect(find.byKey(const Key('set_delete')), findsOneWidget);
      expect(find.byKey(const Key('set_unite')), findsNothing);
    });

    testWidgets('unite joins a set with the next and leaves the rest alone',
        (tester) async {
      final provider = await pumpScreen(tester, board: [a, b, c]);

      await hover(tester, find.text('1'));
      await tester.tap(find.byKey(const Key('set_unite')));
      await tester.pump();

      expect(boardIds(provider), [
        ['r1', 'r2', 'r3', 'r4'],
        ['x9'],
      ]);
      expect(provider.gameState.board.first.id, 'a');
      expect(provider.gameState.board.first.type, 'RUN');
    });

    testWidgets('unite clears the tile selection', (tester) async {
      await pumpScreen(tester, board: [a, b], rack: [tile('k8', 'BLACK', 8)]);
      await tester.tap(find.text('8'));
      await tester.pump();
      expect(find.byKey(const Key('set_move_here')), findsNWidgets(2));

      await hover(tester, find.text('1'));
      await tester.tap(find.byKey(const Key('set_unite')));
      await tester.pump();

      expect(find.byKey(const Key('set_move_here')), findsNothing);
    });

    testWidgets('an invalid set says so, a valid one does not',
        (tester) async {
      await pumpScreen(tester, board: [run, c]);

      expect(find.text('Not a valid set'), findsOneWidget);
      await hover(tester, find.text('5'));
      expect(find.text('Run'), findsOneWidget);
    });
  });

  group('tap-to-move', () {
    testWidgets('moves a rack tile into a set, in order, and clears selection',
        (tester) async {
      final provider =
          await pumpScreen(tester, board: [run], rack: [tile('r3', 'RED', 3)]);

      await tester.tap(find.text('3'));
      await tester.pump();
      await tester.tap(find.byKey(const Key('set_move_here')));
      await tester.pump();

      expect(boardIds(provider), [
        ['r3', 'r4', 'r5', 'r6'],
      ]);
      expect(provider.gameState.board.single.type, 'RUN');
      expect(provider.gameState.rack, isEmpty);
      expect(find.byKey(const Key('set_move_here')), findsNothing);
    });

    testWidgets('moves a tile from one set to another', (tester) async {
      final other = TileSet(
        id: 'other',
        type: 'INVALID',
        tiles: [tile('b1', 'BLUE', 1), tile('b2', 'BLUE', 2)],
      );
      final provider = await pumpScreen(tester, board: [run, other]);

      await tester.tap(find.text('6'));
      await tester.pump();
      await tester.tap(find.byKey(const Key('set_move_here')));
      await tester.pump();

      expect(boardIds(provider), [
        ['r4', 'r5'],
        ['b1', 'b2', 'r6'],
      ]);
    });

    testWidgets('a set tile goes back to the rack, at the end, unsorted',
        (tester) async {
      final provider = await pumpScreen(
        tester,
        board: [run],
        rack: [tile('y9', 'YELLOW', 9), tile('k2', 'BLACK', 2)],
      );

      await tester.tap(find.text('6'));
      await tester.pump();
      await tester.tap(find.byKey(const Key('rack_move_here')));
      await tester.pump();

      expect(provider.gameState.rack.map((t) => t.id), ['y9', 'k2', 'r6']);
      expect(boardIds(provider), [
        ['r4', 'r5'],
      ]);
    });

    testWidgets('tapping a tile never opens Edit; a second tap deselects',
        (tester) async {
      await pumpScreen(tester, board: [run], rack: [tile('r3', 'RED', 3)]);

      for (final value in ['5', '3']) {
        await tester.tap(find.text(value));
        await tester.pumpAndSettle();
        expect(find.text('Edit tile'), findsNothing);
        expect(find.byKey(const Key('tile_edit')), findsOneWidget);

        await tester.tap(find.text(value));
        await tester.pumpAndSettle();
        expect(find.text('Edit tile'), findsNothing);
        expect(find.byKey(const Key('tile_edit')), findsNothing);
        expect(find.byKey(const Key('set_move_here')), findsNothing);
      }
    });

    testWidgets('the tile\'s Edit button still opens the dialog',
        (tester) async {
      await pumpScreen(tester, board: [run]);

      await tester.tap(find.text('5'));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tile_edit')));
      await tester.pumpAndSettle();

      expect(find.text('Edit tile'), findsOneWidget);
    });

    testWidgets('the hint follows what is in hand', (tester) async {
      await pumpScreen(tester, board: [run]);
      expect(find.textContaining('Drag tiles between sets'), findsOneWidget);

      await tester.tap(find.text('5'));
      await tester.pump();
      expect(find.textContaining('to place the tile'), findsOneWidget);
    });
  });

  group('drag and drop', () {
    final other = TileSet(
      id: 'other',
      type: 'INVALID',
      tiles: [tile('b1', 'BLUE', 1), tile('b2', 'BLUE', 2)],
    );

    testWidgets('a rack tile dropped on a set joins it in order',
        (tester) async {
      final provider =
          await pumpScreen(tester, board: [run], rack: [tile('r7', 'RED', 7)]);

      await dragTo(tester, find.text('7'), find.text('5'));

      expect(boardIds(provider), [
        ['r4', 'r5', 'r6', 'r7'],
      ]);
      expect(provider.gameState.rack, isEmpty);
      expect(provider.correctionEdits, {'move': 1});
    });

    testWidgets('a tile moves between sets', (tester) async {
      final provider = await pumpScreen(tester, board: [run, other]);

      await dragTo(tester, find.text('6'), setOf('1'));

      expect(boardIds(provider), [
        ['r4', 'r5'],
        ['b1', 'b2', 'r6'],
      ]);
    });

    testWidgets('dropping a tile back on its own set changes nothing',
        (tester) async {
      final provider = await pumpScreen(tester, board: [run]);

      await dragTo(tester, find.text('6'), find.text('4'));

      expect(boardIds(provider), [
        ['r4', 'r5', 'r6'],
      ]);
      expect(provider.correctionEdits, isEmpty);
    });

    testWidgets('a set tile dropped on the rack goes to its end',
        (tester) async {
      final provider =
          await pumpScreen(tester, board: [run], rack: [tile('k2', 'BLACK', 2)]);

      await dragTo(tester, find.text('6'), find.byKey(const Key('rack_tiles')));

      expect(provider.gameState.rack.map((t) => t.id), ['k2', 'r6']);
      expect(boardIds(provider), [
        ['r4', 'r5'],
      ]);
    });

    testWidgets('a tile dropped on New set starts one', (tester) async {
      final provider = await pumpScreen(tester, board: [run, other]);

      await dragTo(tester, find.text('2'), find.byKey(const Key('add_set')));

      expect(boardIds(provider), [
        ['r4', 'r5', 'r6'],
        ['b1'],
        ['b2'],
      ]);
    });

    testWidgets('a tile dropped on the deck is removed', (tester) async {
      final provider =
          await pumpScreen(tester, board: [run], rack: [tile('k2', 'BLACK', 2)]);

      await dragTo(tester, find.text('2'), find.byKey(const Key('deck')));

      expect(provider.gameState.rack, isEmpty);
      expect(provider.correctionEdits, {'delete': 1});
    });

    testWidgets('a deck tile dropped on a set is added there', (tester) async {
      final provider = await pumpScreen(tester, board: [run]);

      await tester.tap(find.byKey(const Key('deck')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('deck_color_RED')));
      await tester.pump();
      await dragTo(
        tester,
        find.byKey(const Key('deck_tile_RED_3')),
        find.byType(TableSet),
      );

      final set = provider.gameState.board.single;
      expect(set.tiles.map((t) => t.value), [3, 4, 5, 6]);
      expect(set.type, 'RUN');
      expect(provider.correctionEdits, {'add': 1});
    });
  });
}

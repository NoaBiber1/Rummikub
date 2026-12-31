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
Future<void> dragTo(WidgetTester tester, Finder from, Finder to) =>
    dragToPoint(tester, from, tester.getCenter(to));

Future<void> dragToPoint(WidgetTester tester, Finder from, Offset to) async {
  final gesture = await tester.startGesture(tester.getCenter(from));
  await tester.pump(const Duration(milliseconds: 600));
  await gesture.moveBy(const Offset(0, -24));
  await tester.pump();
  await gesture.moveTo(to);
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

Finder handleOf(String value) => find.descendant(
      of: setOf(value),
      matching: find.byKey(const Key('set_handle')),
    );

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

  group('tapping', () {
    testWidgets('a tap on a tile only shows its pencil; nothing is held',
        (tester) async {
      final provider =
          await pumpScreen(tester, board: [run], rack: [tile('r3', 'RED', 3)]);

      for (final value in ['5', '3']) {
        await tester.tap(find.text(value));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('tile_picker')), findsNothing);
        expect(find.byKey(const Key('tile_edit')), findsOneWidget);

        await tester.tap(find.text(value));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('tile_edit')), findsNothing);
      }
      expect(boardIds(provider), [
        ['r4', 'r5', 'r6'],
      ]);
      expect(provider.gameState.rack.map((t) => t.id), ['r3']);
      expect(provider.correctionEdits, isEmpty);
    });

    testWidgets("the tile's pencil opens the picker", (tester) async {
      await pumpScreen(tester, board: [run]);

      await tester.tap(find.text('5'));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tile_edit')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('tile_picker')), findsOneWidget);
    });

    testWidgets('there is no New set spot, + slot or scissors', (tester) async {
      await pumpScreen(tester, board: [run], rack: [tile('r3', 'RED', 3)]);
      await tester.tap(find.text('3'));
      await tester.pump();

      expect(find.byKey(const Key('add_set')), findsNothing);
      expect(find.byKey(const Key('set_move_here')), findsNothing);
      expect(find.byKey(const Key('rack_move_here')), findsNothing);
      // The only scissors are on the set's Split button; no cut is marked.
      expect(
        find.byIcon(Icons.content_cut),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('split_set')),
          matching: find.byIcon(Icons.content_cut),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('cut_line')), findsNothing);
    });

    testWidgets("tapping a set's label does nothing", (tester) async {
      final provider = await pumpScreen(tester, board: [run]);

      await tester.tap(handleOf('5'));
      await tester.pump();

      expect(boardIds(provider), [
        ['r4', 'r5', 'r6'],
      ]);
      expect(provider.correctionEdits, isEmpty);
    });
  });

  group('the bare table', () {
    testWidgets('an empty table says where to start', (tester) async {
      await pumpScreen(tester, rack: [tile('k9', 'BLACK', 9)]);
      expect(find.byKey(const ValueKey('empty-table')), findsOneWidget);
    });

    testWidgets('a tile let go on the table starts a set right there',
        (tester) async {
      final provider = await pumpScreen(tester, rack: [tile('k9', 'BLACK', 9)]);
      const spot = Offset(500, 400);

      await dragToPoint(tester, find.text('9'), spot);

      expect(boardIds(provider), [
        ['k9'],
      ]);
      expect(provider.gameState.rack, isEmpty);
      expect((tester.getCenter(find.text('9')) - spot).distance, lessThan(12));
    });

    testWidgets('sets lie where they were put and stay there', (tester) async {
      final provider = await pumpScreen(
        tester,
        rack: [
          tile('k9', 'BLACK', 9),
          tile('b2', 'BLUE', 2),
          tile('k10', 'BLACK', 10),
        ],
      );

      await dragToPoint(tester, find.text('9'), const Offset(300, 450));
      await dragToPoint(tester, find.text('2'), const Offset(1100, 300));
      final blue = tester.getRect(setOf('2'));
      expect(blue.center.dx, greaterThan(tester.getRect(setOf('9')).right));

      // A tile added to the other set moves nothing on the table.
      await dragTo(tester, find.text('10'), setOf('9'));

      expect(boardIds(provider), [
        ['k9', 'k10'],
        ['b2'],
      ]);
      expect(tester.getRect(setOf('2')), blue);
    });

    testWidgets('a deck tile let go on the table starts a set', (tester) async {
      final provider = await pumpScreen(tester);
      await tester.tap(find.byKey(const Key('deck')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('deck_color_BLUE')));
      await tester.pump();

      await dragToPoint(
        tester,
        find.byKey(const Key('deck_tile_BLUE_7')),
        const Offset(800, 700),
      );

      expect(provider.gameState.board.single.tiles.single.value, 7);
      expect(provider.correctionEdits, {'add': 1});
    });

    testWidgets('Solve with an invalid set says why, and does not solve',
        (tester) async {
      final provider = await pumpScreen(tester, board: [
        TileSet(id: 'c', type: 'INVALID', tiles: [tile('x9', 'BLUE', 9)]),
      ]);
      // Nothing nags while the table is being arranged.
      expect(find.textContaining('a run'), findsNothing);

      await tester.tap(find.widgetWithText(FloatingActionButton, 'Solve'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('problems-dialog')), findsOneWidget);
      expect(find.textContaining("isn't a run or a group"), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('problems-ok')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('problems-dialog')), findsNothing);
      expect(provider.gameState.board.single.id, 'c');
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

    testWidgets('hovering a set does not change its size', (tester) async {
      // A wider set reflows the board, slides out from under the pointer,
      // hides its tools and slides back: the set jumps between rows.
      await pumpScreen(tester, board: [a, b, c]);
      Size sizeOf(String id) => tester.getSize(find.byKey(ValueKey(id)));

      for (final (id, value) in [('c', '9'), ('a', '1')]) {
        final before = sizeOf(id);
        await hover(tester, find.text(value));
        expect(sizeOf(id), before);
      }
    });

    testWidgets('a set dragged onto another joins it', (tester) async {
      final provider = await pumpScreen(tester, board: [a, b, c]);

      await dragTo(tester, handleOf('2'), setOf('1'));

      expect(boardIds(provider), [
        ['r1', 'r2', 'r3', 'r4'],
        ['x9'],
      ]);
      expect(provider.gameState.board.first.id, 'a');
      expect(provider.gameState.board.first.type, 'RUN');
      expect(provider.correctionEdits, {'merge': 1});
    });

    testWidgets('sets far apart can be united', (tester) async {
      final provider = await pumpScreen(tester, board: [a, c, b]);

      await dragTo(tester, handleOf('3'), setOf('4'));

      expect(boardIds(provider), [
        ['x9'],
        ['r1', 'r2', 'r3', 'r4'],
      ]);
    });

    testWidgets('a set nudged by its label moves; nothing else changes',
        (tester) async {
      final provider = await pumpScreen(tester, board: [a, b, c]);
      final before = tester.getRect(find.byKey(const ValueKey('b')));

      await dragToPoint(
        tester,
        handleOf('2'),
        tester.getCenter(handleOf('2')) + const Offset(40, 30),
      );

      final after = tester.getRect(find.byKey(const ValueKey('b')));
      expect(after.left, greaterThan(before.left + 20));
      expect(after.top, greaterThan(before.top + 20));
      expect(boardIds(provider), [
        ['r3', 'r1'],
        ['r2', 'r4'],
        ['x9'],
      ]);
      expect(provider.correctionEdits, {'move_set': 1});
    });

    testWidgets('a set held by the end of its strip lands where it is seen',
        (tester) async {
      await pumpScreen(tester, board: [run, c]);
      final before = tester.getRect(find.byKey(const ValueKey('run')));
      final from = before.topLeft + const Offset(10, 8);
      const by = Offset(180, 260);

      final gesture = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveBy(const Offset(0, 24));
      await tester.pump();
      await gesture.moveTo(from + by);
      await tester.pump();
      // The dragged copy lies as far from the set as the pointer moved, but
      // for the set's slight turn.
      final copies = find.text('4');
      expect(copies, findsNWidgets(2));
      final seen = tester.getCenter(copies.last);
      expect((seen - tester.getCenter(copies.first) - by).distance,
          lessThan(5));
      await gesture.up();
      await tester.pumpAndSettle();

      final after = tester.getRect(find.byKey(const ValueKey('run')));
      expect((after.topLeft - before.topLeft - by).distance, lessThan(1.5));
    });

    testWidgets('a set dragged to the rack puts its tiles there',
        (tester) async {
      final provider = await pumpScreen(tester, board: [a, c]);

      await dragTo(
        tester,
        handleOf('9'),
        find.byKey(const Key('rack_tiles')),
      );

      expect(provider.gameState.rack.map((t) => t.id), ['x9']);
      expect(provider.gameState.board.map((s) => s.id), ['a']);
    });

    testWidgets('a set dragged over the bare table lies there', (tester) async {
      final provider = await pumpScreen(tester, board: [a, b, c]);
      const spot = Offset(300, 700);

      await dragToPoint(tester, handleOf('9'), spot);

      // The set's tiles lie where they were let go, just above the pointer.
      final moved = tester.getRect(find.byKey(const ValueKey('c')));
      expect(moved.left, lessThan(spot.dx));
      expect(moved.right, greaterThan(spot.dx));
      expect((moved.top - spot.dy).abs(), lessThan(120));
      expect(provider.gameState.board.map((s) => s.id), ['a', 'b', 'c']);
      expect(provider.correctionEdits, {'move_set': 1});
    });

    testWidgets('an invalid set says so, a valid one does not', (tester) async {
      await pumpScreen(tester, board: [run, c]);

      expect(find.text('Not a valid set'), findsOneWidget);
      await hover(tester, find.text('5'));
      expect(find.text('Run'), findsNothing);
      expect(find.text('Not a valid set'), findsOneWidget);
    });

    testWidgets("a set's tools show only while the mouse is on it",
        (tester) async {
      await pumpScreen(tester, board: [run]);
      double shown(String key) => tester
          .widget<Opacity>(find
              .ancestor(
                of: find.byKey(Key(key)),
                matching: find.byType(Opacity),
              )
              .first)
          .opacity;

      expect(shown('split_set'), 0);
      expect(shown('set_handle'), 0);
      await hover(tester, find.text('5'));
      expect(shown('split_set'), 1);
      expect(shown('set_handle'), 1);
      await _mouse!.moveTo(Offset.zero);
      await tester.pump();
      expect(shown('split_set'), 0);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets("without a mouse a set's tools are always there",
        (tester) async {
      await pumpScreen(tester, board: [run]);
      expect(find.byKey(const Key('split_set')).hitTestable(), findsOneWidget);
    });

    testWidgets('a finger on a computer shows them too', (tester) async {
      final provider = await pumpScreen(tester, board: [run]);
      final split = find.byKey(const Key('split_set'));
      expect(split.hitTestable(), findsNothing);
      await tester.tap(find.text('5'));
      await tester.pump();
      expect(split.hitTestable(), findsOneWidget);
      expect(boardIds(provider), hasLength(1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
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
      final provider = await pumpScreen(tester,
          board: [run], rack: [tile('k2', 'BLACK', 2)]);

      await dragTo(tester, find.text('6'), find.byKey(const Key('rack_tiles')));

      expect(provider.gameState.rack.map((t) => t.id), ['k2', 'r6']);
      expect(boardIds(provider), [
        ['r4', 'r5'],
      ]);
    });

    testWidgets('a tile dropped on the bare table starts a set there',
        (tester) async {
      final provider = await pumpScreen(tester,
          board: [run, other], rack: [tile('k2', 'BLACK', 13)]);
      final first = tester.getRect(find.byKey(const ValueKey('run')));
      final spot = first.bottomLeft + const Offset(40, 200);

      await dragToPoint(tester, find.text('13'), spot);

      expect(boardIds(provider), [
        ['r4', 'r5', 'r6'],
        ['b1', 'b2'],
        ['k2'],
      ]);
      expect((tester.getCenter(find.text('13')) - spot).distance, lessThan(12));
    });

    testWidgets('a tile or a set dropped on the open shelf is removed',
        (tester) async {
      final provider = await pumpScreen(tester,
          board: [run, other], rack: [tile('k2', 'BLACK', 12)]);
      await tester.tap(find.byKey(const Key('deck')));
      await tester.pump();
      final shelf = find.byKey(const Key('deck_tray'));

      await dragTo(tester, find.byKey(const ValueKey('tile-k2')), shelf);
      expect(provider.gameState.rack, isEmpty);
      await dragTo(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('other')),
          matching: find.byKey(const Key('set_handle')),
        ),
        shelf,
      );
      expect(boardIds(provider), [
        ['r4', 'r5', 'r6'],
      ]);
      // A tile put back from the shelf onto itself adds nothing.
      await dragTo(tester, find.byKey(const Key('deck_tile_RED_9')), shelf);
      expect(boardIds(provider), hasLength(1));
      expect(provider.gameState.rack, isEmpty);
    });

    testWidgets('a tile dropped on the deck is removed', (tester) async {
      final provider = await pumpScreen(tester,
          board: [run], rack: [tile('k2', 'BLACK', 2)]);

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

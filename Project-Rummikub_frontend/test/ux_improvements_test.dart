import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/logic/plural.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';

void main() {
  Future<GameProvider> pumpCorrection(
    WidgetTester tester,
    GameState state, {
    Size size = const Size(1280, 900),
  }) async {
    final provider = GameProvider()..updateGameState(state);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: provider,
      child: const MaterialApp(home: CorrectionScreen()),
    ));
    return provider;
  }

  final run = TileSet(type: 'RUN', tiles: [
    for (var v = 1; v <= 5; v++) Tile(color: 'RED', value: v),
  ]);
  final rack = [
    Tile(color: 'YELLOW', value: 9),
    Tile(color: 'BLACK', value: 4),
    Tile(color: 'JOKER', value: 0),
    Tile(color: 'BLACK', value: 2),
    Tile(color: 'BLUE', value: 7),
  ];

  test('countOf says 1 tile and 2 tiles', () {
    expect(countOf(1, 'tile'), '1 tile');
    expect(countOf(0, 'tile'), '0 tiles');
    expect(countOf(2, 'set'), '2 sets');
  });

  testWidgets('the rack counter says 1 tile', (tester) async {
    await pumpCorrection(
      tester,
      GameState(board: [run], rack: [Tile(color: 'RED', value: 9)]),
    );
    expect(find.text('1 tile'), findsOneWidget);
  });

  testWidgets(
      'in a small window the open tile tray keeps the rack clear of Solve',
      (tester) async {
    await pumpCorrection(
      tester,
      GameState(board: [run], rack: [
        for (var v = 1; v <= 10; v++) Tile(color: 'BLUE', value: v),
      ]),
      size: const Size(800, 575),
    );
    await tester.tap(find.byKey(const Key('deck')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('deck_color_RED')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final rackBox = tester.getRect(find.byKey(const Key('rack_tiles')));
    final solve = tester.getRect(find.byType(FloatingActionButton));
    expect(rackBox.bottom, lessThanOrEqualTo(solve.top));
  });

  // The table has no New set slot any more (sets start where tiles are let
  // go), so an empty set is rare; one that exists still never blocks Solve.
  group('an empty set', () {
    testWidgets('goes when Solve is pressed instead of blocking it',
        (tester) async {
      final provider = await pumpCorrection(
        tester,
        GameState(
          board: [run, TileSet(type: 'INVALID', tiles: [])],
          rack: rack,
        ),
      );
      expect(provider.gameState.board, hasLength(2));

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pump();

      expect(find.byKey(const ValueKey('problems-dialog')), findsNothing);
      expect(provider.gameState.board.map((s) => s.id), [run.id]);
      // Let the solve request (no server in a test) fail and settle.
      await tester.pumpAndSettle();
    });

    testWidgets('can be removed, and the other sets keep their order',
        (tester) async {
      final group = TileSet(type: 'GROUP', tiles: [
        for (final color in ['RED', 'BLUE', 'BLACK'])
          Tile(color: color, value: 8),
      ]);
      final empty = TileSet(type: 'INVALID', tiles: []);
      final provider = await pumpCorrection(
        tester,
        GameState(board: [run, empty, group], rack: rack),
      );

      // Only the empty set offers Remove set.
      final remove = find.byKey(const Key('remove_empty_set'));
      expect(remove, findsOneWidget);
      expect(find.text('Remove set'), findsOneWidget);

      await tester.tap(remove);
      await tester.pump();

      expect(provider.gameState.board.map((s) => s.id), [run.id, group.id]);
      expect(find.byKey(const Key('remove_empty_set')), findsNothing);
    });

    test('a set that holds tiles is not removed as an empty one', () {
      final provider = GameProvider()
        ..updateGameState(GameState(board: [run], rack: rack));
      provider.removeEmptySet(run.id);
      expect(provider.gameState.board.map((s) => s.id), [run.id]);
    });

    test('goes when the user moves on', () {
      final provider = GameProvider()
        ..updateGameState(GameState(
          board: [run, TileSet(type: 'INVALID', tiles: [])],
          rack: rack,
        ));
      provider.dropEmptySets();
      expect(provider.gameState.board.map((s) => s.id), [run.id]);
    });
  });

  testWidgets('the sort button orders the rack by color and number',
      (tester) async {
    final provider =
        await pumpCorrection(tester, GameState(board: [run], rack: rack));
    await tester.tap(find.byKey(const Key('rack_sort')));
    await tester.pump();
    expect(
      [for (final t in provider.gameState.rack) '${t.color} ${t.value}'],
      ['BLACK 2', 'BLACK 4', 'BLUE 7', 'YELLOW 9', 'JOKER 0'],
    );
    // The two shelves share the tiles, split between two colors.
    expect(
      [for (final t in provider.gameState.rack) t.rackRow],
      [0, 0, 0, 1, 1],
    );

    // The next press sorts by number, so groups lie side by side.
    await tester.tap(find.byKey(const Key('rack_sort')));
    await tester.pump();
    expect(
      [for (final t in provider.gameState.rack) '${t.color} ${t.value}'],
      ['BLACK 2', 'BLACK 4', 'BLUE 7', 'YELLOW 9', 'JOKER 0'],
    );
  });
}

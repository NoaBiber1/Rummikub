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

  group('an empty set', () {
    testWidgets('has a Remove button and does not block Solve',
        (tester) async {
      final provider =
          await pumpCorrection(tester, GameState(board: [run], rack: rack));
      await tester.tap(find.byKey(const Key('add_set')));
      await tester.pump();
      expect(provider.gameState.board, hasLength(2));
      expect(find.byKey(const ValueKey('state-error')), findsNothing);
      final solve = tester.widget<FloatingActionButton>(
        find.byType(FloatingActionButton),
      );
      expect(solve.onPressed, isNotNull);

      await tester.tap(find.byKey(const ValueKey('remove-empty-set')));
      await tester.pump();
      expect(provider.gameState.board, hasLength(1));
    });

    testWidgets('New set makes only one at a time', (tester) async {
      final provider =
          await pumpCorrection(tester, GameState(board: [run], rack: rack));
      await tester.tap(find.byKey(const Key('add_set')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('add_set')));
      await tester.pump();
      expect(provider.gameState.board, hasLength(2));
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
    expect(provider.gameState.rack.every((t) => t.rackRow == 0), isTrue);
  });
}

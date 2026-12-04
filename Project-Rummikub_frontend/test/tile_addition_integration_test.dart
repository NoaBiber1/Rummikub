import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';

String label(Tile tile) => '${tile.color}${tile.value}';

Future<GameProvider> pumpScreen(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final provider = GameProvider();
  provider.updateGameState(GameState(
    board: [
      TileSet(
        id: 's1',
        type: 'INVALID',
        tiles: [
          Tile(color: 'RED', value: 3),
          Tile(color: 'RED', value: 5),
        ],
      ),
    ],
    rack: [Tile(color: 'YELLOW', value: 9), Tile(color: 'BLACK', value: 2)],
  ));
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: provider,
    child: const MaterialApp(home: CorrectionScreen()),
  ));
  return provider;
}

Future<void> openDeck(WidgetTester tester, String color) async {
  await tester.tap(find.byKey(const Key('deck')));
  await tester.pump();
  await tester.tap(find.byKey(Key('deck_color_$color')));
  await tester.pump();
}

/// Takes a deck tile in hand and places it with the slot [slot].
Future<void> place(
  WidgetTester tester,
  String color,
  int value,
  String slot,
) async {
  await tester.tap(find.byKey(Key('deck_tile_${color}_$value')));
  await tester.pump();
  await tester.tap(find.byKey(Key(slot)));
  await tester.pump();
}

void main() {
  testWidgets('the deck opens and closes the tray', (tester) async {
    await pumpScreen(tester);
    expect(find.byKey(const Key('deck_tray')), findsNothing);
    expect(find.text('Add tiles'), findsOneWidget);

    await tester.tap(find.byKey(const Key('deck')));
    await tester.pump();
    expect(find.byKey(const Key('deck_tray')), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);

    await tester.tap(find.byKey(const Key('deck_close')));
    await tester.pump();
    expect(find.byKey(const Key('deck_tray')), findsNothing);
  });

  testWidgets('a color lays out its 13 tiles; the joker has one',
      (tester) async {
    await pumpScreen(tester);

    await openDeck(tester, 'BLUE');
    for (var value = 1; value <= 13; value++) {
      expect(find.byKey(Key('deck_tile_BLUE_$value')), findsOneWidget);
    }
    expect(find.byKey(const Key('deck_tile_RED_1')), findsNothing);

    await tester.tap(find.byKey(const Key('deck_color_JOKER')));
    await tester.pump();
    expect(find.byKey(const Key('deck_tile_JOKER_0')), findsOneWidget);
    expect(find.byKey(const Key('deck_tile_BLUE_1')), findsNothing);
  });

  testWidgets('a deck tile in hand goes to the end of the rack',
      (tester) async {
    final provider = await pumpScreen(tester);

    await openDeck(tester, 'BLUE');
    await place(tester, 'BLUE', 6, 'rack_move_here');

    expect(provider.gameState.rack.map(label), ['YELLOW9', 'BLACK2', 'BLUE6']);
    // The tray stays open for the next tile.
    expect(find.byKey(const Key('deck_tray')), findsOneWidget);
  });

  testWidgets('a deck tile placed in a set keeps it sorted', (tester) async {
    final provider = await pumpScreen(tester);

    await openDeck(tester, 'RED');
    await place(tester, 'RED', 4, 'set_move_here');

    final set = provider.gameState.board.single;
    expect(set.tiles.map(label), ['RED3', 'RED4', 'RED5']);
    expect(set.type, 'RUN');
    expect(provider.gameState.rack, hasLength(2));
  });

  testWidgets('tapping the tile in hand again puts it back', (tester) async {
    await pumpScreen(tester);

    await openDeck(tester, 'RED');
    await tester.tap(find.byKey(const Key('deck_tile_RED_8')));
    await tester.pump();
    expect(find.byKey(const Key('rack_move_here')), findsOneWidget);

    await tester.tap(find.byKey(const Key('deck_tile_RED_8')));
    await tester.pump();
    expect(find.byKey(const Key('rack_move_here')), findsNothing);
  });

  testWidgets('each tile shows the copies not in play yet', (tester) async {
    await pumpScreen(tester);

    await openDeck(tester, 'YELLOW');
    expect(
      find.ancestor(
        of: find.byKey(const Key('deck_tile_YELLOW_9')),
        matching: find.byTooltip('1 of 2 copies left'),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.byKey(const Key('deck_tile_YELLOW_8')),
        matching: find.byTooltip('2 of 2 copies left'),
      ),
      findsOneWidget,
    );

    await place(tester, 'YELLOW', 9, 'rack_move_here');
    expect(
      find.ancestor(
        of: find.byKey(const Key('deck_tile_YELLOW_9')),
        matching: find.byTooltip('Both copies are already in play'),
      ),
      findsOneWidget,
    );
  });
}

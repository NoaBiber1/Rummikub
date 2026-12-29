import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';
import 'package:rummikub_assistant/widgets/rack_widget.dart';

Future<GameProvider> pumpScreen(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final provider = GameProvider();
  provider.updateGameState(GameState(
    board: [
      TileSet(id: 's1', type: 'INVALID', tiles: [
        Tile(color: 'RED', value: 3),
        Tile(color: 'RED', value: 4),
        Tile(color: 'RED', value: 5),
      ]),
      TileSet(id: 's2', type: 'INVALID', tiles: [
        Tile(color: 'BLUE', value: 7),
        Tile(color: 'RED', value: 7),
        Tile(color: 'BLACK', value: 7),
      ]),
    ],
    rack: [Tile(color: 'YELLOW', value: 9), Tile(color: 'BLACK', value: 2)],
  ));
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: provider,
    child: const MaterialApp(home: CorrectionScreen()),
  ));
  return provider;
}

void main() {
  testWidgets('a set dragged by its label onto the deck is removed, alone',
      (tester) async {
    final provider = await pumpScreen(tester);
    final handle = find.descendant(
      of: find.byKey(const ValueKey('s1')),
      matching: find.byKey(const Key('set_handle')),
    );

    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 600));
    // Not up: the pool is right above the first row.
    await gesture.moveBy(const Offset(0, 24));
    await tester.pump();
    expect(find.text('Drop here to remove'), findsOneWidget);
    await gesture.moveTo(tester.getCenter(find.byKey(const Key('deck'))));
    await tester.pump();
    expect(find.text('Let go to remove'), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();

    expect(provider.gameState.board.map((s) => s.id), ['s2']);
    expect(provider.gameState.rack, hasLength(2));
    expect(find.text('Add tiles'), findsOneWidget);
  });

  testWidgets('the rack clear icon empties the rack but keeps the rack UI',
      (tester) async {
    final provider = await pumpScreen(tester);

    await tester.tap(find.byKey(const Key('rack_clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();

    expect(provider.gameState.rack, isEmpty);
    expect(provider.gameState.board, hasLength(2));
    expect(find.byType(RackWidget), findsOneWidget);
    expect(find.byKey(const Key('rack_tiles')), findsOneWidget);
    expect(find.text('0 tiles'), findsOneWidget);
    expect(
      tester.widget<IconButton>(find.byKey(const Key('rack_clear'))).onPressed,
      isNull,
    );
  });
}

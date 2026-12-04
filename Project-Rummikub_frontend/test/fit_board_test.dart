import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';
import 'package:rummikub_assistant/widgets/fit_board.dart';
import 'package:rummikub_assistant/widgets/table_set.dart';

/// [count] two-tile sets (invalid on purpose: the label under them adds height).
List<TileSet> manySets(int count) => [
      for (var i = 0; i < count; i++)
        TileSet(
          id: 's$i',
          type: 'INVALID',
          tiles: [
            Tile(id: 's$i-a', color: 'RED', value: i % 13 + 1),
            Tile(id: 's$i-b', color: 'BLUE', value: i % 13 + 1),
          ],
        ),
    ];

Future<void> pumpBoard(WidgetTester tester, List<TileSet> board) async {
  // About the browser window the overlap was reported on.
  tester.view.physicalSize = const Size(1900, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final provider = GameProvider()
    ..updateGameState(
      GameState(
        board: board,
        rack: [
          for (var i = 0; i < 13; i++)
            Tile(id: 'k$i', color: 'BLACK', value: i + 1),
        ],
      ),
    );
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: provider,
      child: const MaterialApp(home: CorrectionScreen()),
    ),
  );
  await tester.pump();
}

double scaleOf(WidgetTester tester) => tester
    .renderObject<RenderFitBoard>(find.byKey(const Key('fit_board')))
    .scale;

void main() {
  testWidgets('a small board keeps full size', (tester) async {
    await pumpBoard(tester, manySets(3));
    expect(scaleOf(tester), 1.0);
  });

  testWidgets('a crowded board shrinks so no set is under the rack',
      (tester) async {
    await pumpBoard(tester, manySets(40));

    expect(scaleOf(tester), lessThan(1.0));
    final rackTop = tester.getTopLeft(find.byKey(const Key('rack_tiles'))).dy;
    for (final set in tester.widgetList<TableSet>(find.byType(TableSet))) {
      final bottom = tester.getBottomLeft(find.byKey(ValueKey(set.tileSet.id)));
      expect(bottom.dy, lessThanOrEqualTo(rackTop), reason: set.tileSet.id);
    }
    expect(find.byKey(const Key('add_set')).hitTestable(), findsOneWidget);
  });

  testWidgets('a shrunk set still takes taps', (tester) async {
    await pumpBoard(tester, manySets(40));
    expect(scaleOf(tester), lessThan(1.0));

    // Selecting a tile puts the tile in hand: the other sets offer + slots.
    expect(find.byKey(const Key('set_move_here')), findsNothing);
    await tester.tap(find.text('13').first);
    await tester.pump();
    expect(find.byKey(const Key('set_move_here')), findsWidgets);
  });
}

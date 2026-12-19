import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';
import 'package:rummikub_assistant/widgets/fit_board.dart';
import 'package:rummikub_assistant/widgets/table_set.dart';

/// [count] two-tile sets (invalid on purpose: the label under them adds height).
/// Their tiles, with the rack's Black 1-13, never exceed two copies of a tile:
/// more would show the tile-count warning above the table and take its room.
List<TileSet> manySets(int count) {
  const colors = ['RED', 'BLUE', 'YELLOW', 'BLACK'];
  Tile tile(String id, int k) =>
      Tile(id: id, color: colors[(k ~/ 13) % 4], value: k % 13 + 1);
  return [
    for (var i = 0; i < count; i++)
      TileSet(
        id: 's$i',
        type: 'INVALID',
        tiles: [tile('s$i-a', 2 * i), tile('s$i-b', 2 * i + 1)],
      ),
  ];
}

Future<GameProvider> pumpBoard(WidgetTester tester, List<TileSet> board) async {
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
  return provider;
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
  });

  testWidgets('a shrunk set still takes drops', (tester) async {
    final provider = await pumpBoard(tester, manySets(40));
    expect(scaleOf(tester), lessThan(1.0));

    // The rack's Black 13 (the only 13 there) onto the first set.
    final rack13 = find.descendant(
      of: find.byKey(const Key('rack_tiles')),
      matching: find.text('13'),
    );
    final gesture = await tester.startGesture(tester.getCenter(rack13));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveBy(const Offset(0, -24));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(find.byKey(const ValueKey('s0'))));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(
      provider.gameState.board.first.tiles.map((t) => t.id),
      containsAll(['s0-a', 's0-b', 'k12']),
    );
  });

  testWidgets('a crowded board lies out of the way of nothing: no overlaps',
      (tester) async {
    await pumpBoard(tester, manySets(40));
    final rects = [
      for (final set in tester.widgetList<TableSet>(find.byType(TableSet)))
        tester.getRect(find.byKey(ValueKey(set.tileSet.id))),
    ];
    for (var i = 0; i < rects.length; i++) {
      for (var j = i + 1; j < rects.length; j++) {
        expect(rects[i].overlaps(rects[j]), isFalse, reason: '$i and $j');
      }
    }
  });
}

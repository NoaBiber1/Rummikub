import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';
import 'package:rummikub_assistant/screens/results_screen.dart';
import 'package:rummikub_assistant/services/api_service.dart';
import 'package:rummikub_assistant/widgets/table_set.dart';

Tile tile(String id, String color, int value) =>
    Tile(id: id, color: color, value: value);

final run = TileSet(id: 'run', type: 'RUN', tiles: [
  tile('r4', 'RED', 4),
  tile('r5', 'RED', 5),
  tile('r6', 'RED', 6),
]);

Finder byKey(String key) => find.byKey(ValueKey(key));

Future<GameProvider> pumpScreen(
  WidgetTester tester, {
  List<TileSet>? board,
  List<Tile>? rack,
  ApiService? api,
}) async {
  tester.view.physicalSize = const Size(1600, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final provider = GameProvider(api: api)
    ..updateGameState(GameState(
      board: board ?? [run],
      rack: rack ?? [tile('k2', 'BLACK', 2), tile('y9', 'YELLOW', 9)],
    ));
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: provider,
    child: const MaterialApp(home: CorrectionScreen()),
  ));
  return provider;
}

/// Press and hold, then move and let go, like a finger.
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

bool undoEnabled(WidgetTester tester) =>
    tester.widget<IconButton>(byKey('undo')).onPressed != null;

void main() {
  testWidgets('End game asks first; Cancel keeps the game', (tester) async {
    final provider = await pumpScreen(tester);

    await tester.tap(byKey('end-game'));
    await tester.pumpAndSettle();
    expect(byKey('end-game-dialog'), findsOneWidget);
    expect(find.textContaining('photos, the board and the First meld'),
        findsOneWidget);

    await tester.tap(byKey('confirm-cancel'));
    await tester.pumpAndSettle();

    expect(byKey('end-game-dialog'), findsNothing);
    expect(provider.endedGames, 0);
    expect(provider.gameState.board, hasLength(1));
    expect(find.byType(CorrectionScreen), findsOneWidget);
  });

  testWidgets('End game confirmed ends the game', (tester) async {
    final provider = await pumpScreen(tester);

    await tester.tap(byKey('end-game'));
    await tester.pumpAndSettle();
    await tester.tap(byKey('confirm-ok'));
    await tester.pumpAndSettle();

    expect(provider.endedGames, 1);
    expect(provider.gameState.board, isEmpty);
    expect(provider.canUndo, isFalse);
  });

  testWidgets('Clear rack asks first; Cancel keeps the rack', (tester) async {
    final provider = await pumpScreen(tester);

    await tester.tap(find.byKey(const Key('rack_clear')));
    await tester.pumpAndSettle();
    expect(byKey('clear-rack-dialog'), findsOneWidget);

    await tester.tap(byKey('confirm-cancel'));
    await tester.pumpAndSettle();

    expect(provider.gameState.rack, hasLength(2));
    expect(provider.canUndo, isFalse);
  });

  testWidgets('Clear rack confirmed empties it, and Undo brings it back',
      (tester) async {
    final provider = await pumpScreen(tester);

    await tester.tap(find.byKey(const Key('rack_clear')));
    await tester.pumpAndSettle();
    await tester.tap(byKey('confirm-ok'));
    await tester.pumpAndSettle();

    expect(provider.gameState.rack, isEmpty);
    expect(find.text('Removed 2 tiles from the rack'), findsOneWidget);

    await tester.tap(byKey('removed-undo'));
    await tester.pumpAndSettle();

    expect(provider.gameState.rack.map((t) => t.id), ['k2', 'y9']);
  });

  testWidgets('a tile dropped on the deck comes back with the snackbar Undo',
      (tester) async {
    final provider = await pumpScreen(tester);
    expect(undoEnabled(tester), isFalse);

    await dragTo(tester, find.text('2'), find.byKey(const Key('deck')));

    expect(provider.gameState.rack.map((t) => t.id), ['y9']);
    expect(find.text('Removed Black 2'), findsOneWidget);
    expect(undoEnabled(tester), isTrue);

    await tester.tap(byKey('removed-undo'));
    await tester.pumpAndSettle();

    expect(provider.gameState.rack.map((t) => t.id), ['k2', 'y9']);
    expect(find.text('Removed Black 2'), findsNothing);
    expect(undoEnabled(tester), isFalse);
  });

  testWidgets('a set dropped on the deck is named by its size',
      (tester) async {
    final provider = await pumpScreen(tester);
    final handle = find.descendant(
      of: find.byType(TableSet),
      matching: find.byKey(const Key('set_handle')),
    );

    await dragTo(tester, handle, find.byKey(const Key('deck')));

    expect(provider.gameState.board, isEmpty);
    expect(find.text('Removed set of 3 tiles'), findsOneWidget);

    // The top-bar Undo works too, and hides the snackbar.
    await tester.tap(byKey('undo'));
    await tester.pumpAndSettle();
    expect(provider.gameState.board.single.id, 'run');
    expect(find.text('Removed set of 3 tiles'), findsNothing);
  });

  testWidgets('another edit hides the removal snackbar', (tester) async {
    final provider = await pumpScreen(tester);
    await dragTo(tester, find.text('2'), find.byKey(const Key('deck')));
    expect(find.text('Removed Black 2'), findsOneWidget);

    provider.sortRack(byValue: true);
    await tester.pumpAndSettle();

    expect(find.text('Removed Black 2'), findsNothing);
    expect(byKey('removed-undo'), findsNothing);
  });

  testWidgets(
      'Undo after Solve restores the board, rack and First meld in one step',
      (tester) async {
    final before = GameState(board: [run], rack: [
      tile('k2', 'BLACK', 2),
      tile('k3', 'BLACK', 3),
      tile('k4', 'BLACK', 4),
      tile('y9', 'YELLOW', 9),
    ]);
    Map<String, dynamic> move(int id, List<Tile> played) => {
          'id': id,
          'tiles_used_from_rack': played.length,
          'value_sum': played.fold<int>(0, (s, t) => s + t.value),
          'board': [
            run.toJson(),
            {
              'id': 'new$id',
              'type': 'RUN',
              'tiles': [for (final t in played) t.toJson()],
            },
          ],
          'remaining_rack': [
            for (final t in before.rack)
              if (!played.contains(t)) t.toJson(),
          ],
        };
    final rack = before.rack;
    final api = ApiService(
      solveUrl: 'http://127.0.0.1:8000/solve',
      idToken: () async => null,
      client: MockClient((_) async => http.Response(
            jsonEncode({
              'original_state': before.toJson(),
              'moves': [
                move(1, rack.sublist(0, 3)),
                move(2, rack.sublist(1, 3)),
              ],
              'moves_count': 2,
              'timed_out': false,
              'is_valid': true,
              'execution_time_ms': 5,
            }),
            200,
          )),
    );
    final provider = await pumpScreen(
      tester,
      board: before.board,
      rack: before.rack,
      api: api,
    );
    expect(provider.firstMeld, isTrue);

    await tester.tap(byKey('go'));
    await tester.pumpAndSettle();
    expect(find.byType(ResultsScreen), findsOneWidget);

    // Looking at the second move applies nothing, so there is nothing to undo.
    await tester.tap(byKey('solution-1'));
    await tester.pumpAndSettle();
    expect(provider.gameState.board.map((s) => s.id), ['run']);
    expect(provider.firstMeld, isTrue);
    expect(provider.canUndo, isFalse);

    // Applying it is one step.
    await tester.tap(byKey('apply-move'));
    await tester.pumpAndSettle();
    expect(find.byType(ResultsScreen), findsNothing);
    expect(provider.gameState.board.last.tiles.map((t) => t.id), ['k3', 'k4']);
    expect(provider.firstMeld, isFalse);

    await tester.tap(byKey('undo'));
    await tester.pumpAndSettle();

    expect(provider.gameState.board.map((s) => s.id), ['run']);
    expect(provider.gameState.rack.map((t) => t.id), ['k2', 'k3', 'k4', 'y9']);
    expect(provider.firstMeld, isTrue);
    expect(provider.canUndo, isFalse);
  });
}

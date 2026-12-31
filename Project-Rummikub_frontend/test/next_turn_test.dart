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
import 'package:rummikub_assistant/services/firebase_service.dart';
import 'package:rummikub_assistant/services/vision_parser.dart';

Tile tile(String id, String color, int value) =>
    Tile(id: id, color: color, value: value);

/// A red run 4-5-6 on the table and a red 7 in the rack.
GameState position() => GameState(
      board: [
        TileSet(id: 'run', type: 'RUN', tiles: [
          tile('r4', 'RED', 4),
          tile('r5', 'RED', 5),
          tile('r6', 'RED', 6),
        ]),
      ],
      rack: [tile('r7', 'RED', 7)],
    );

class NoFirebase extends FirebaseService {
  @override
  Future<void> saveVisionCorrection({
    required GameState visionOutput,
    required GameState userCorrectedOutput,
    CorrectionStats? stats,
    List<TileDetection> boardDetections = const [],
    List<TileDetection> rackDetections = const [],
  }) async {}
}

/// The same run with a red 3 and a red 7 in the rack: either tile fits.
GameState twoOptions() => GameState(
      board: position().board,
      rack: [tile('r3', 'RED', 3), tile('r7', 'RED', 7)],
    );

Map<String, dynamic> _json(Tile t) =>
    {'id': t.id, 'color': t.color, 'value': t.value};

/// `/solve` on [twoOptions]: move 1 plays both tiles, move 2 only the 7.
ApiService twoMoveSolver() => ApiService(
      solveUrl: 'http://127.0.0.1:8000/solve',
      client: MockClient((request) async {
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        Map<String, dynamic> run(List<int> values) => {
              'id': 'run',
              'type': 'RUN',
              'tiles': [
                for (final v in values) _json(tile('r$v', 'RED', v)),
              ],
            };
        return http.Response(
          jsonEncode({
            'original_state': {'board': sent['board'], 'rack': sent['rack']},
            'moves': [
              {
                'id': 1,
                'tiles_used_from_rack': 2,
                'value_sum': 10,
                'board': [
                  run([3, 4, 5, 6, 7])
                ],
                'remaining_rack': [],
              },
              {
                'id': 2,
                'tiles_used_from_rack': 1,
                'value_sum': 7,
                'board': [
                  run([4, 5, 6, 7])
                ],
                'remaining_rack': [_json(tile('r3', 'RED', 3))],
              },
            ],
            'moves_count': 2,
            'timed_out': false,
            'is_valid': true,
            'execution_time_ms': 3,
          }),
          200,
        );
      }),
    );

/// `/solve` answers [moves] moves; the best one plays the red 7.
ApiService solver({int moves = 1}) => ApiService(
      solveUrl: 'http://127.0.0.1:8000/solve',
      client: MockClient((request) async {
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        final board = sent['board'] as List;
        final run = board.first as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'original_state': {'board': board, 'rack': sent['rack']},
            'moves': [
              if (moves > 0)
                {
                  'id': 1,
                  'tiles_used_from_rack': 1,
                  'value_sum': 7,
                  'board': [
                    {
                      ...run,
                      'tiles': [
                        ...run['tiles'] as List,
                        (sent['rack'] as List).first,
                      ],
                    },
                  ],
                  'remaining_rack': [],
                },
            ],
            'moves_count': moves,
            'timed_out': false,
            'is_valid': true,
            'execution_time_ms': 3,
          }),
          200,
        );
      }),
    );

void main() {
  late GameProvider provider;

  /// The Play screen (a placeholder) with the correction screen on top of
  /// it, as after Recognize tiles.
  Future<void> pumpCorrection(
    WidgetTester tester, {
    int moves = 1,
    ApiService? api,
    GameState? state,
  }) async {
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    provider = GameProvider(api: api ?? solver(moves: moves))
      ..updateGameState(state ?? position(), fromVision: true);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: provider,
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              key: const ValueKey('play'),
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      CorrectionScreen(firebaseService: NoFirebase()),
                ),
              ),
              child: const Text('Play'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.byKey(const ValueKey('play')));
    await tester.pumpAndSettle();
  }

  Future<void> solve(WidgetTester tester) async {
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.byType(ResultsScreen), findsOneWidget);
  }

  Iterable<String> rackIds() => provider.gameState.rack.map((t) => t.id);

  testWidgets('Play goes from the result straight to the Play screen',
      (tester) async {
    await pumpCorrection(tester);
    await solve(tester);
    // The main button, and Play it under it.
    expect(find.text('Photograph next turn'), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.text('Play it'), findsOneWidget);
    expect(find.byType(OutlinedButton), findsOneWidget);
    // Nothing is applied before the player plays the move.
    expect(rackIds(), ['r7']);

    await tester.tap(find.byKey(const ValueKey('next-turn')));
    await tester.pumpAndSettle();

    expect(find.byType(ResultsScreen), findsNothing);
    expect(find.byType(CorrectionScreen), findsNothing);
    expect(find.byKey(const ValueKey('play')), findsOneWidget);
    expect(provider.nextTurns, 1);
    // The move was played, and the player has opened.
    expect(rackIds(), isEmpty);
    expect(provider.firstMeld, isFalse);
    expect(provider.endedGames, 0);
  });

  testWidgets('Next turn is offered when there is no move too', (tester) async {
    await pumpCorrection(tester, moves: 0);
    await solve(tester);
    expect(find.byKey(const ValueKey('play-move')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('next-turn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('play')), findsOneWidget);
    expect(provider.nextTurns, 1);
  });

  testWidgets('Play it shows the solution picked on the board, with an Undo',
      (tester) async {
    await pumpCorrection(tester, api: twoMoveSolver(), state: twoOptions());
    await solve(tester);
    await tester.tap(find.byKey(const ValueKey('solution-1')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('play-move')));
    await tester.pumpAndSettle();

    // The board after option 2, not the best one; the turn is not over.
    expect(find.byType(ResultsScreen), findsNothing);
    expect(find.byType(CorrectionScreen), findsOneWidget);
    expect(rackIds(), ['r3']);
    expect(provider.gameState.board.single.tiles.map((t) => t.id),
        ['r4', 'r5', 'r6', 'r7']);
    expect(provider.firstMeld, isFalse);
    expect(provider.nextTurns, 0);

    // One Undo: the board, the rack and First meld as before Solve.
    await tester.tap(find.byKey(const ValueKey('undo')));
    await tester.pumpAndSettle();
    expect(rackIds(), ['r3', 'r7']);
    expect(provider.gameState.board.single.tiles.map((t) => t.id),
        ['r4', 'r5', 'r6']);
    expect(provider.firstMeld, isTrue);
  });

  testWidgets('Photograph next turn works after Play it', (tester) async {
    await pumpCorrection(tester, api: twoMoveSolver(), state: twoOptions());
    await solve(tester);
    await tester.tap(find.byKey(const ValueKey('play-move')));
    await tester.pumpAndSettle();
    expect(rackIds(), isEmpty);

    await solve(tester);
    await tester.tap(find.byKey(const ValueKey('next-turn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('play')), findsOneWidget);
    expect(provider.nextTurns, 1);
    expect(provider.firstMeld, isFalse);
  });

  testWidgets('Back from the result shows the board as it was before Solve',
      (tester) async {
    await pumpCorrection(tester);
    expect(provider.firstMeld, isTrue);
    await solve(tester);

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(CorrectionScreen), findsOneWidget);
    // Not the move already played: the rack still has its tile.
    expect(rackIds(), ['r7']);
    expect(provider.gameState.board.single.tiles.map((t) => t.id),
        ['r4', 'r5', 'r6']);
    expect(provider.firstMeld, isTrue);
    expect(provider.nextTurns, 0);
  });

  testWidgets('with several options only the one the player picks is played',
      (tester) async {
    await pumpCorrection(tester, api: twoMoveSolver(), state: twoOptions());
    await solve(tester);

    // Looking at option 2 changes nothing yet.
    await tester.tap(find.byKey(const ValueKey('solution-1')));
    await tester.pumpAndSettle();
    expect(rackIds(), ['r3', 'r7']);

    await tester.tap(find.byKey(const ValueKey('next-turn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('play')), findsOneWidget);
    expect(provider.nextTurns, 1);
    // Option 2, not the best move: the 3 stays in the rack.
    expect(rackIds(), ['r3']);
    expect(provider.gameState.board.single.tiles.map((t) => t.id),
        ['r4', 'r5', 'r6', 'r7']);
    expect(provider.firstMeld, isFalse);
  });

  testWidgets('Back after looking at another option changes nothing',
      (tester) async {
    await pumpCorrection(tester, api: twoMoveSolver(), state: twoOptions());
    expect(provider.firstMeld, isTrue);
    await solve(tester);
    await tester.tap(find.byKey(const ValueKey('solution-1')));
    await tester.pumpAndSettle();

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(ResultsScreen), findsNothing);
    expect(find.byType(CorrectionScreen), findsOneWidget);
    expect(rackIds(), ['r3', 'r7']);
    expect(provider.gameState.board.single.tiles.map((t) => t.id),
        ['r4', 'r5', 'r6']);
    expect(provider.firstMeld, isTrue);
    expect(provider.nextTurns, 0);
  });

  testWidgets('history and challenge results have no Next turn',
      (tester) async {
    provider = GameProvider();
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: provider,
      child: MaterialApp(
        home: ResultsScreen(
          beforeState: position(),
          moves: [SolveMove(state: position(), tilesUsedFromRack: 0)],
          readOnly: true,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('next-turn')), findsNothing);
    expect(find.byKey(const ValueKey('play-move')), findsNothing);
  });
}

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
  Future<void> pumpCorrection(WidgetTester tester, {int moves = 1}) async {
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    provider = GameProvider(api: solver(moves: moves))
      ..updateGameState(position(), fromVision: true);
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

  testWidgets('Next turn goes from the result straight to the Play screen',
      (tester) async {
    await pumpCorrection(tester);
    await solve(tester);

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

    await tester.tap(find.byKey(const ValueKey('next-turn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('play')), findsOneWidget);
    expect(provider.nextTurns, 1);
  });

  testWidgets('Back from the result shows the board as it was before Solve',
      (tester) async {
    await pumpCorrection(tester);
    expect(provider.firstMeld, isTrue);
    await solve(tester);
    expect(rackIds(), isEmpty);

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
  });
}

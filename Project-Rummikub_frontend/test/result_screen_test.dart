import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/result_screen.dart';
import 'package:rummikub_assistant/services/api_service.dart';
import 'package:rummikub_assistant/widgets/rummikub_tiles.dart';

/// What `/solve` with `record: true` answers.
const recorded = SolveRecord(
  historyId: 'h1',
  challengeId: 'sol_x',
  pointsAdded: 1,
  totalTilesDropped: 12,
);

Tile red(int value) => Tile(id: 'r$value', color: 'RED', value: value);

final before = GameState(
  board: [
    TileSet(id: 'reds', type: 'RUN', tiles: [red(7), red(8), red(9)]),
  ],
  rack: [red(10), Tile(id: 'b2', color: 'BLUE', value: 2)],
);

final after = GameState(
  board: [
    TileSet(id: 'reds', type: 'RUN', tiles: [red(7), red(8), red(9), red(10)]),
  ],
  rack: [Tile(id: 'b2', color: 'BLUE', value: 2)],
);

void main() {
  late GameProvider provider;

  Future<void> pumpResult(
    WidgetTester tester, {
    SolveRecord? record = recorded,
    GameState? afterState,
    int tilesDropped = 1,
    bool readOnly = false,
    List<SolutionStep> solutionSteps = const [],
    List<SolveMove> alternatives = const [],
  }) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    provider = GameProvider();
    await tester.pumpWidget(
      ChangeNotifierProvider<GameProvider>.value(
        value: provider,
        child: MaterialApp(
          home: ResultScreen(
            beforeState: before,
            afterState: afterState ?? after,
            tilesDropped: tilesDropped,
            executionTimeMs: 17,
            readOnly: readOnly,
            solutionSteps: solutionSteps,
            alternatives: alternatives,
            solveRecord: record,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows the step walkthrough when the solver sent steps',
      (tester) async {
    await pumpResult(
      tester,
      solutionSteps: [
        SolutionStep(
          stepIndex: 0,
          type: SolutionStepType.placeFromRack,
          targetSetId: 'reds',
          tiles: [red(10)],
          description: 'Place red 10 on the run',
        ),
        SolutionStep(
          stepIndex: 1,
          type: SolutionStepType.formNewSet,
          tiles: [red(7)],
          description: 'Second step',
        ),
      ],
    );

    expect(find.byKey(const ValueKey('solution-steps')), findsOneWidget);
    expect(find.text('Step 1 of 2'), findsOneWidget);
    expect(find.text('Place red 10 on the run'), findsOneWidget);

    await tester.tap(find.text('Next Step'));
    await tester.pump();
    expect(find.text('Step 2 of 2'), findsOneWidget);
    expect(find.text('Second step'), findsOneWidget);
  });

  testWidgets('offers ranked moves and follows the one picked', (tester) async {
    final second = GameState(
      board: [
        ...before.board,
      ],
      rack: before.rack,
    );
    await pumpResult(
      tester,
      alternatives: [
        SolveMove(state: second, tilesUsedFromRack: 0, score: 0),
      ],
    );

    expect(find.byKey(const ValueKey('move-choices')), findsOneWidget);
    expect(find.text('Move 1 · 1 tile'), findsOneWidget);
    expect(find.text('Move 2 · 0 tiles · score 0'), findsOneWidget);
    expect(find.text('Tiles dropped from rack: 1'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('move-1')));
    await tester.pumpAndSettle();

    expect(find.text('Tiles dropped from rack: 0'), findsOneWidget);
    expect(find.byKey(const ValueKey('placed-from-rack')), findsNothing);
    expect(provider.gameState.rack, hasLength(2));
  });

  testWidgets('shows no move choices for a single solution', (tester) async {
    await pumpResult(tester);
    expect(find.byKey(const ValueKey('move-choices')), findsNothing);
  });

  testWidgets('hides the walkthrough when there are no steps', (tester) async {
    await pumpResult(tester);

    expect(find.byKey(const ValueKey('solution-steps')), findsNothing);
    expect(find.text('How to get there'), findsNothing);
  });

  testWidgets('shows before, after, placed tiles and the solve time',
      (tester) async {
    await pumpResult(tester);

    expect(find.text('Solution'), findsOneWidget);
    expect(find.text('Tiles dropped from rack: 1'), findsOneWidget);
    expect(find.text('Solved in 17 ms'), findsOneWidget);
    expect(find.text('After'), findsOneWidget);
    expect(find.text('Before'), findsOneWidget);

    final placed = tester
        .widgetList<TileView>(
          find.descendant(
            of: find.byKey(const ValueKey('placed-from-rack')),
            matching: find.byType(TileView),
          ),
        )
        .map((view) => view.tile.id);
    expect(placed, ['r10']);

    final highlighted = tester
        .widgetList<TileView>(find.byType(TileView))
        .where((view) => view.highlighted)
        .map((view) => view.tile.id);
    // Once in the "placed" list, once on the after board; never on "before".
    expect(highlighted, ['r10', 'r10']);
  });

  testWidgets('says what the server recorded with the solve', (tester) async {
    await pumpResult(tester);

    expect(
      find.text('Saved to history and published to community challenges. '
          '+1 on the leaderboard.'),
      findsOneWidget,
    );
    expect(find.text('Saving to history...'), findsNothing);
  });

  testWidgets('a position solved before adds nothing to the leaderboard',
      (tester) async {
    await pumpResult(
      tester,
      record: const SolveRecord(
        historyId: 'h2',
        challengeId: 'sol_x',
        pointsAdded: 0,
        totalTilesDropped: 12,
      ),
    );

    final note = tester.widget<Text>(find.byKey(const ValueKey('save-note')));
    expect(
        note.data, 'Saved to history and published to community challenges.');
  });

  testWidgets('a solve the server did not record says so', (tester) async {
    await pumpResult(tester, record: null);

    expect(
      find.text('Could not save: the server did not record this game.'),
      findsOneWidget,
    );
  });

  testWidgets('history view shows no save state', (tester) async {
    await pumpResult(tester, record: null, readOnly: true);

    expect(find.text('Game details'), findsOneWidget);
    expect(find.byKey(const ValueKey('save-note')), findsNothing);
    expect(find.textContaining('Could not save'), findsNothing);
  });

  testWidgets('no possible move says so plainly', (tester) async {
    await pumpResult(
      tester,
      record: const SolveRecord(
        historyId: 'h3',
        challengeId: null,
        pointsAdded: 0,
        totalTilesDropped: 12,
      ),
      afterState: before,
      tilesDropped: 0,
    );

    expect(find.text('No legal move this turn.'), findsOneWidget);
    expect(
      find.text(
          'None of your tiles fit on the board. Keep them and draw a tile.'),
      findsOneWidget,
    );
    expect(find.text('The board is unchanged.'), findsOneWidget);
  });

  testWidgets(
      'a challenge attempt shows a saving state until the server answers',
      (tester) async {
    final pending = Completer<http.Response>();
    Map<String, dynamic>? sent;
    final api = ApiService(
      solveUrl: 'http://127.0.0.1:8000/solve',
      idToken: () async => 'token',
      client: MockClient((request) {
        sent = jsonDecode(request.body) as Map<String, dynamic>;
        expect(request.url.path, '/arena/submit');
        expect(request.headers['Authorization'], 'Bearer token');
        return pending.future;
      }),
    );
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<GameProvider>(
        create: (_) => GameProvider(),
        child: MaterialApp(
          home: ResultScreen(
            beforeState: before,
            afterState: after,
            tilesDropped: 1,
            algorithmScore: 1,
            challengeId: 'c1',
            api: api,
          ),
        ),
      ),
    );

    expect(find.text('Saving to history...'), findsOneWidget);
    expect(sent!['challenge_id'], 'c1');
    expect(sent!['board'], [for (final set in after.board) set.toJson()]);
    pending.complete(http.Response(
      jsonEncode({
        'attempt_id': 'a1',
        'challenge_id': 'c1',
        'tiles_placed': 1,
        'algorithm_score': 1,
        'score': 0,
        'beat_algorithm': false,
        'previous_best': 0,
        'points_added': 1,
        'total_tiles_dropped': 13,
      }),
      200,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Saving to history...'), findsNothing);
    expect(
        find.text('Saved to history. +1 on the leaderboard.'), findsOneWidget);
  });
}

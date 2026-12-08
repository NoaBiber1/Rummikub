import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/result_screen.dart';
import 'package:rummikub_assistant/services/firebase_service.dart';
import 'package:rummikub_assistant/widgets/rummikub_tiles.dart';

class FakeFirebaseService extends FirebaseService {
  FakeFirebaseService({this.error});

  final Object? error;
  final saved = <(GameState before, GameState after, int tiles)>[];
  final savedSteps = <List<SolutionStep>>[];

  @override
  Future<void> saveSolverSolution({
    required GameState beforeState,
    required GameState afterState,
    required int tilesDropped,
    List<SolutionStep> solutionSteps = const [],
    bool firstMeld = false,
  }) async {
    saved.add((beforeState, afterState, tilesDropped));
    savedSteps.add(solutionSteps);
    if (error != null) throw error!;
  }
}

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
    required FakeFirebaseService firebase,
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
            firebaseService: firebase,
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
      firebase: FakeFirebaseService(),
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
    expect(find.text('How to play it'), findsOneWidget);
    // Every step at once, in a few words; no paging, no set ids.
    expect(find.byKey(const ValueKey('step-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('step-2')), findsOneWidget);
    expect(find.text('From your rack, add to the run'), findsOneWidget);
    expect(find.text('Next Step'), findsNothing);
    expect(find.textContaining('reds'), findsNothing);
  });

  testWidgets('saves the walkthrough with the game', (tester) async {
    final firebase = FakeFirebaseService();
    final step = SolutionStep(
      stepIndex: 0,
      type: SolutionStepType.placeFromRack,
      targetSetId: 'reds',
      tiles: [red(10)],
      description: 'Place red 10 on the run',
    );
    await pumpResult(tester, firebase: firebase, solutionSteps: [step]);

    expect(firebase.savedSteps.single.single.description,
        'Place red 10 on the run');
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
      firebase: FakeFirebaseService(),
      alternatives: [
        SolveMove(state: second, tilesUsedFromRack: 0, score: 0),
      ],
    );

    expect(find.byKey(const ValueKey('move-choices')), findsOneWidget);
    expect(find.text('Move 1 · 1 tile'), findsOneWidget);
    expect(find.text('Move 2 · 0 tiles'), findsOneWidget);
    expect(find.text('Place 1 tile from your rack'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('move-1')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('no-move-note')), findsOneWidget);
    expect(find.byKey(const ValueKey('placed-from-rack')), findsNothing);
    expect(provider.gameState.rack, hasLength(2));
  });

  testWidgets('shows no move choices for a single solution', (tester) async {
    await pumpResult(tester, firebase: FakeFirebaseService());
    expect(find.byKey(const ValueKey('move-choices')), findsNothing);
  });

  testWidgets('hides the walkthrough when there are no steps', (tester) async {
    await pumpResult(tester, firebase: FakeFirebaseService());

    expect(find.byKey(const ValueKey('solution-steps')), findsNothing);
    expect(find.text('How to play it'), findsNothing);
  });

  testWidgets('shows after, placed tiles and a folded before; no timings',
      (tester) async {
    final firebase = FakeFirebaseService();
    await pumpResult(tester, firebase: firebase);

    expect(find.text('Solution'), findsOneWidget);
    expect(find.text('Place 1 tile from your rack'), findsOneWidget);
    expect(find.textContaining('ms'), findsNothing);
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

    // Before is folded away until asked for.
    expect(find.byKey(const ValueKey('rack_strip')), findsOneWidget);
    await tester.tap(find.text('Before'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rack_strip')), findsNWidgets(2));
  });

  testWidgets('a successful solve is saved to history once', (tester) async {
    final firebase = FakeFirebaseService();
    await pumpResult(tester, firebase: firebase);

    expect(firebase.saved, hasLength(1));
    final (savedBefore, savedAfter, tiles) = firebase.saved.single;
    expect(identical(savedBefore, before), isTrue);
    expect(identical(savedAfter, after), isTrue);
    expect(tiles, 1);
    expect(
      find.text('Saved to your history and shared as a community challenge.'),
      findsOneWidget,
    );
    expect(provider.gameState.rack.map((tile) => tile.id), ['b2']);
  });

  testWidgets('a failed save shows a readable message', (tester) async {
    final firebase = FakeFirebaseService(
      error: Exception('You must be signed in.'),
    );
    await pumpResult(tester, firebase: firebase);

    expect(find.text('Could not save: You must be signed in.'), findsOneWidget);
    expect(find.textContaining('Exception'), findsNothing);
  });

  testWidgets('history view does not save again', (tester) async {
    final firebase = FakeFirebaseService();
    await pumpResult(tester, firebase: firebase, readOnly: true);

    expect(firebase.saved, isEmpty);
    expect(find.text('Game details'), findsOneWidget);
  });

  testWidgets('no possible move says so plainly', (tester) async {
    final firebase = FakeFirebaseService();
    await pumpResult(
      tester,
      firebase: firebase,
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

  testWidgets('shows a saving state until the save finishes', (tester) async {
    final pending = Completer<void>();
    final firebase = _SlowFirebaseService(pending.future);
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
            firebaseService: firebase,
          ),
        ),
      ),
    );

    expect(find.text('Saving...'), findsOneWidget);
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('Saving...'), findsNothing);
  });
}

class _SlowFirebaseService extends FirebaseService {
  _SlowFirebaseService(this._done);

  final Future<void> _done;

  @override
  Future<void> saveSolverSolution({
    required GameState beforeState,
    required GameState afterState,
    required int tilesDropped,
    List<SolutionStep> solutionSteps = const [],
    bool firstMeld = false,
  }) =>
      _done;
}

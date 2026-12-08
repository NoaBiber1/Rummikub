import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/results_screen.dart';
import 'package:rummikub_assistant/services/firebase_service.dart';
import 'package:rummikub_assistant/widgets/rummikub_tiles.dart';
import 'package:rummikub_assistant/widgets/solutions_sidebar.dart';

/// Firestore stand-in that records what the page asked to save.
class FakeFirebaseService extends FirebaseService {
  FakeFirebaseService({this.error});

  final Object? error;
  final saved = <(GameState before, GameState after, int tiles)>[];
  final savedSteps = <List<SolutionStep>>[];
  final savedTimedOut = <bool>[];

  @override
  Future<void> saveSolverSolution({
    required GameState beforeState,
    required GameState afterState,
    required int tilesDropped,
    List<SolutionStep> solutionSteps = const [],
    bool firstMeld = false,
    bool timedOut = false,
  }) async {
    saved.add((beforeState, afterState, tilesDropped));
    savedSteps.add(solutionSteps);
    savedTimedOut.add(timedOut);
    if (error != null) throw error!;
  }
}

Tile red(int value) => Tile(id: 'r$value', color: 'RED', value: value);
final blue2 = Tile(id: 'b2', color: 'BLUE', value: 2);

TileSet reds(List<int> values) => TileSet(
      id: 'reds',
      type: 'RUN',
      tiles: [for (final value in values) red(value)],
    );

/// The position that was solved: a red run 7-8-9, and a rack of red 10,
/// red 6 and blue 2.
final before = GameState(
  board: [
    reds([7, 8, 9])
  ],
  rack: [red(10), red(6), blue2],
);

SolutionStep step(String description) => SolutionStep(
      stepIndex: 0,
      type: SolutionStepType.placeFromRack,
      targetSetId: 'reds',
      tiles: [red(10)],
      description: description,
    );

/// Move 1 plays the 6 and the 10 (2 tiles, value 16).
final move1 = SolveMove(
  id: 1,
  state: GameState(board: [
    reds([6, 7, 8, 9, 10])
  ], rack: [
    blue2
  ]),
  tilesUsedFromRack: 2,
  valueSum: 16,
);

/// Move 2 plays only the 10 (1 tile, value 10).
final move2 = SolveMove(
  id: 2,
  state: GameState(board: [
    reds([7, 8, 9, 10])
  ], rack: [
    red(6),
    blue2
  ]),
  tilesUsedFromRack: 1,
  valueSum: 10,
  solutionSteps: [step('Steps of move two')],
);

/// Move 3 plays only the 6 (1 tile, value 6).
final move3 = SolveMove(
  id: 3,
  state: GameState(board: [
    reds([6, 7, 8, 9])
  ], rack: [
    red(10),
    blue2
  ]),
  tilesUsedFromRack: 1,
  valueSum: 6,
);

const wideScreen = Size(900, 2600);
const phoneScreen = Size(390, 844);

void main() {
  late GameProvider provider;

  Future<void> pumpResults(
    WidgetTester tester, {
    required FirebaseService firebase,
    required List<SolveMove> moves,
    bool timedOut = false,
    bool readOnly = false,
    bool firstMeld = false,
    Size size = wideScreen,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    provider = GameProvider();
    await tester.pumpWidget(
      ChangeNotifierProvider<GameProvider>.value(
        value: provider,
        child: MaterialApp(
          home: ResultsScreen(
            beforeState: before,
            moves: moves,
            timedOut: timedOut,
            // History has no solve time.
            executionTimeMs: readOnly ? null : 17,
            readOnly: readOnly,
            firstMeld: firstMeld,
            firebaseService: firebase,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder entry(int index) => find.byKey(ValueKey('solution-$index'));
  Finder inEntry(int index, Finder matching) =>
      find.descendant(of: entry(index), matching: matching);
  final sidebar = find.byKey(const ValueKey('solutions-sidebar'));

  /// Ids of the tiles shown as placed from the rack.
  Iterable<String> placedIds(WidgetTester tester) => tester
      .widgetList<TileView>(find.descendant(
        of: find.byKey(const ValueKey('placed-from-rack')),
        matching: find.byType(TileView),
      ))
      .map((view) => view.tile.id);

  Color statusDotColor(WidgetTester tester) {
    final dot = tester.widget<Container>(
      find.byKey(const ValueKey('solve-status-dot')),
    );
    return (dot.decoration! as BoxDecoration).color!;
  }

  group('the solutions sidebar', () {
    testWidgets('lists every move in rank order, the first one selected',
        (tester) async {
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: [move1, move2, move3],
      );

      expect(find.text('Results'), findsOneWidget);
      expect(find.text('Solutions'), findsOneWidget);
      // Each entry: rank, tiles dropped, sum of their values.
      expect(inEntry(0, find.text('1')), findsOneWidget);
      expect(inEntry(0, find.text('2 tiles')), findsOneWidget);
      expect(inEntry(0, find.text('Value sum: 16')), findsOneWidget);
      expect(inEntry(1, find.text('2')), findsOneWidget);
      expect(inEntry(1, find.text('1 tile')), findsOneWidget);
      expect(inEntry(1, find.text('Value sum: 10')), findsOneWidget);
      expect(inEntry(2, find.text('3')), findsOneWidget);
      expect(inEntry(2, find.text('Value sum: 6')), findsOneWidget);
      expect(entry(3), findsNothing);

      // Rank order, top to bottom.
      expect(tester.getTopLeft(entry(0)).dy,
          lessThan(tester.getTopLeft(entry(1)).dy));
      expect(tester.getTopLeft(entry(1)).dy,
          lessThan(tester.getTopLeft(entry(2)).dy));

      // Only the first is marked, and it is the one shown in full.
      expect(inEntry(0, find.byIcon(Icons.check)), findsOneWidget);
      expect(inEntry(1, find.byIcon(Icons.check)), findsNothing);
      expect(find.text('Solution 1'), findsOneWidget);
      expect(find.text('Tiles dropped from rack: 2'), findsOneWidget);
      expect(placedIds(tester), ['r10', 'r6']);
    });

    testWidgets('is at the top left, beside the solution', (tester) async {
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: [move1, move2],
      );

      final sidebarRect = tester.getRect(sidebar);
      final headline = tester.getRect(find.text('Solution 1'));
      expect(sidebarRect.left, 16);
      expect(sidebarRect.right, lessThan(headline.left));
      expect(sidebarRect.top, lessThan(headline.top));
    });

    testWidgets('selecting another move shows that move in full',
        (tester) async {
      final firebase = FakeFirebaseService();
      await pumpResults(tester, firebase: firebase, moves: [move1, move2]);
      expect(find.text('Steps of move two'), findsNothing);

      await tester.tap(entry(1));
      await tester.pumpAndSettle();

      // The mark moved.
      expect(inEntry(0, find.byIcon(Icons.check)), findsNothing);
      expect(inEntry(1, find.byIcon(Icons.check)), findsOneWidget);
      // Headline, placed tiles, steps and the board after are move 2's.
      expect(find.text('Solution 2'), findsOneWidget);
      expect(find.text('Tiles dropped from rack: 1'), findsOneWidget);
      expect(placedIds(tester), ['r10']);
      expect(find.text('Steps of move two'), findsOneWidget);
      final highlighted = tester
          .widgetList<TileView>(find.byType(TileView))
          .where((view) => view.highlighted)
          .map((view) => view.tile.id);
      // Once in the "placed" list, once on the after board.
      expect(highlighted, ['r10', 'r10']);

      // The game goes on from the move picked; history got move 1.
      expect(provider.gameState.rack.map((tile) => tile.id), ['r6', 'b2']);
      expect(firebase.saved, hasLength(1));
      expect(identical(firebase.saved.single.$2, move1.state), isTrue);
      expect(firebase.saved.single.$3, 2);

      // And back again.
      await tester.tap(entry(0));
      await tester.pumpAndSettle();
      expect(find.text('Solution 1'), findsOneWidget);
      expect(provider.gameState.rack.map((tile) => tile.id), ['b2']);
    });

    testWidgets('marks the selected entry for screen readers', (tester) async {
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: [move1, move2],
      );

      bool? selected(int index) => tester
          .widget<Semantics>(inEntry(index, find.byType(Semantics)).first)
          .properties
          .selected;
      expect(selected(0), isTrue);
      expect(selected(1), isFalse);
    });

    testWidgets('a single move is one selected entry', (tester) async {
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: [move1],
      );

      expect(entry(0), findsOneWidget);
      expect(entry(1), findsNothing);
      expect(inEntry(0, find.byIcon(Icons.check)), findsOneWidget);
      // No number in the headline when there is nothing to choose from.
      expect(find.text('Solution'), findsOneWidget);
    });

    testWidgets('stays in place while the solution scrolls', (tester) async {
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: [move1, move2],
        size: const Size(900, 600),
      );
      final at = tester.getRect(sidebar);
      final headlineAt = tester.getRect(find.text('Solution 1'));

      await tester.drag(find.text('Solution 1'), const Offset(0, -200));
      await tester.pumpAndSettle();

      expect(tester.getRect(sidebar), at);
      expect(tester.getRect(find.text('Solution 1')).top,
          lessThan(headlineAt.top));
    });

    testWidgets('is not shown for a game from history', (tester) async {
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: [move1],
        readOnly: true,
      );

      expect(sidebar, findsNothing);
      expect(find.byKey(const ValueKey('solve-status')), findsNothing);
      expect(find.text('Game details'), findsOneWidget);
    });
  });

  group('the status of the solve', () {
    testWidgets('a completed solve has a green dot and its time',
        (tester) async {
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: [move1],
      );

      expect(find.text('Completed in 17 ms'), findsOneWidget);
      expect(statusDotColor(tester), SolveStatusLine.completedColor);
      expect(find.textContaining('Timed out'), findsNothing);
      // The status is above the list.
      expect(
        tester.getRect(find.byKey(const ValueKey('solve-status'))).bottom,
        lessThanOrEqualTo(tester.getRect(entry(0)).top),
      );
    });

    testWidgets('a time-out with moves has a red dot and a warning',
        (tester) async {
      final firebase = FakeFirebaseService();
      await pumpResults(
        tester,
        firebase: firebase,
        moves: [move1, move2],
        timedOut: true,
      );

      expect(
        find.text('Timed out. The result may be incomplete.'),
        findsOneWidget,
      );
      expect(statusDotColor(tester), SolveStatusLine.timedOutColor);
      expect(find.textContaining('Completed in'), findsNothing);
      // The moves that were found are still offered.
      expect(entry(1), findsOneWidget);
      expect(find.text('Solution 1'), findsOneWidget);

      // Saved to history with the time-out flag; the note does not claim
      // that a challenge was published.
      expect(firebase.saved, hasLength(1));
      expect(firebase.savedTimedOut, [true]);
      final note = tester.widget<Text>(find.byKey(const ValueKey('save-note')));
      expect(note.data, 'Saved to history.');
    });

    testWidgets('a completed solve is saved without the time-out flag',
        (tester) async {
      final firebase = FakeFirebaseService();
      await pumpResults(tester, firebase: firebase, moves: [move1]);
      expect(firebase.savedTimedOut, [false]);
    });

    test('the time is shown in a readable unit', () {
      expect(formatSolveTime(0), '0 ms');
      expect(formatSolveTime(12), '12 ms');
      expect(formatSolveTime(999), '999 ms');
      expect(formatSolveTime(1000), '1.0 s');
      expect(formatSolveTime(1449), '1.4 s');
      expect(formatSolveTime(3000), '3.0 s');
    });
  });

  group('no moves', () {
    testWidgets('without a time-out the player is told to draw',
        (tester) async {
      final firebase = FakeFirebaseService();
      await pumpResults(tester, firebase: firebase, moves: const []);

      expect(find.text('No legal move this turn.'), findsOneWidget);
      expect(
        find.text(
            'None of your tiles fit on the board. Keep them and draw a tile.'),
        findsOneWidget,
      );
      // The sidebar still shows how the solve went.
      expect(find.text('Completed in 17 ms'), findsOneWidget);
      expect(find.text('No solutions'), findsOneWidget);
      expect(entry(0), findsNothing);
      // One board, the unchanged position; nothing about a move.
      expect(find.text('Board and rack'), findsOneWidget);
      expect(find.byType(GameBoardView), findsOneWidget);
      expect(find.text('After'), findsNothing);
      expect(find.text('Placed from your rack'), findsNothing);

      // Saved as a turn that dropped nothing, and the game is not touched.
      final (savedBefore, savedAfter, tiles) = firebase.saved.single;
      expect(identical(savedBefore, before), isTrue);
      expect(identical(savedAfter, before), isTrue);
      expect(tiles, 0);
      expect(find.text('Saved to history.'), findsOneWidget);
      expect(provider.gameState.rack, isEmpty);
    });

    testWidgets('on a first meld the advice names the 30-point rule',
        (tester) async {
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: const [],
        firstMeld: true,
      );

      expect(find.text('No legal move this turn.'), findsOneWidget);
      expect(
        find.textContaining('no new sets worth 30 points'),
        findsOneWidget,
      );
      expect(find.textContaining('Turn off First meld'), findsOneWidget);
    });

    testWidgets('with a time-out the page does not say there is no move',
        (tester) async {
      final firebase = FakeFirebaseService();
      await pumpResults(
        tester,
        firebase: firebase,
        moves: const [],
        timedOut: true,
      );

      expect(find.text('The search ran out of time.'), findsOneWidget);
      expect(find.textContaining('there may still be one'), findsOneWidget);
      expect(find.textContaining('No legal move'), findsNothing);
      expect(find.textContaining('draw'), findsNothing);
      expect(
        find.text('Timed out. The result may be incomplete.'),
        findsOneWidget,
      );
      expect(statusDotColor(tester), SolveStatusLine.timedOutColor);
      expect(find.text('Board and rack'), findsOneWidget);

      // Nothing was found, so nothing is saved and nothing is pending.
      expect(firebase.saved, isEmpty);
      expect(find.text('Saving to history...'), findsNothing);
      expect(find.byKey(const ValueKey('save-note')), findsNothing);
    });
  });

  group('on a phone', () {
    testWidgets('the solutions are a strip above the solution', (tester) async {
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: [move1, move2, move3],
        size: phoneScreen,
      );

      expect(tester.takeException(), isNull);
      final strip = tester.getRect(sidebar);
      // Full width, above the solution, with the status line in it.
      expect(strip.left, 16);
      expect(strip.right, phoneScreen.width - 16);
      expect(strip.bottom,
          lessThanOrEqualTo(tester.getRect(find.text('Solution 1')).top));
      expect(find.text('Completed in 17 ms'), findsOneWidget);
      // The strip has no title, and its entries sit side by side.
      expect(find.text('Solutions'), findsNothing);
      expect(tester.getTopLeft(entry(0)).dy, tester.getTopLeft(entry(1)).dy);
      expect(tester.getTopLeft(entry(0)).dx,
          lessThan(tester.getTopLeft(entry(1)).dx));
    });

    testWidgets('a solution is picked by tapping it in the strip',
        (tester) async {
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: [move1, move2, move3],
        size: phoneScreen,
      );

      await tester.tap(entry(1));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Solution 2'), findsOneWidget);
      expect(inEntry(1, find.byIcon(Icons.check)), findsOneWidget);
    });

    testWidgets('the strip stays in place while the solution scrolls',
        (tester) async {
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: [move1, move2, move3],
        size: phoneScreen,
      );
      final at = tester.getRect(sidebar);
      final headlineAt = tester.getRect(find.text('Solution 1'));

      await tester.drag(find.text('Solution 1'), const Offset(0, -150));
      await tester.pumpAndSettle();

      expect(tester.getRect(sidebar), at);
      // The solution did scroll (its headline may be out of view by now).
      final headline = find.text('Solution 1');
      expect(
        headline.evaluate().isEmpty ||
            tester.getRect(headline).top < headlineAt.top,
        isTrue,
      );
    });

    testWidgets('the empty states fit too', (tester) async {
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: const [],
        timedOut: true,
        size: phoneScreen,
      );

      expect(tester.takeException(), isNull);
      expect(find.text('The search ran out of time.'), findsOneWidget);
      expect(find.text('No solutions'), findsOneWidget);
    });
  });

  group('the selected move in full', () {
    testWidgets('shows the step walkthrough when the solver sent steps',
        (tester) async {
      final withSteps = SolveMove(
        id: 1,
        state: move1.state,
        tilesUsedFromRack: 2,
        valueSum: 16,
        solutionSteps: [
          step('Place red 10 on the run'),
          SolutionStep(
            stepIndex: 1,
            type: SolutionStepType.formNewSet,
            tiles: [red(7)],
            description: 'Second step',
          ),
        ],
      );
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: [withSteps],
      );

      expect(find.byKey(const ValueKey('solution-steps')), findsOneWidget);
      expect(find.text('Step 1 of 2'), findsOneWidget);
      expect(find.text('Place red 10 on the run'), findsOneWidget);

      await tester.tap(find.text('Next Step'));
      await tester.pump();
      expect(find.text('Step 2 of 2'), findsOneWidget);
      expect(find.text('Second step'), findsOneWidget);
    });

    testWidgets('saves the best move\'s walkthrough with the game',
        (tester) async {
      final firebase = FakeFirebaseService();
      final withSteps = SolveMove(
        id: 1,
        state: move1.state,
        tilesUsedFromRack: 2,
        valueSum: 16,
        solutionSteps: [step('Place red 10 on the run')],
      );
      await pumpResults(tester, firebase: firebase, moves: [withSteps, move2]);

      expect(firebase.savedSteps.single.single.description,
          'Place red 10 on the run');
    });

    testWidgets('hides the walkthrough when there are no steps',
        (tester) async {
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: [move1],
      );

      expect(find.byKey(const ValueKey('solution-steps')), findsNothing);
      expect(find.text('How to get there'), findsNothing);
    });

    testWidgets('shows before, after and the placed tiles', (tester) async {
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: [move1],
      );

      expect(find.text('Tiles dropped from rack: 2'), findsOneWidget);
      expect(find.text('After'), findsOneWidget);
      expect(find.text('Before'), findsOneWidget);
      expect(placedIds(tester), ['r10', 'r6']);

      final highlighted = tester
          .widgetList<TileView>(find.byType(TileView))
          .where((view) => view.highlighted)
          .map((view) => view.tile.id);
      // In the "placed" list in rack order, on the after board in board
      // order; never on "before".
      expect(highlighted, ['r10', 'r6', 'r6', 'r10']);
    });
  });

  group('saving', () {
    testWidgets('a successful solve is saved to history once', (tester) async {
      final firebase = FakeFirebaseService();
      await pumpResults(tester, firebase: firebase, moves: [move1, move2]);

      expect(firebase.saved, hasLength(1));
      final (savedBefore, savedAfter, tiles) = firebase.saved.single;
      expect(identical(savedBefore, before), isTrue);
      expect(identical(savedAfter, move1.state), isTrue);
      expect(tiles, 2);
      expect(
        find.text('Saved to history and published to community challenges.'),
        findsOneWidget,
      );
      expect(provider.gameState.rack.map((tile) => tile.id), ['b2']);
    });

    testWidgets('a failed save shows a readable message', (tester) async {
      final firebase = FakeFirebaseService(
        error: Exception('You must be signed in.'),
      );
      await pumpResults(tester, firebase: firebase, moves: [move1]);

      expect(
          find.text('Could not save: You must be signed in.'), findsOneWidget);
      expect(find.textContaining('Exception'), findsNothing);
    });

    testWidgets('history view does not save again', (tester) async {
      final firebase = FakeFirebaseService();
      await pumpResults(
        tester,
        firebase: firebase,
        moves: [move1],
        readOnly: true,
      );

      expect(firebase.saved, isEmpty);
      expect(find.text('Game details'), findsOneWidget);
      expect(find.text('Solved with timeout'), findsNothing);
    });

    testWidgets('a game from history that timed out says so', (tester) async {
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: [move1],
        readOnly: true,
        timedOut: true,
      );

      expect(find.text('Solved with timeout'), findsOneWidget);
    });

    testWidgets('a game from history with no move says so plainly',
        (tester) async {
      // History stores a turn without a move as one move that drops nothing.
      await pumpResults(
        tester,
        firebase: FakeFirebaseService(),
        moves: [SolveMove(state: before, tilesUsedFromRack: 0)],
        readOnly: true,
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
      await pumpResultsWithoutSettling(
        tester,
        firebase: _SlowFirebaseService(pending.future),
      );

      expect(find.text('Saving to history...'), findsOneWidget);
      pending.complete();
      await tester.pumpAndSettle();
      expect(find.text('Saving to history...'), findsNothing);
    });
  });
}

/// Pumps the page once, so a save that is still running can be observed.
Future<void> pumpResultsWithoutSettling(
  WidgetTester tester, {
  required FirebaseService firebase,
}) async {
  tester.view.physicalSize = wideScreen;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<GameProvider>(
      create: (_) => GameProvider(),
      child: MaterialApp(
        home: ResultsScreen(
          beforeState: before,
          moves: [move1],
          executionTimeMs: 17,
          firebaseService: firebase,
        ),
      ),
    ),
  );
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
    bool timedOut = false,
  }) =>
      _done;
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/results_screen.dart';
import 'package:rummikub_assistant/utils/user_messages.dart';
import 'package:rummikub_assistant/widgets/rummikub_tiles.dart';
import 'package:rummikub_assistant/widgets/solutions_sidebar.dart';

/// What the server answers in `record` after `/solve` with `record: true`.
SolveRecord savedRecord({String? challengeId = 'sol_x', int points = 0}) =>
    SolveRecord(
      historyId: 'h1',
      challengeId: challengeId,
      pointsAdded: points,
      totalTilesDropped: 10 + points,
    );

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
    // The server saved the solve; null when it did not (or after a time-out
    // with no move, when it saves nothing).
    SolveRecord? record,
    bool recorded = true,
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
            solveRecord: record ?? (recorded ? savedRecord() : null),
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
      expect(find.text('Place 2 tiles from your rack'), findsOneWidget);
      expect(placedIds(tester), ['r10', 'r6']);
    });

    testWidgets('is at the top left, beside the solution', (tester) async {
      await pumpResults(
        tester,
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
      await pumpResults(tester, moves: [move1, move2]);
      expect(find.byTooltip('Steps of move two'), findsNothing);

      await tester.tap(entry(1));
      await tester.pumpAndSettle();

      // The mark moved.
      expect(inEntry(0, find.byIcon(Icons.check)), findsNothing);
      expect(inEntry(1, find.byIcon(Icons.check)), findsOneWidget);
      // Headline, placed tiles, steps and the board after are move 2's.
      expect(find.text('Solution 2'), findsOneWidget);
      expect(find.text('Place 1 tile from your rack'), findsOneWidget);
      expect(placedIds(tester), ['r10']);
      expect(find.byTooltip('Steps of move two'), findsOneWidget);
      final highlighted = tester
          .widgetList<TileView>(find.byType(TileView))
          .where((view) => view.highlighted)
          .map((view) => view.tile.id);
      // In the "placed" list, in the step that plays it and on the after
      // board.
      expect(highlighted, ['r10', 'r10', 'r10']);

      // Selecting only shows the move: nothing is applied to the game until
      // the player plays it, and the Play button names the move shown. (The
      // server saved move 1 as it solved: backend
      // tests/test_solve_record.py.)
      expect(provider.gameState.rack, isEmpty);
      expect(find.text('Play solution 2 on my board'), findsOneWidget);
      expect(find.byKey(const ValueKey('choose-hint')), findsOneWidget);

      // And back again.
      await tester.tap(entry(0));
      await tester.pumpAndSettle();
      expect(find.text('Solution 1'), findsOneWidget);
      expect(find.text('Play solution 1 on my board'), findsOneWidget);
      expect(provider.gameState.rack, isEmpty);
    });

    testWidgets('marks the selected entry for screen readers', (tester) async {
      await pumpResults(
        tester,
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
      // After a time-out the server saves move 1 and publishes it, as after
      // any other solve.
      await pumpResults(
        tester,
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

      // Saved and shared as a challenge, as after a solve that finished.
      final note = tester.widget<Text>(find.byKey(const ValueKey('save-note')));
      expect(
        note.data,
        'Saved to your history and shared as a community challenge.',
      );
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
      await pumpResults(
        tester,
        record: savedRecord(challengeId: null),
        moves: const [],
      );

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
      expect(find.text('Saved to your history.'), findsOneWidget);
      expect(provider.gameState.rack, isEmpty);
    });

    testWidgets('on a first meld the advice names the 30-point rule',
        (tester) async {
      await pumpResults(
        tester,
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
      await pumpResults(
        tester,
        recorded: false,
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

      // Nothing was found, so the server saved nothing; that is not an
      // error and nothing is pending.
      expect(find.text('Saving...'), findsNothing);
      expect(find.text(UserMessages.saveFailed), findsNothing);
      expect(find.byKey(const ValueKey('save-note')), findsNothing);
    });
  });

  group('on a phone', () {
    testWidgets('the solutions are a strip above the solution', (tester) async {
      await pumpResults(
        tester,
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
        moves: [withSteps],
      );

      expect(find.byKey(const ValueKey('solution-steps')), findsOneWidget);
      // Every step at once; the solver's wording is one hover away.
      expect(find.text('How to play it'), findsOneWidget);
      expect(find.byKey(const ValueKey('step-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('step-2')), findsOneWidget);
      expect(find.byTooltip('Place red 10 on the run'), findsOneWidget);
      expect(find.byTooltip('Second step'), findsOneWidget);
    });

    testWidgets('the walkthrough and both boards name sets the same way',
        (tester) async {
      final withSteps = SolveMove(
        id: 1,
        state: move1.state,
        tilesUsedFromRack: 2,
        valueSum: 16,
        solutionSteps: [step('Place red 10 on the run')],
      );
      await pumpResults(tester, moves: [withSteps, move2]);

      // The red run was the first set on the table: "Set 1", never its id.
      expect(find.text('From your rack, add to Set 1'), findsOneWidget);
      expect(find.text('Set 1  ·  Run'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('before')));
      await tester.pumpAndSettle();
      expect(find.text('Set 1  ·  Run'), findsNWidgets(2));
      expect(find.textContaining('reds'), findsNothing);
    });

    testWidgets('a new set is never named by its id (SCRUM-138)',
        (tester) async {
      // The case from the bug report: the move lays down a new run whose
      // id is a UUID.
      const uuid = '5a1dc13d-24a8-5e8c-829d-d80ebf2e65c1';
      final newRun = TileSet(
        id: uuid,
        type: 'RUN',
        tiles: [red(10), red(11), red(12)],
      );
      final withNewSet = SolveMove(
        id: 1,
        state: GameState(board: [
          reds([7, 8, 9]),
          newRun
        ], rack: [
          blue2
        ]),
        tilesUsedFromRack: 3,
        valueSum: 33,
        solutionSteps: [
          SolutionStep(
            stepIndex: 0,
            type: SolutionStepType.formNewSet,
            targetSetId: uuid,
            tiles: newRun.tiles,
            description: 'Form a new run with Red 10, Red 11, Red 12',
          ),
        ],
      );
      await pumpResults(tester, moves: [withNewSet]);

      expect(find.text('Make New set 1'), findsOneWidget);
      final uuidLike =
          RegExp(r'[0-9a-f]{8}-[0-9a-f]{4}-', caseSensitive: false);
      for (final text in tester.widgetList<Text>(find.byType(Text))) {
        final shown = text.data ?? text.textSpan?.toPlainText() ?? '';
        expect(shown.contains(uuidLike), isFalse, reason: shown);
      }
    });

    testWidgets('hides the walkthrough when there are no steps',
        (tester) async {
      await pumpResults(
        tester,
        moves: [move1],
      );

      expect(find.byKey(const ValueKey('solution-steps')), findsNothing);
      expect(find.text('How to play it'), findsNothing);
    });

    testWidgets('shows before, after and the placed tiles', (tester) async {
      await pumpResults(
        tester,
        moves: [move1],
      );

      expect(find.text('Place 2 tiles from your rack'), findsOneWidget);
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
    testWidgets('the server\'s record is shown once the page opens',
        (tester) async {
      await pumpResults(
        tester,
        record: savedRecord(points: 2),
        moves: [move1, move2],
      );

      expect(
        find.text('Saved to your history and shared as a community '
            'challenge. +2 on the leaderboard.'),
        findsOneWidget,
      );
      expect(find.text('Saving...'), findsNothing);
    });

    testWidgets('a solve the server did not record says so', (tester) async {
      await pumpResults(tester, recorded: false, moves: [move1]);

      expect(
        find.text(UserMessages.saveFailed),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('save-note')), findsNothing);
    });

    testWidgets('history view does not save again', (tester) async {
      await pumpResults(
        tester,
        recorded: false,
        moves: [move1],
        readOnly: true,
      );

      expect(find.byKey(const ValueKey('save-note')), findsNothing);
      expect(find.text(UserMessages.saveFailed), findsNothing);
      expect(find.text('Game details'), findsOneWidget);
      expect(find.text('Solved with timeout'), findsNothing);
    });

    testWidgets('a game from history that timed out says so', (tester) async {
      await pumpResults(
        tester,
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
  });
}

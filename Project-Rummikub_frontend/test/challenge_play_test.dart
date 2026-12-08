import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/logic/game_state_fingerprint.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/community_challenge_screen.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';
import 'package:rummikub_assistant/screens/result_screen.dart';
import 'package:rummikub_assistant/services/firebase_service.dart';
import 'package:rummikub_assistant/widgets/rack_widget.dart';
import 'package:rummikub_assistant/widgets/table_set.dart';

import 'correction_editing_test.dart' show dragTo;

Tile tile(String id, String color, int value) =>
    Tile(id: id, color: color, value: value);

final run = TileSet(id: 's1', type: 'RUN', tiles: [
  tile('r4', 'RED', 4),
  tile('r5', 'RED', 5),
  tile('r6', 'RED', 6),
]);

final initial = GameState(
  board: [run],
  rack: [tile('r3', 'RED', 3), tile('r7', 'RED', 7)],
);

ArenaChallenge challenge({int score = 2}) => ArenaChallenge(
      id: 'c1',
      title: 'Solver',
      initialState: initial,
      algorithmScore: score,
      algorithmAfterState: initial,
    );

class FakeArena extends FirebaseService {
  FakeArena({this.counted = true, this.challenges = const [], this.best});

  final bool counted;
  final List<ArenaChallenge> challenges;
  final Map<String, int>? best;

  @override
  Future<List<ArenaChallenge>> getArenaChallenges() async => challenges;

  @override
  Future<Map<String, int>> getMyBestAttempts() async =>
      best ?? (throw Exception('offline'));

  final attempts = <(int tiles, GameState? algorithmAfter, bool firstMeld)>[];
  final solves = <int>[];

  @override
  Future<bool> saveArenaAttempt({
    required String challengeId,
    required GameState beforeState,
    required GameState afterState,
    required int tilesDropped,
    required int algorithmScore,
    GameState? algorithmAfterState,
    bool firstMeld = false,
  }) async {
    attempts.add((tilesDropped, algorithmAfterState, firstMeld));
    return counted;
  }

  @override
  Future<void> saveSolverSolution({
    required GameState beforeState,
    required GameState afterState,
    required int tilesDropped,
    List<SolutionStep> solutionSteps = const [],
    bool firstMeld = false,
  }) async {
    solves.add(tilesDropped);
  }
}

Future<GameProvider> pumpChallenge(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1600, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final provider = GameProvider()..beginArena(initial);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: provider,
    child: MaterialApp(home: CorrectionScreen(arenaChallenge: challenge())),
  ));
  await tester.pumpAndSettle();
  return provider;
}

Future<void> pumpResult(
  WidgetTester tester, {
  required FirebaseService firebase,
  required GameState after,
  required int tilesDropped,
  int? algorithmScore,
  String? challengeId,
}) async {
  tester.view.physicalSize = const Size(900, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider(
    create: (_) => GameProvider(),
    child: MaterialApp(
      home: ResultScreen(
        beforeState: initial,
        afterState: after,
        tilesDropped: tilesDropped,
        algorithmScore: algorithmScore,
        challengeId: challengeId,
        firebaseService: firebase,
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

final solved = GameState(
  board: [
    TileSet(id: 's1', type: 'RUN', tiles: [
      tile('r3', 'RED', 3),
      ...run.tiles,
      tile('r7', 'RED', 7),
    ]),
  ],
  rack: const [],
);

void main() {
  group('playing a challenge', () {
    testWidgets('has no deck, pencil or Clear: only the challenge\'s tiles',
        (tester) async {
      await pumpChallenge(tester);

      expect(find.byKey(const Key('deck')), findsNothing);
      expect(find.byKey(const Key('rack_clear')), findsNothing);
      for (final set in tester.widgetList<TableSet>(find.byType(TableSet))) {
        expect(set.onTileEdited, isNull);
        expect(set.onTileDeleted, isNull);
      }
      final rack = tester.widget<RackWidget>(find.byType(RackWidget));
      expect(rack.onTileEdited, isNull);
      expect(rack.onTileDeleted, isNull);
    });

    testWidgets('a table tile cannot go to the rack', (tester) async {
      final provider = await pumpChallenge(tester);

      await dragTo(tester, find.text('5'), find.byKey(const Key('rack_tiles')));

      expect(provider.gameState.board.single.tiles, hasLength(3));
      expect(provider.gameState.rack, hasLength(2));
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.textContaining('stay on the table'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Reset puts the challenge back as published', (tester) async {
      final provider = await pumpChallenge(tester);
      provider.moveTile(
        tileId: 'r7',
        destination: TileDestination.insertIntoSet('s1', 3),
      );
      expect(provider.gameState.rack, hasLength(1));

      await tester.tap(find.byKey(const ValueKey('reset-challenge')));
      await tester.pumpAndSettle();

      expect(provider.gameState.rack.map((t) => t.id), ['r3', 'r7']);
      expect(provider.gameState.board.single.tiles, hasLength(3));
    });
  });

  group('challenge list', () {
    Future<void> pumpList(WidgetTester tester, FakeArena firebase) async {
      tester.view.physicalSize = const Size(1280, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => GameProvider(),
        child: MaterialApp(
          home: CommunityChallengeScreen(firebaseService: firebase),
        ),
      ));
      await tester.pumpAndSettle();
    }

    final open = ArenaChallenge(
      id: 'c2',
      title: 'Solver',
      initialState: GameState(board: const [], rack: initial.rack),
      algorithmScore: 3,
      algorithmAfterState: initial,
      firstMeld: true,
    );

    testWidgets("shows the table, and the player's progress", (tester) async {
      await pumpList(
        tester,
        FakeArena(challenges: [challenge(), open], best: {'c1': 2, 'c2': 1}),
      );

      expect(find.byKey(const ValueKey('challenge-table')), findsOneWidget);
      expect(find.textContaining('Empty: open with new sets'), findsOneWidget);
      expect(find.byKey(const ValueKey('challenge-matched')), findsOneWidget);
      expect(find.text('Your best: 1 of 3'), findsOneWidget);
    });

    testWidgets('still lists challenges when attempts cannot be read',
        (tester) async {
      await pumpList(tester, FakeArena(challenges: [challenge()]));

      expect(find.text('Challenge #1'), findsOneWidget);
      expect(find.byKey(const ValueKey('challenge-matched')), findsNothing);
    });

    testWidgets('opens a challenge under its number', (tester) async {
      await pumpList(tester, FakeArena(challenges: [challenge()], best: {}));
      await tester.tap(find.byKey(const ValueKey('challenge-c1')));
      await tester.pumpAndSettle();

      expect(find.text('Challenge #1'), findsOneWidget);
      expect(find.byKey(const ValueKey('challenge-goal')), findsOneWidget);
    });
  });

  testWidgets('the goal bar counts the rack tiles placed', (tester) async {
    final provider = await pumpChallenge(tester);
    expect(find.text('Match the algorithm: 2 tiles'), findsOneWidget);
    expect(find.text('Placed: 0'), findsOneWidget);

    provider.moveTile(
      tileId: 'r7',
      destination: TileDestination.insertIntoSet('s1', 3),
    );
    await tester.pump();
    expect(find.text('Placed: 1'), findsOneWidget);
  });

  testWidgets('Try again starts the challenge over; More challenges leaves',
      (tester) async {
    final firebase = FakeArena(challenges: [challenge()], best: {});
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final provider = GameProvider();
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: provider,
      child: MaterialApp(
        home: CommunityChallengeScreen(firebaseService: firebase),
      ),
    ));
    await tester.pumpAndSettle();
    Future<void> playAndSubmit() async {
      await tester.tap(find.byKey(const ValueKey('challenge-c1')));
      await tester.pumpAndSettle();
      provider.updateGameState(solved);
      await tester.pump();
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(find.text('You matched the algorithm!'), findsOneWidget);
    }

    await playAndSubmit();
    await tester.tap(find.byKey(const ValueKey('try-again')));
    await tester.pumpAndSettle();
    expect(find.byType(CorrectionScreen), findsOneWidget);
    expect(provider.gameState.rack, hasLength(2), reason: 'reset');

    provider.updateGameState(solved);
    await tester.pump();
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('more-challenges')));
    await tester.pumpAndSettle();
    expect(find.byType(CorrectionScreen), findsNothing);
    expect(find.byType(CommunityChallengeScreen), findsOneWidget);
    expect(firebase.attempts, hasLength(2));
  });

  group('result of a challenge', () {
    testWidgets('is judged against the algorithm even when the rack empties',
        (tester) async {
      final firebase = FakeArena();
      await pumpResult(
        tester,
        firebase: firebase,
        after: solved,
        tilesDropped: 2,
        algorithmScore: 2,
        challengeId: 'c1',
      );

      expect(find.text('You matched the algorithm!'), findsOneWidget);
      expect(find.text('You Won! Rack is empty.'), findsNothing);
      expect(find.text('Saved to your history.'), findsOneWidget);
      expect(firebase.attempts.single.$1, 2);
    });

    testWidgets('says how many tiles the algorithm placed more',
        (tester) async {
      await pumpResult(
        tester,
        firebase: FakeArena(),
        after: initial,
        tilesDropped: 0,
        algorithmScore: 2,
        challengeId: 'c1',
      );
      expect(find.text('The algorithm placed 2 more tiles.'), findsOneWidget);
    });

    testWidgets('a position the player solved is practice', (tester) async {
      await pumpResult(
        tester,
        firebase: FakeArena(counted: false),
        after: solved,
        tilesDropped: 2,
        algorithmScore: 2,
        challengeId: 'c1',
      );
      expect(
        find.textContaining('does not count toward the leaderboard'),
        findsOneWidget,
      );
    });

    testWidgets('a solve that places nothing is not published', (tester) async {
      await pumpResult(
        tester,
        firebase: FakeArena(),
        after: initial,
        tilesDropped: 0,
      );
      final note = tester.widget<Text>(find.byKey(const ValueKey('save-note')));
      expect(note.data, 'Saved to your history.');
    });
  });

  test('a challenge where the algorithm placed nothing is not listed', () {
    expect(FirebaseService.isPlayableChallenge(challenge()), isTrue);
    expect(FirebaseService.isPlayableChallenge(challenge(score: 0)), isFalse);
    expect(
      FirebaseService.isPlayableChallenge(ArenaChallenge(
        id: 'c2',
        title: 'Solver',
        initialState: initial,
        algorithmScore: 2,
      )),
      isFalse,
      reason: 'no algorithm solution to show',
    );
  });

  group('challenge ids of long positions', () {
    // Every tile of a Rummikub set: two of each, and two jokers.
    final everything = GameState(
      board: [
        for (final color in ['RED', 'BLUE', 'BLACK', 'YELLOW'])
          for (final copy in [1, 2])
            TileSet(id: '$color$copy', type: 'RUN', tiles: [
              for (var v = 1; v <= 13; v++)
                Tile(id: '$color$copy-$v', color: color, value: v),
            ]),
      ],
      rack: [
        Tile(id: 'j1', color: 'JOKER', value: 0),
        Tile(id: 'j2', color: 'JOKER', value: 0),
      ],
    );

    test('are exact, not a hash, and fit a Firestore id', () {
      final id = GameStateFingerprint.challengeId(everything);
      expect(id, startsWith('sol_c_'));
      expect(id, contains('J0,J0'));
      expect(id.length, lessThan(1500));
      expect(id, isNot(contains('/')));
    });

    test('tell BLUE from BLACK', () {
      GameState swapped(String color) => GameState(
            board: everything.board,
            rack: [Tile(id: 'x', color: color, value: 5)],
          );
      expect(
        GameStateFingerprint.challengeId(swapped('BLUE')),
        isNot(GameStateFingerprint.challengeId(swapped('BLACK'))),
      );
    });
  });
}

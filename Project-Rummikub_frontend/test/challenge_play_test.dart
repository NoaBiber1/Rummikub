import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/logic/game_state_fingerprint.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/community_challenge_screen.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';
import 'package:rummikub_assistant/screens/results_screen.dart';
import 'package:rummikub_assistant/services/api_service.dart';
import 'package:rummikub_assistant/services/firebase_service.dart';
import 'package:rummikub_assistant/utils/user_messages.dart';
import 'package:rummikub_assistant/widgets/rack_widget.dart';
import 'package:rummikub_assistant/widgets/rummikub_tiles.dart';
import 'package:rummikub_assistant/widgets/table_page.dart';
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

/// The challenge list as Firestore gives it: the challenges and the player's
/// best attempt on each ([best] null: the attempts cannot be read).
class FakeChallenges extends FirebaseService {
  FakeChallenges({this.challenges = const [], this.best});

  final List<ArenaChallenge> challenges;
  final Map<String, int>? best;

  @override
  Future<List<ArenaChallenge>> getArenaChallenges() async => challenges;

  @override
  Future<Map<String, int>> getMyBestAttempts() async =>
      best ?? (throw Exception('offline'));
}

/// `/arena/submit` as the server answers it; records what the app sent.
class FakeArena {
  FakeArena({this.practice = false, this.status = 200, this.detail});

  final bool practice;
  final int status;
  final String? detail;
  final attempts = <Map<String, dynamic>>[];

  late final api = ApiService(
    solveUrl: 'http://127.0.0.1:8000/solve',
    idToken: () async => 'token',
    client: MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      attempts.add(body);
      if (status != 200) {
        return http.Response(jsonEncode({'detail': detail}), status);
      }
      final placed = (body['board'] as List)
          .expand((set) => (set as Map)['tiles'] as List)
          .where((t) => initial.rack.any((r) => r.id == (t as Map)['id']))
          .length;
      return http.Response(
        jsonEncode({
          'attempt_id': 'a${attempts.length}',
          'challenge_id': body['challenge_id'],
          'tiles_placed': placed,
          'algorithm_score': 2,
          'score': placed - 2,
          'beat_algorithm': placed > 2,
          'previous_best': 0,
          'points_added': !practice && placed > 2 ? placed : 0,
          'tiles_beating_algorithm': 10,
          'practice': practice,
        }),
        200,
      );
    }),
  );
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
  required FakeArena arena,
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
      home: ResultsScreen(
        beforeState: initial,
        moves: [SolveMove(state: after, tilesUsedFromRack: tilesDropped)],
        algorithmScore: algorithmScore,
        challengeId: challengeId,
        api: arena.api,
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
    Future<void> pumpList(
        WidgetTester tester, FakeChallenges firebase) async {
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

    testWidgets('a row is its number, the tiles to match and how it went',
        (tester) async {
      await pumpList(
        tester,
        FakeChallenges(
          challenges: [challenge(), open],
          best: {'c1': 2, 'c2': 1},
        ),
      );

      Finder inRow(String id, Finder matching) => find.descendant(
            of: find.byKey(ValueKey('challenge-$id')),
            matching: matching,
          );
      expect(inRow('c1', find.text('Challenge #1')), findsOneWidget);
      expect(inRow('c1', find.text('2 to match')), findsOneWidget);
      expect(inRow('c1', find.text('Matched')), findsOneWidget);
      expect(inRow('c1', find.text('First meld')), findsNothing);
      // Played, but under the algorithm: nothing to mark.
      expect(inRow('c2', find.text('3 to match')), findsOneWidget);
      expect(inRow('c2', find.text('First meld')), findsOneWidget);
      expect(inRow('c2', find.byType(TablePill)), findsOneWidget);
      expect(find.byType(TileView), findsNothing);
    });

    testWidgets('a best above the algorithm is beaten, not matched',
        (tester) async {
      await pumpList(
        tester,
        FakeChallenges(challenges: [challenge(score: 1)], best: {'c1': 2}),
      );

      expect(find.byKey(const ValueKey('challenge-beaten')), findsOneWidget);
      expect(find.byKey(const ValueKey('challenge-matched')), findsNothing);
    });

    testWidgets('still lists challenges when attempts cannot be read',
        (tester) async {
      await pumpList(tester, FakeChallenges(challenges: [challenge()]));

      expect(find.text('Challenge #1'), findsOneWidget);
      expect(find.byKey(const ValueKey('challenge-matched')), findsNothing);
    });

    testWidgets('opens a challenge under its number', (tester) async {
      await pumpList(
          tester, FakeChallenges(challenges: [challenge()], best: {}));
      await tester.tap(find.byKey(const ValueKey('challenge-c1')));
      await tester.pumpAndSettle();

      expect(find.text('Challenge #1'), findsOneWidget);
      expect(find.byKey(const ValueKey('challenge-goal')), findsOneWidget);
    });
  });

  testWidgets('the goal bar counts the rack tiles placed', (tester) async {
    final provider = await pumpChallenge(tester);
    expect(find.text('2 to match'), findsOneWidget);
    expect(find.text('Placed: 0'), findsOneWidget);

    provider.moveTile(
      tileId: 'r7',
      destination: TileDestination.insertIntoSet('s1', 3),
    );
    await tester.pump();
    expect(find.text('Placed: 1'), findsOneWidget);
    final placed = find.byKey(const ValueKey('challenge-placed'));
    bool reached() => find
        .descendant(of: placed, matching: find.byIcon(Icons.check))
        .evaluate()
        .isNotEmpty;
    expect(reached(), isFalse);

    // As many as the algorithm: the goal is reached.
    provider.moveTile(
      tileId: 'r3',
      destination: TileDestination.insertIntoSet('s1', 0),
    );
    await tester.pump();
    expect(find.text('Placed: 2'), findsOneWidget);
    expect(reached(), isTrue);
  });

  testWidgets('Try again starts the challenge over; More challenges leaves',
      (tester) async {
    final firebase = FakeChallenges(challenges: [challenge()], best: {});
    final arena = FakeArena();
    tester.view.physicalSize = const Size(1600, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final provider = GameProvider(api: arena.api);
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
    expect(arena.attempts, hasLength(2));
  });

  group('result of a challenge', () {
    testWidgets('is judged against the algorithm even when the rack empties',
        (tester) async {
      final arena = FakeArena();
      await pumpResult(
        tester,
        arena: arena,
        after: solved,
        tilesDropped: 2,
        algorithmScore: 2,
        challengeId: 'c1',
      );

      expect(find.text('You matched the algorithm!'), findsOneWidget);
      expect(find.text('You Won! Rack is empty.'), findsNothing);
      // A tie is not a win: nothing on the leaderboard.
      expect(
          find.text('Saved to your history. Beat the algorithm to score on '
              'the leaderboard.'),
          findsOneWidget);
      expect(arena.attempts.single['challenge_id'], 'c1');
      expect(arena.attempts.single['board'],
          [for (final set in solved.board) set.toJson()]);
    });

    testWidgets('says how many tiles the algorithm placed more',
        (tester) async {
      await pumpResult(
        tester,
        arena: FakeArena(),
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
        arena: FakeArena(practice: true),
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

    testWidgets('a board the server refuses is not counted', (tester) async {
      await pumpResult(
        tester,
        arena: FakeArena(
          status: 400,
          detail: 'Tiles that were on the board cannot be removed.',
        ),
        after: solved,
        tilesDropped: 2,
        algorithmScore: 2,
        challengeId: 'c1',
      );
      expect(
        find.text("Couldn't save this attempt: Tiles that were on the board "
            'cannot be removed.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('save-note')), findsNothing);
    });

    testWidgets('a failed save shows a plain message, not the error',
        (tester) async {
      await pumpResult(
        tester,
        arena: FakeArena(
          status: 503,
          detail: '[cloud_firestore/unavailable] The service is currently '
              'unavailable.',
        ),
        after: solved,
        tilesDropped: 2,
        algorithmScore: 2,
        challengeId: 'c1',
      );
      expect(find.text(UserMessages.saveFailed), findsOneWidget);
      expect(find.textContaining('cloud_firestore'), findsNothing);
      expect(find.textContaining('unavailable'), findsNothing);
      expect(find.byKey(const ValueKey('save-note')), findsNothing);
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

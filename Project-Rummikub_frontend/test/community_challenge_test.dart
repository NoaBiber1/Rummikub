import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/logic/challenge_scoring.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/community_challenge_screen.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';
import 'package:rummikub_assistant/screens/leaderboard_screen.dart';
import 'package:rummikub_assistant/services/firebase_service.dart';
import 'package:rummikub_assistant/utils/user_messages.dart';
import 'package:rummikub_assistant/widgets/rummikub_tiles.dart';

Tile tile(String id, String color, int value) =>
    Tile(id: id, color: color, value: value);

final initial = GameState(
  board: [
    TileSet(id: 's1', type: 'RUN', tiles: [
      tile('r1', 'RED', 1),
      tile('r2', 'RED', 2),
      tile('r3', 'RED', 3),
    ]),
  ],
  rack: [tile('r4', 'RED', 4), tile('b9', 'BLUE', 9)],
);

/// Firestore stand-in: no Firebase app is touched.
class FakeFirebase extends FirebaseService {
  FakeFirebase({
    this.challenges = const [],
    this.players = const [],
    this.error,
    this.standing,
    this.standingError,
  });

  final List<ArenaChallenge> challenges;
  final List<LeaderboardEntry> players;
  final Object? error;
  final LeaderboardStanding? standing;
  final Object? standingError;

  @override
  Future<LeaderboardStanding?> getMyStanding() async {
    if (standingError != null) throw standingError!;
    return standing;
  }

  @override
  Future<List<ArenaChallenge>> getArenaChallenges() async {
    if (error != null) throw error!;
    return challenges;
  }

  @override
  Future<List<LeaderboardEntry>> getLeaderboard() async {
    if (error != null) throw error!;
    return players;
  }
}

Future<void> pump(WidgetTester tester, Widget screen) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<GameProvider>(
      create: (_) => GameProvider(),
      child: MaterialApp(home: screen),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('challenge scoring', () {
    test('score is rack tiles placed minus the algorithm\'s', () {
      expect(ChallengeScoring.score(3, 2), 1);
      expect(ChallengeScoring.score(1, 4), -3);
      expect(ChallengeScoring.score(2, 2), 0);
    });

    test('counts only rack tiles now on the board', () {
      final played = [
        TileSet(id: 's1', type: 'RUN', tiles: [
          tile('r1', 'RED', 1),
          tile('r2', 'RED', 2),
          tile('r3', 'RED', 3),
          tile('r4', 'RED', 4),
        ]),
      ];
      expect(ChallengeScoring.countPlacedRackTiles(initial, played), 1);
      expect(
        ChallengeScoring.countPlacedRackTiles(initial, initial.board),
        0,
      );
    });

    test('rejects an invalid board', () {
      final played = [
        TileSet(id: 's1', type: 'RUN', tiles: [
          tile('r1', 'RED', 1),
          tile('r2', 'RED', 2),
          tile('r3', 'RED', 3),
          tile('b9', 'BLUE', 9),
        ]),
      ];
      expect(
        () => ChallengeScoring.countPlacedRackTiles(initial, played),
        throwsFormatException,
      );
    });

    test('rejects removing a board tile', () {
      final played = [
        TileSet(id: 's1', type: 'RUN', tiles: [
          tile('r2', 'RED', 2),
          tile('r3', 'RED', 3),
          tile('r4', 'RED', 4),
        ]),
      ];
      expect(
        () => ChallengeScoring.countPlacedRackTiles(initial, played),
        throwsA(isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('cannot be removed'),
        )),
      );
    });

    test('rejects added or changed tiles', () {
      final added = [
        ...initial.board,
        TileSet(id: 's2', type: 'GROUP', tiles: [
          tile('x1', 'RED', 9),
          tile('x2', 'BLACK', 9),
          tile('b9', 'BLUE', 9),
        ]),
      ];
      final changed = [
        TileSet(id: 's1', type: 'RUN', tiles: [
          tile('r1', 'RED', 1),
          tile('r2', 'RED', 2),
          tile('r3', 'RED', 3),
          tile('b9', 'RED', 4),
        ]),
      ];
      for (final board in [added, changed]) {
        expect(
          () => ChallengeScoring.countPlacedRackTiles(initial, board),
          throwsFormatException,
        );
      }
    });
  });

  test('a first-meld challenge may not touch the table', () {
    final challenge = ArenaChallenge.fromFirestore('c', {
      'initial_state': initial.toJson(),
      'algorithm_score': 0,
      'first_meld': true,
    });
    final extended = [
      TileSet(id: 's1', type: 'RUN', tiles: [
        tile('r1', 'RED', 1),
        tile('r2', 'RED', 2),
        tile('r3', 'RED', 3),
        tile('r4', 'RED', 4),
      ]),
    ];

    expect(challenge.firstMeld, isTrue);
    expect(ChallengeScoring.countPlacedRackTiles(initial, extended), 1);
    expect(
      () => ChallengeScoring.countPlacedRackTiles(initial, extended,
          firstMeld: challenge.firstMeld),
      throwsFormatException,
    );
  });

  group('CommunityChallengeScreen', () {
    testWidgets('lists Firestore challenges and opens one as a puzzle',
        (tester) async {
      final firebase = FakeFirebase(challenges: [
        ArenaChallenge(
          id: 'c1',
          title: 'Solver',
          initialState: initial,
          algorithmScore: 2,
          algorithmAfterState: initial,
        ),
      ]);
      await pump(tester, CommunityChallengeScreen(firebaseService: firebase));

      expect(find.text('Challenge #1'), findsOneWidget);
      expect(find.byTooltip('Algorithm placed 2 tiles'), findsOneWidget);
      expect(find.text('Table'), findsOneWidget);
      expect(find.text('Rack'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('challenge-table')),
          matching: find.byType(TileView),
        ),
        findsNWidgets(3),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('challenge-rack')),
          matching: find.byType(TileView),
        ),
        findsNWidgets(2),
      );
      expect(find.text('to beat'), findsOneWidget);
      expect(find.textContaining('First meld'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('challenge-c1')));
      await tester.pumpAndSettle();

      expect(find.byType(CorrectionScreen), findsOneWidget);
      final screen =
          tester.widget<CorrectionScreen>(find.byType(CorrectionScreen));
      expect(screen.arenaChallenge!.id, 'c1');
      expect(screen.arenaChallenge!.algorithmScore, 2);
    });

    testWidgets('says so when nothing is published yet', (tester) async {
      await pump(
        tester,
        CommunityChallengeScreen(firebaseService: FakeFirebase()),
      );
      expect(
          find.textContaining('No community challenges yet'), findsOneWidget);
    });

    testWidgets('shows an error with a retry when Firestore fails',
        (tester) async {
      await pump(
        tester,
        CommunityChallengeScreen(
          firebaseService: FakeFirebase(error: Exception('offline')),
        ),
      );
      expect(find.text(UserMessages.challengesLoadFailed), findsOneWidget);
      expect(find.textContaining('offline'), findsNothing);
      expect(find.text('Retry'), findsOneWidget);
    });
  });

  testWidgets('marks a first-meld challenge', (tester) async {
    await pump(
      tester,
      CommunityChallengeScreen(
        firebaseService: FakeFirebase(challenges: [
          ArenaChallenge(
            id: 'open_1',
            title: 'Solver',
            initialState: initial,
            algorithmScore: 3,
            firstMeld: true,
          ),
        ]),
      ),
    );
    expect(find.text('First meld · 30+ points'), findsOneWidget);
  });

  group('LeaderboardScreen', () {
    testWidgets(
        'ranks players by tiles beating the algorithm, with beat/match counts',
        (tester) async {
      final firebase = FakeFirebase(players: const [
        LeaderboardEntry(
          uid: 'u1',
          displayName: 'Alice',
          tilesBeatingAlgorithm: 12,
          challengesBeaten: 3,
          challengesMatched: 2,
        ),
        LeaderboardEntry(
            uid: 'u2', displayName: 'Bob', tilesBeatingAlgorithm: 1),
      ]);
      await pump(tester, LeaderboardScreen(firebaseService: firebase));

      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('12 tiles'), findsOneWidget);
      expect(find.text('Bob'), findsOneWidget);
      expect(find.text('1 tile'), findsOneWidget);
      expect(find.text('3 beat · 2 matched'), findsOneWidget);
      expect(find.text('0 beat · 0 matched'), findsOneWidget);

      final first = tester.getTopLeft(find.byKey(const ValueKey('rank-1')));
      final second = tester.getTopLeft(find.byKey(const ValueKey('rank-2')));
      expect(first.dy, lessThan(second.dy));
    });

    testWidgets('shows an empty message with no players', (tester) async {
      await pump(tester, LeaderboardScreen(firebaseService: FakeFirebase()));
      expect(find.text('No one has beaten the algorithm yet.'), findsOneWidget);
    });

    const alice = LeaderboardEntry(
        uid: 'u1', displayName: 'Alice', tilesBeatingAlgorithm: 12);
    const bob = LeaderboardEntry(
        uid: 'u2', displayName: 'Bob', tilesBeatingAlgorithm: 12);
    const carol = LeaderboardEntry(
        uid: 'u3', displayName: 'Carol', tilesBeatingAlgorithm: 5);

    testWidgets('tied players share a rank', (tester) async {
      await pump(
        tester,
        LeaderboardScreen(
          firebaseService: FakeFirebase(players: const [alice, bob, carol]),
        ),
      );
      expect(find.byTooltip('Rank 1'), findsNWidgets(2));
      expect(find.byTooltip('Rank 3'), findsOneWidget);
    });

    testWidgets('every rank is a black tile, the first three with a trophy',
        (tester) async {
      await pump(
        tester,
        LeaderboardScreen(
          firebaseService: FakeFirebase(players: [
            for (var i = 1; i <= 4; i++)
              LeaderboardEntry(
                uid: 'u$i',
                displayName: 'Player $i',
                tilesBeatingAlgorithm: 20 - i,
              ),
          ]),
        ),
      );

      final tiles = tester.widgetList<TileView>(find.byType(TileView));
      expect(tiles.map((view) => view.tile.value), [1, 2, 3, 4]);
      expect(tiles.map((view) => view.tile.color).toSet(), {'BLACK'});
      expect(find.byIcon(Icons.emoji_events), findsNWidgets(3));
      // The list starts at the first player, with no explanation above it.
      expect(find.textContaining('beat the algorithm'), findsNothing);
      expect(find.textContaining('algorithm'), findsNothing);
    });

    testWidgets('marks the player in the top list, with no pinned row',
        (tester) async {
      await pump(
        tester,
        LeaderboardScreen(
          firebaseService: FakeFirebase(
            players: const [alice, bob],
            standing: const LeaderboardStanding(entry: bob, rank: 1),
          ),
        ),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('rank-2')),
          matching: find.text('You'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('my-rank')), findsNothing);
    });

    testWidgets("pins the player's rank below the list outside the top 10",
        (tester) async {
      const me = LeaderboardEntry(
          uid: 'me', displayName: 'Dana', tilesBeatingAlgorithm: 2);
      await pump(
        tester,
        LeaderboardScreen(
          firebaseService: FakeFirebase(
            players: const [alice, carol],
            standing: const LeaderboardStanding(entry: me, rank: 14),
          ),
        ),
      );
      final pinned = find.byKey(const ValueKey('my-rank'));
      expect(pinned, findsOneWidget);
      expect(
        find.descendant(of: pinned, matching: find.text('Dana')),
        findsOneWidget,
      );
      expect(find.descendant(of: pinned, matching: find.text('You')),
          findsOneWidget);
      expect(find.byTooltip('Rank 14'), findsOneWidget);
    });

    testWidgets('still lists players when the own rank cannot be read',
        (tester) async {
      await pump(
        tester,
        LeaderboardScreen(
          firebaseService: FakeFirebase(
            players: const [alice],
            standingError: Exception('denied'),
          ),
        ),
      );
      expect(find.text('Alice'), findsOneWidget);
      expect(find.byKey(const ValueKey('my-rank')), findsNothing);
    });

    testWidgets('shows Retry when the list cannot be loaded', (tester) async {
      await pump(
        tester,
        LeaderboardScreen(
          firebaseService: FakeFirebase(error: Exception('offline')),
        ),
      );
      expect(find.text(UserMessages.leaderboardLoadFailed), findsOneWidget);
      expect(find.textContaining('offline'), findsNothing);
      expect(find.text('Retry'), findsOneWidget);
    });
  });
}

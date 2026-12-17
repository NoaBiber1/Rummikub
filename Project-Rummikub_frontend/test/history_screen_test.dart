import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/history_screen.dart';
import 'package:rummikub_assistant/services/firebase_service.dart';
import 'package:rummikub_assistant/utils/user_messages.dart';
import 'package:rummikub_assistant/widgets/rummikub_tiles.dart';

/// Firestore stand-in: no Firebase app is touched.
class FakeHistory extends FirebaseService {
  FakeHistory({this.games = const [], this.error});

  List<GameHistoryEntry> games;
  Object? error;
  int loads = 0;

  @override
  Future<List<GameHistoryEntry>> getRecentGames({int limit = 20}) async {
    loads++;
    if (error != null) throw error!;
    return games;
  }
}

Tile red(int value) => Tile(id: 'r$value', color: 'RED', value: value);

final run = TileSet(id: 'reds', type: 'RUN', tiles: [red(7), red(8), red(9)]);

GameHistoryEntry game(
  String id, {
  List<Tile> rackBefore = const [],
  List<Tile> rackAfter = const [],
  int tilesDropped = 0,
  String source = 'solver',
  int? algorithmScore,
  DateTime? timestamp,
  bool timedOut = false,
}) =>
    GameHistoryEntry(
      id: id,
      userId: 'u1',
      tilesDropped: tilesDropped,
      beforeState: GameState(board: [run], rack: rackBefore),
      afterState: GameState(board: [run], rack: rackAfter),
      source: source,
      algorithmScore: algorithmScore,
      timestamp: timestamp,
      challengeId: source == 'arena' ? 'c1' : null,
      timedOut: timedOut,
    );

Future<void> pump(WidgetTester tester, FirebaseService firebase) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<GameProvider>(
      create: (_) => GameProvider(),
      child: MaterialApp(home: HistoryScreen(firebaseService: firebase)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('titles each game by how it went', (tester) async {
    final blue = Tile(id: 'b2', color: 'BLUE', value: 2);
    await pump(
      tester,
      FakeHistory(games: [
        game('win', rackBefore: [red(10)], tilesDropped: 1),
        game('solved',
            rackBefore: [red(10), blue], rackAfter: [blue], tilesDropped: 1),
        game('beat', source: 'arena', algorithmScore: 1, tilesDropped: 2),
        game('matched', source: 'arena', algorithmScore: 2, tilesDropped: 2),
      ]),
    );

    expect(find.text('Win'), findsOneWidget);
    expect(find.text('Solved'), findsOneWidget);
    expect(find.text('Beat the algorithm'), findsOneWidget);
    expect(find.text('Matched the algorithm'), findsOneWidget);
    expect(find.text('Algorithm: 1'), findsOneWidget);
  });

  testWidgets('shows the tiles a game took off the rack', (tester) async {
    final blue = Tile(id: 'b2', color: 'BLUE', value: 2);
    await pump(
      tester,
      FakeHistory(games: [
        game('g1',
            rackBefore: [red(10), blue, red(11)],
            rackAfter: [blue],
            tilesDropped: 2),
        game('g2', rackBefore: [blue], rackAfter: [blue]),
      ]),
    );

    final strip = find.descendant(
      of: find.byKey(const ValueKey('game-g1')),
      matching: find.byType(TileView),
    );
    expect(
      tester.widgetList<TileView>(strip).map((view) => view.tile.id),
      ['r10', 'r11'],
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('game-g2')),
        matching: find.text('No tiles placed'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('sums up long strips as +N', (tester) async {
    final rack = [for (var v = 1; v <= 12; v++) red(v)];
    await pump(
      tester,
      FakeHistory(games: [game('g', rackBefore: rack, tilesDropped: 12)]),
    );
    expect(find.text('+3'), findsOneWidget);
  });

  testWidgets('opens a game read-only', (tester) async {
    await pump(
      tester,
      FakeHistory(games: [
        game('g1', rackBefore: [red(10)], tilesDropped: 1)
      ]),
    );

    await tester.tap(find.byKey(const ValueKey('game-g1')));
    await tester.pumpAndSettle();

    expect(find.text('Game details'), findsOneWidget);
    expect(find.text('Saving...'), findsNothing);
  });

  group('a game solved with a time-out', () {
    Finder inRow(String id, Finder matching) => find.descendant(
          of: find.byKey(ValueKey('game-$id')),
          matching: matching,
        );

    testWidgets('says so in the list, on its own row only', (tester) async {
      await pump(
        tester,
        FakeHistory(games: [
          game('slow', rackBefore: [red(10)], tilesDropped: 1, timedOut: true),
          game('fast', rackBefore: [red(11)], tilesDropped: 1),
        ]),
      );

      expect(inRow('slow', find.text('Solved with timeout')), findsOneWidget);
      // A record without the flag shows nothing extra.
      expect(inRow('fast', find.text('Solved with timeout')), findsNothing);
      expect(find.text('Solved with timeout'), findsOneWidget);
    });

    testWidgets('says so on its details page', (tester) async {
      await pump(
        tester,
        FakeHistory(games: [
          game('slow', rackBefore: [red(10)], tilesDropped: 1, timedOut: true),
        ]),
      );

      await tester.tap(find.byKey(const ValueKey('game-slow')));
      await tester.pumpAndSettle();

      expect(find.text('Game details'), findsOneWidget);
      expect(find.text('Solved with timeout'), findsOneWidget);
    });

    testWidgets('a game without the flag shows nothing on its details page',
        (tester) async {
      await pump(
        tester,
        FakeHistory(games: [
          game('fast', rackBefore: [red(10)], tilesDropped: 1),
        ]),
      );

      await tester.tap(find.byKey(const ValueKey('game-fast')));
      await tester.pumpAndSettle();

      expect(find.text('Game details'), findsOneWidget);
      expect(find.text('Solved with timeout'), findsNothing);
    });
  });

  testWidgets('shows an empty message', (tester) async {
    await pump(tester, FakeHistory());
    expect(find.textContaining('No games yet.'), findsOneWidget);
  });

  testWidgets('retries after a failed load', (tester) async {
    final firebase = FakeHistory(error: Exception('offline'));
    await pump(tester, firebase);
    expect(find.text(UserMessages.historyLoadFailed), findsOneWidget);

    firebase
      ..error = null
      ..games = [game('g1', tilesDropped: 0)];
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(firebase.loads, 2);
    expect(find.text('Solved'), findsOneWidget);
  });

  testWidgets('a Firestore failure shows a plain message, not its code',
      (tester) async {
    await pump(
      tester,
      FakeHistory(
        error: FirebaseException(
          plugin: 'cloud_firestore',
          code: 'permission-denied',
          message: 'Missing or insufficient permissions.',
        ),
      ),
    );

    expect(find.text(UserMessages.historyLoadFailed), findsOneWidget);
    expect(find.textContaining('cloud_firestore'), findsNothing);
    expect(find.textContaining('permission'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
  });

  group('formatGameTime', () {
    final now = DateTime(2026, 12, 3, 15, 30);

    test('today, yesterday, then the date', () {
      expect(formatGameTime(DateTime(2026, 12, 3, 9, 5), now), 'Today 09:05');
      expect(formatGameTime(DateTime(2026, 12, 2, 23, 59), now),
          'Yesterday 23:59');
      expect(formatGameTime(DateTime(2026, 11, 30, 8, 0), now),
          '2026-11-30 08:00');
    });

    test('a pending server timestamp is just now', () {
      expect(formatGameTime(null, now), 'Just now');
    });
  });
}

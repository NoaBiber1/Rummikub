import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/config/sample_challenge.dart';
import 'package:rummikub_assistant/logic/challenge_scoring.dart';
import 'package:rummikub_assistant/logic/set_validator.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/community_challenge_screen.dart';
import 'package:rummikub_assistant/services/api_service.dart';
import 'package:rummikub_assistant/services/firebase_service.dart';

/// The list as Firestore gives it, and how often it was asked.
class FakeChallenges extends FirebaseService {
  FakeChallenges({this.fails = false});

  final bool fails;
  int asked = 0;

  @override
  Future<List<ArenaChallenge>> getArenaChallenges() async =>
      fails ? throw Exception('offline') : const [];

  @override
  Future<Map<String, int>> getMyBestAttempts() async {
    asked++;
    return const {};
  }
}

/// A server that must not be called.
class NoServer extends ApiService {
  int calls = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls++;
    return super.noSuchMethod(invocation);
  }

  @override
  Future<ArenaAttemptResult> submitArenaAttempt({
    required String challengeId,
    required List<TileSet> board,
  }) {
    calls++;
    throw StateError('The sample was sent to the server');
  }
}

Future<GameProvider> pump(
  WidgetTester tester, {
  required ApiService api,
  FakeChallenges? firebase,
  bool? withSample,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final provider = GameProvider(api: api);
  final service = firebase ?? FakeChallenges();
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: provider,
      child: MaterialApp(
        home: withSample == null
            ? CommunityChallengeScreen(firebaseService: service)
            : CommunityChallengeScreen(
                firebaseService: service,
                withSample: withSample,
              ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return provider;
}

final row = find.byKey(const ValueKey('challenge-$sampleChallengeId'));

void main() {
  test('it is a legal challenge, and its solution too', () {
    final sample = sampleChallenge();
    final start = sample.initialState;
    final after = sample.algorithmAfterState!;
    expect(SetValidator.validateBoard(start.board).$1, isTrue);
    expect(SetValidator.validateTileCounts(start).$1, isTrue);
    expect(start.board, hasLength(11));
    expect(start.rack, hasLength(12));
    expect(
      ChallengeScoring.countPlacedRackTiles(start, after.board),
      sample.algorithmScore,
    );
    expect(after.rack, hasLength(12 - sample.algorithmScore));
  });

  testWidgets('no build has it unless it asks for it', (tester) async {
    if (sampleChallengeOn) return;
    await pump(tester, api: NoServer());
    expect(row, findsNothing);
    expect(find.textContaining('No community challenges yet'), findsOneWidget);
  });

  testWidgets('a build with SAMPLE_CHALLENGE has it', (tester) async {
    await pump(tester, api: NoServer());
    expect(row, findsOneWidget);
  }, skip: !sampleChallengeOn);

  testWidgets('it is there also when the list cannot be read', (tester) async {
    await pump(
      tester,
      api: NoServer(),
      firebase: FakeChallenges(fails: true),
      withSample: true,
    );
    expect(row, findsOneWidget);
    expect(find.text('Sample challenge'), findsOneWidget);
    expect(find.text('6 to match'), findsOneWidget);
  });

  testWidgets('it is played to the end without the server', (tester) async {
    final api = NoServer();
    final firebase = FakeChallenges();
    final provider = await pump(
      tester,
      api: api,
      firebase: firebase,
      withSample: true,
    );
    expect(firebase.asked, 1);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(provider.gameState.board, hasLength(11));
    expect(find.text('Submit'), findsOneWidget);

    // The solution is put on the table, and handed in.
    provider.updateGameState(sampleChallenge().algorithmAfterState!);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit'));
    await tester.pumpAndSettle();
    expect(find.text('You matched the algorithm!'), findsOneWidget);
    expect(find.text('A sample: nothing is sent or saved.'), findsOneWidget);
    expect(find.text('Saving...'), findsNothing);
    expect(api.calls, 0);

    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(provider.gameState.rack, hasLength(12));
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    expect(firebase.asked, 1);
    expect(api.calls, 0);
    expect(tester.takeException(), isNull);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';

void main() {
  Future<GameProvider> pumpCorrection(
    WidgetTester tester,
    GameState state,
  ) async {
    final provider = GameProvider()..updateGameState(state, fromVision: true);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(home: CorrectionScreen()),
      ),
    );
    return provider;
  }

  bool solveEnabled(WidgetTester tester) =>
      tester
          .widget<FloatingActionButton>(find.byType(FloatingActionButton))
          .onPressed !=
      null;

  testWidgets('vision correction explains an invalid set on Solve',
      (tester) async {
    await pumpCorrection(
      tester,
      GameState(
        board: [
          TileSet(type: 'INVALID', tiles: [Tile(color: 'RED', value: 1)]),
        ],
        rack: [
          Tile(color: 'BLUE', value: 7),
          Tile(color: 'JOKER', value: 0),
        ],
      ),
    );

    expect(find.text('Not a valid set'), findsOneWidget);
    expect(find.text('2 tiles'), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
    expect(find.byIcon(Icons.sentiment_satisfied_alt), findsOneWidget);
    // Nothing nags while editing; Solve says what is wrong when pressed.
    expect(find.textContaining('not a valid run'), findsNothing);
    expect(solveEnabled(tester), isTrue);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.textContaining('not a valid run or group'), findsOneWidget);
    // Normal runs carry no vision debug dump, so no export button.
    expect(find.text('Download JPEG + JSON for Roboflow'), findsNothing);
  });

  testWidgets('vision correction allows Solve once every set is legal',
      (tester) async {
    await pumpCorrection(
      tester,
      GameState(
        board: [
          TileSet(
            type: 'INVALID',
            tiles: [
              Tile(color: 'RED', value: 4),
              Tile(color: 'RED', value: 5),
              Tile(color: 'RED', value: 6),
            ],
          ),
        ],
        rack: [Tile(color: 'RED', value: 7)],
      ),
    );

    expect(find.text('Not a valid set'), findsNothing);
    expect(solveEnabled(tester), isTrue);
  });
}

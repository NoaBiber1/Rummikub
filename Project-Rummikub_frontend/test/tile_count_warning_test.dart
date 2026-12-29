// SCRUM-144: a tile-count conflict (a third copy, a third joker) shows on the
// correction screen as soon as it exists, not only when Solve is pressed.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/logic/set_validator.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';
import 'package:rummikub_assistant/widgets/rummikub_tiles.dart';

import 'correction_editing_test.dart' show dragTo;

Tile tile(String id, String color, int value) =>
    Tile(id: id, color: color, value: value);

/// Every set is valid on its own, but there are three Blue 7s: the usual
/// recognition error, a tile read with the wrong color.
GameState threeBlueSevens() => GameState(
      board: [
        TileSet(id: 'run', type: 'RUN', tiles: [
          tile('b5', 'BLUE', 5),
          tile('b6', 'BLUE', 6),
          tile('b7a', 'BLUE', 7),
        ]),
        TileSet(id: 'group', type: 'GROUP', tiles: [
          tile('b7b', 'BLUE', 7),
          tile('r7', 'RED', 7),
          tile('k7', 'BLACK', 7),
        ]),
      ],
      rack: [tile('b7c', 'BLUE', 7), tile('r1', 'RED', 1)],
    );

final note = find.byKey(const Key('tile_note'));

final conflictTiles =
    find.byWidgetPredicate((widget) => widget is TileView && widget.conflict);

Future<GameProvider> pumpScreen(
  WidgetTester tester,
  GameState state, {
  ArenaChallenge? challenge,
}) async {
  tester.view.physicalSize = const Size(1600, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final provider = GameProvider();
  challenge == null
      ? provider.updateGameState(state, fromVision: true)
      : provider.beginArena(state);
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: provider,
      child: MaterialApp(home: CorrectionScreen(arenaChallenge: challenge)),
    ),
  );
  await tester.pumpAndSettle();
  return provider;
}

void main() {
  group('SetValidator.tileCountConflicts', () {
    test('names the tiles over two copies and the jokers over two', () {
      final conflicts = SetValidator.tileCountConflicts(GameState(
        board: [],
        rack: [
          for (final id in ['a', 'b', 'c']) tile(id, 'BLUE', 7),
          tile('d', 'RED', 7),
          tile('e', 'RED', 7),
          for (final id in ['j1', 'j2', 'j3']) tile(id, 'JOKER', 0),
        ],
      ));

      expect(conflicts.copies, {('BLUE', 7): 3});
      expect(conflicts.jokers, 3);
      expect(conflicts.includes(tile('x', 'BLUE', 7)), isTrue);
      expect(conflicts.includes(tile('x', 'RED', 7)), isFalse);
      expect(conflicts.includes(tile('x', 'JOKER', 0)), isTrue);
    });

    test('agrees with validateTileCounts', () {
      for (final state in [
        threeBlueSevens(),
        GameState(board: [], rack: [tile('a', 'RED', 1), tile('b', 'RED', 1)]),
        GameState(board: [], rack: [
          for (final id in ['j1', 'j2', 'j3']) tile(id, 'JOKER', 0),
        ]),
      ]) {
        expect(
          SetValidator.tileCountConflicts(state).isEmpty,
          SetValidator.validateTileCounts(state).$1,
        );
      }
    });
  });

  group('correction screen', () {
    testWidgets('a recognized third copy shows at once, before Solve',
        (tester) async {
      await pumpScreen(tester, threeBlueSevens());

      // Only marked: no note anywhere on the screen.
      expect(find.textContaining('Blue 7'), findsNothing);
      expect(find.textContaining('oo many'), findsNothing);
      // The three Blue 7s, on the board and in the rack; nothing else.
      expect(conflictTiles, findsNWidgets(3));
      expect(find.byKey(const Key('tile_conflict_badge')), findsNWidgets(3));
      for (final id in ['b7a', 'b7b', 'b7c']) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('tile-$id')),
            matching: conflictTiles,
          ),
          findsOneWidget,
          reason: id,
        );
      }
      expect(find.byKey(const ValueKey('problems-dialog')), findsNothing);
    });

    testWidgets('a tap on one of them says there are too many', (tester) async {
      await pumpScreen(tester, threeBlueSevens());
      await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('tile-b7a')),
        matching: find.byType(TileView),
      ));
      await tester.pump();
      expect(find.text('Too many of this tile'), findsOneWidget);
      // It takes no taps: the pencil under or beside it works.
      await tester.tap(find.byKey(const Key('tile_edit')));
      await tester.pumpAndSettle();
      expect(note, findsNothing);
      expect(find.byKey(const Key('tile_picker')), findsOneWidget);
    });

    testWidgets('changing one of them to another tile clears it',
        (tester) async {
      final provider = await pumpScreen(tester, threeBlueSevens());

      await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('tile-b7c')),
        matching: find.byType(TileView),
      ));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tile_edit')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pick_YELLOW_7')));
      await tester.pumpAndSettle();

      expect(provider.gameState.rack.first.color, 'YELLOW');
      expect(conflictTiles, findsNothing);

      // Undo brings the conflict back.
      await tester.tap(find.byKey(const ValueKey('undo')));
      await tester.pumpAndSettle();
      expect(conflictTiles, findsNWidgets(3));
    });

    testWidgets('deleting one of them clears it', (tester) async {
      final provider = await pumpScreen(tester, threeBlueSevens());

      provider.deleteTile(provider.gameState.rack.first);
      await tester.pumpAndSettle();

      expect(conflictTiles, findsNothing);
    });

    testWidgets('a third joker added from the deck is flagged',
        (tester) async {
      await pumpScreen(
        tester,
        GameState(
          board: [],
          rack: [tile('j1', 'JOKER', 0), tile('j2', 'JOKER', 0)],
        ),
      );

      await tester.tap(find.byKey(const Key('deck')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('deck_color_JOKER')));
      await tester.pump();
      await dragTo(
        tester,
        find.byKey(const Key('deck_tile_JOKER_0')),
        find.byKey(const Key('rack_tiles')),
      );

      expect(
        find.descendant(
          of: find.byKey(const Key('rack_tiles')),
          matching: conflictTiles,
        ),
        findsNWidgets(3),
      );
    });

    testWidgets('Solve points at one of them instead of solving',
        (tester) async {
      await pumpScreen(tester, threeBlueSevens());

      await tester.tap(find.widgetWithText(FloatingActionButton, 'Solve'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('problems-dialog')), findsNothing);
      expect(find.text('Too many of this tile'), findsOneWidget);
      expect(
        tester.widgetList<TileView>(conflictTiles).where((v) => v.selected),
        hasLength(1),
      );

      // The next tap, anywhere, takes both away.
      await tester.tapAt(const Offset(5, 700));
      await tester.pumpAndSettle();
      expect(note, findsNothing);
      expect(
        tester.widgetList<TileView>(conflictTiles).where((v) => v.selected),
        isEmpty,
      );
    });

    testWidgets('with a set that is not valid, Solve says that first',
        (tester) async {
      final state = threeBlueSevens();
      await pumpScreen(
        tester,
        GameState(
          board: [
            ...state.board,
            TileSet(id: 'bad', type: 'INVALID', tiles: [tile('k1', 'BLACK', 1)]),
          ],
          rack: state.rack,
        ),
      );
      await tester.tap(find.widgetWithText(FloatingActionButton, 'Solve'));
      await tester.pumpAndSettle();
      expect(find.text("Can't solve yet"), findsOneWidget);
      expect(
        find.text("The set outlined in red isn't a run or a group."),
        findsOneWidget,
      );
      expect(find.textContaining('BLUE'), findsNothing);
      expect(note, findsNothing);
    });

    testWidgets('a challenge shows it the same way', (tester) async {
      final state = threeBlueSevens();
      await pumpScreen(
        tester,
        state,
        challenge: ArenaChallenge(
          id: 'c1',
          title: 'Solver',
          initialState: state,
          algorithmScore: 1,
          algorithmAfterState: state,
        ),
      );

      expect(conflictTiles, findsNWidgets(3));
    });
  });
}

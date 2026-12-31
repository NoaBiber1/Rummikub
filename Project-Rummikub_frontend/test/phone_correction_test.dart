import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';
import 'package:rummikub_assistant/services/hint_store.dart';
import 'package:rummikub_assistant/widgets/phone_correction.dart';
import 'package:rummikub_assistant/widgets/phone_set.dart';
import 'package:rummikub_assistant/widgets/rummikub_tiles.dart';

/// An iPhone with Safari's bars and without them, a small phone, and one on
/// its side.
const phones = [Size(390, 664), Size(390, 844), Size(360, 640), Size(844, 340)];
const upright = Size(390, 664);

/// Tiles are named by color and value: `R5` is the red 5, `J` a joker.
Tile tile(String name, {String prefix = '', double? confidence}) {
  const colors = {'R': 'RED', 'B': 'BLUE', 'K': 'BLACK', 'Y': 'YELLOW'};
  return Tile(
    id: '$prefix$name',
    color: colors[name[0]] ?? 'JOKER',
    value: name == 'J' ? 0 : int.parse(name.substring(1)),
    confidence: confidence ?? 1,
  );
}

TileSet setOf(String id, String tiles, {String type = 'RUN'}) => TileSet(
  id: id,
  type: type,
  tiles: [for (final name in tiles.split(' ')) tile(name, prefix: '$id-')],
);

/// Three sets on the table, three tiles on the rack.
GameState smallGame() => GameState(
  board: [
    setOf('run', 'R3 R4 R5 R6 R7'),
    setOf('group', 'B9 K9 Y9', type: 'GROUP'),
    setOf('low', 'K1 K2 K3'),
  ],
  rack: [tile('B1'), tile('R8'), tile('J')],
);

Future<GameProvider> pump(
  WidgetTester tester,
  GameState state, {
  Size window = upright,
  bool vision = false,
  ArenaChallenge? challenge,
}) async {
  tester.view.physicalSize = window;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final provider = GameProvider()..updateGameState(state, fromVision: vision);
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: provider,
      child: MaterialApp(home: CorrectionScreen(arenaChallenge: challenge)),
    ),
  );
  await tester.pumpAndSettle();
  return provider;
}

Finder key(String name) => find.byKey(ValueKey(name));

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Taps a tile as it lies on the screen; it leaves the tap to its set.
Future<void> tapTile(WidgetTester tester, String id) async {
  await tester.tapAt(tester.getCenter(key('tile-$id')));
  await tester.pumpAndSettle();
}

List<String> tilesOf(GameProvider provider, String setId) => [
  for (final set in provider.gameState.board)
    if (set.id == setId)
      for (final tile in set.tiles) tile.id,
];

/// A spot on the table with no set on it.
Offset bare(WidgetTester tester) {
  final view = table(tester);
  return Offset(view.left + 3, view.center.dy);
}

Future<void> tapAt(WidgetTester tester, Offset at) async {
  await tester.tapAt(at);
  await tester.pumpAndSettle();
}

/// Whether the tile stands out, as a marked one does.
bool marked(WidgetTester tester, String id) => tester
    .widgetList<TileView>(
      find.descendant(of: key('tile-$id'), matching: find.byType(TileView)),
    )
    .any((view) => view.selected);

/// Whether the tile stands out as the one that was put down last.
bool landed(WidgetTester tester, String id) => tester
    .widgetList<TileView>(
      find.descendant(of: key('tile-$id'), matching: find.byType(TileView)),
    )
    .any((view) => view.highlighted);

/// The empty place for a new set, there while a tile is marked.
final place = key('phone-new-place');

/// The sheet of new tiles.
final sheet = find.byKey(const Key('deck_tray'));

List<String> idsOf(Iterable<Tile> tiles) => [for (final t in tiles) t.id];

Rect table(WidgetTester tester) => tester.getRect(key('phone-scroll'));

ScrollPosition scroll(WidgetTester tester) => tester
    .widget<SingleChildScrollView>(key('phone-scroll'))
    .controller!
    .position;

/// Whether the whole of set [id] is on the table's visible part.
bool whole(WidgetTester tester, String id) {
  final rect = tester.getRect(key(id));
  final view = table(tester);
  return rect.top >= view.top && rect.bottom <= view.bottom;
}

ArenaChallenge challengeOf(GameState state) => ArenaChallenge(
  id: 'c',
  title: 'A challenge',
  initialState: state,
  algorithmScore: 2,
  algorithmAfterState: state,
);

/// 26 sets, more than any phone shows.
GameState crowded() => GameState(
  board: [
    for (var i = 0; i < 26; i++)
      setOf(
        's$i',
        i.isEven
            ? 'R${i ~/ 2 + 1} B${i ~/ 2 + 1} K${i ~/ 2 + 1}'
            : 'Y1 Y2 Y3 Y4',
        type: i.isEven ? 'GROUP' : 'RUN',
      ),
  ],
  rack: [tile('J')],
);

void main() {
  test('only a phone gets the phone layout', () {
    for (final size in [...phones, const Size(932, 430)]) {
      expect(usesPhoneLayout(size), isTrue, reason: '$size');
    }
    for (final size in const [
      Size(768, 1024),
      Size(820, 700),
      Size(1024, 460),
      Size(1280, 600),
      Size(1534, 712),
    ]) {
      expect(usesPhoneLayout(size), isFalse, reason: '$size');
    }
  });

  for (final window in phones) {
    group('$window', () {
      testWidgets('what can be tapped is large enough for a finger', (
        tester,
      ) async {
        await pump(tester, smallGame(), window: window);
        for (final name in ['phone-menu', 'undo', 'go', 'rack-strip']) {
          final size = tester.getSize(key(name));
          expect(size.shortestSide, greaterThanOrEqualTo(40), reason: name);
        }
        expect(
          tester.getSize(find.byKey(const Key('deck'))).height,
          greaterThanOrEqualTo(44),
        );
        expect(
          tester.getSize(key('tile-run-R3')).width,
          greaterThanOrEqualTo(42),
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('the last set of a crowded table scrolls whole into view', (
        tester,
      ) async {
        await pump(tester, crowded(), window: window);
        expect(whole(tester, 's0'), isTrue);
        expect(whole(tester, 's25'), isFalse);
        scroll(tester).jumpTo(scroll(tester).maxScrollExtent);
        await tester.pump();
        expect(whole(tester, 's25'), isTrue);
        // And with the rack open, which leaves less of the table.
        await tap(tester, key('rack-strip'));
        scroll(tester).jumpTo(scroll(tester).maxScrollExtent);
        await tester.pump();
        expect(whole(tester, 's25'), isTrue);
        expect(tester.takeException(), isNull);
      });

      testWidgets('a run of thirteen is on the screen from end to end', (
        tester,
      ) async {
        await pump(
          tester,
          GameState(
            board: [
              setOf('long', [for (var v = 1; v <= 13; v++) 'R$v'].join(' ')),
            ],
            rack: const [],
          ),
          window: window,
        );
        for (var v = 1; v <= 13; v++) {
          final rect = tester.getRect(key('tile-long-R$v'));
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(window.width));
        }
        await tapTile(tester, 'long-R9');
        expect(tester.takeException(), isNull);
      });

      testWidgets('a rack of any size opens and leaves some table', (
        tester,
      ) async {
        for (final count in [0, 14, 44, 106]) {
          final provider = await pump(
            tester,
            GameState(
              board: smallGame().board,
              rack: [
                for (var i = 0; i < count; i++)
                  Tile(id: 'r$i', color: 'BLACK', value: i % 13 + 1),
              ],
            ),
            window: window,
          );
          if (count > 40) expect(key('rack-more'), findsOneWidget);
          await tap(tester, key('rack-strip'));
          expect(table(tester).height, greaterThan(100), reason: '$count');
          if (count > 0) {
            await tester.ensureVisible(key('tile-r${count - 1}'));
            await tester.pumpAndSettle();
            await tapTile(tester, 'r${count - 1}');
            await tapTile(tester, 'run-R7');
            expect(tilesOf(provider, 'run'), contains('r${count - 1}'));
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        }
      });

      testWidgets('every bar fits, with a large text size too', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final state = GameState(
          board: [
            ...smallGame().board,
            // Splits into two valid sets.
            setOf('bad', 'B4 B5 B6 R8 K8 Y8', type: 'INVALID'),
          ],
          rack: [
            for (final name in ['R8', 'B6', 'K7']) tile(name, confidence: 0.4),
          ],
        );
        await pump(tester, state, window: window, vision: true);
        await tapTile(tester, 'bad-B4');
        expect(key('phone-auto-split'), findsOneWidget);
        await tapTile(tester, 'bad-B4');
        expect(key('phone-change'), findsOneWidget);
        await tap(tester, key('phone-cancel'));
        await tap(tester, key('phone-add'));
        await tapTile(tester, 'bad-B4');
        expect(key('sheet-remove'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tap(tester, find.byKey(const Key('deck_close')));
        await tap(tester, key('phone-change'));
        await tap(tester, find.byKey(const Key('deck_close')));
        await tap(tester, key('rack-strip'));
        await tapTile(tester, 'R8');
        expect(find.byKey(const Key('tile_question')), findsOneWidget);
        await tap(tester, find.byKey(const Key('tile_no')));
        expect(find.byKey(const Key('deck_tray')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });
  }

  group('tapping', () {
    testWidgets('a rack tile, then a set, puts it there', (tester) async {
      final provider = await pump(tester, smallGame());
      await tap(tester, key('rack-strip'));
      await tapTile(tester, 'R8');
      expect(find.text('Tap where Red 8 goes'), findsOneWidget);
      await tapTile(tester, 'run-R5');
      expect(tilesOf(provider, 'run').last, 'R8');
      expect(idsOf(provider.gameState.rack), ['B1', 'J']);
      // Nothing is held any more.
      expect(find.text('Correct Tiles'), findsOneWidget);
    });

    // What lies on the table moves by dragging, and a set also by its
    // buttons. Nothing else moves it.
    for (final window in [upright, const Size(844, 340)]) {
      // The rack's arrow: the strip when it is closed, its front when open.
      Finder arrow(bool open) => key(open ? 'rack-close' : 'rack-strip');

      testWidgets('a tap on the rack lets a tile or a set go: $window', (
        tester,
      ) async {
        final provider = await pump(tester, smallGame(), window: window);
        final before = provider.revision;
        void nothingMarked(String after) {
          expect(provider.revision, before, reason: after);
          expect(marked(tester, 'group-K9'), isFalse, reason: after);
          expect(
            find.byKey(const Key('set_handle')),
            findsNothing,
            reason: after,
          );
        }

        // The wood beside the last tile.
        Offset wood() =>
            tester.getRect(find.byKey(const Key('rack_tiles'))).topRight +
            const Offset(-12, 40);

        // A set, the same in Move set, and a tile of it.
        for (final mark in ['set', 'move', 'tile']) {
          Future<void> markIt() async {
            await tapTile(tester, 'group-K9');
            if (mark == 'move') await tap(tester, key('phone-move-set'));
            if (mark == 'tile') await tapTile(tester, 'group-K9');
            expect(key('go'), findsNothing);
          }

          await markIt();
          await tap(tester, arrow(false));
          nothingMarked('$mark, then the arrow that opens the rack');
          expect(key('go'), findsOneWidget);
          await markIt();
          await tapAt(tester, wood());
          nothingMarked('$mark, then the bare rack');
          expect(key('go'), findsOneWidget);
          expect(key('tile-R8'), findsOneWidget);
          // A rack tile that is tapped is marked itself.
          await markIt();
          await tapTile(tester, 'R8');
          nothingMarked('$mark, then a rack tile');
          expect(marked(tester, 'R8'), isTrue);
          await tapAt(tester, wood());
          expect(marked(tester, 'R8'), isFalse);
          await markIt();
          await tap(tester, arrow(true));
          nothingMarked('$mark, then the arrow that closes the rack');
          expect(key('rack-strip'), findsOneWidget);
        }

        // The bare table does the same.
        await tapTile(tester, 'group-K9');
        await tapTile(tester, 'group-K9');
        expect(find.text('Black 9 selected'), findsOneWidget);
        await tapAt(tester, bare(tester));
        nothingMarked('the bare table');
        expect(key('go'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      for (final moving in [false, true]) {
        testWidgets(
          'a marked set stays there${moving ? ', in Move set' : ''}: $window',
          (tester) async {
            final provider = await pump(tester, smallGame(), window: window);
            final before = provider.revision;
            final button = key(moving ? 'phone-forward' : 'phone-move-set');
            Future<void> mark() async {
              await tapTile(tester, 'group-K9');
              if (moving) await tap(tester, key('phone-move-set'));
              expect(button, findsOneWidget);
            }

            await mark();
            expect(
              find.text(moving ? 'Move the set' : 'Set selected'),
              findsOneWidget,
            );

            // The bare table only takes the mark off.
            await tapAt(tester, bare(tester));
            expect(provider.revision, before);
            expect(key('go'), findsOneWidget);

            // Another set is marked instead, and not joined.
            await mark();
            await tapTile(tester, 'low-K2');
            expect(provider.revision, before);
            expect(provider.gameState.board, hasLength(3));
            expect(find.text('Set selected'), findsOneWidget);
            expect(find.byKey(const Key('set_handle')), findsOneWidget);
            await tap(tester, key('phone-remove'));
            expect(tilesOf(provider, 'low'), isEmpty);
            expect(tilesOf(provider, 'group'), hasLength(3));
            expect(tester.takeException(), isNull);
          },
        );
      }

      testWidgets('a rack tile still goes where the tap is: $window', (
        tester,
      ) async {
        final provider = await pump(tester, smallGame(), window: window);
        await tap(tester, arrow(false));
        await tapTile(tester, 'R8');
        expect(find.text('Tap where Red 8 goes'), findsOneWidget);
        await tapTile(tester, 'run-R7');
        expect(tilesOf(provider, 'run').last, 'R8');

        // The bare table only lets go of it, the empty place takes it.
        await tapTile(tester, 'B1');
        await tapAt(tester, bare(tester));
        expect(marked(tester, 'B1'), isFalse);
        expect(provider.gameState.board, hasLength(3));
        await tapTile(tester, 'B1');
        await tap(tester, place);
        expect(idsOf(provider.gameState.board.last.tiles), ['B1']);
        expect(idsOf(provider.gameState.rack), ['J']);

        // A marked set does not hold it up.
        await tapTile(tester, 'run-R3');
        await tapTile(tester, 'J');
        await tapTile(tester, 'run-R7');
        expect(tilesOf(provider, 'run'), contains('J'));
        expect(provider.gameState.rack, isEmpty);
      });

      testWidgets('Add tiles puts them in the marked set: $window', (
        tester,
      ) async {
        final provider = await pump(tester, smallGame(), window: window);
        await tapTile(tester, 'low-K2');
        expect(find.text('Done'), findsNothing);
        await tap(tester, key('phone-add'));
        expect(find.text('Add to this set'), findsOneWidget);
        // It opens on the set's color.
        await tap(tester, find.byKey(const Key('deck_tile_BLACK_4')));
        List<int> low() => [
          for (final set in provider.gameState.board)
            if (set.id == 'low')
              for (final tile in set.tiles) tile.value,
        ];
        expect(low(), [1, 2, 3, 4]);
        // The sheet stays for the next one; a joker goes where it fits.
        await tap(tester, find.byKey(const Key('deck_color_JOKER')));
        await tap(tester, find.byKey(const Key('deck_tile_JOKER_0')));
        expect(low(), [1, 2, 3, 4, 0]);
        expect(provider.gameState.board[2].type, 'RUN');
        expect(provider.gameState.board, hasLength(3));
        expect(provider.gameState.rack, hasLength(3));

        await tap(tester, find.byKey(const Key('deck_close')));
        expect(key('phone-move-set'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    // The sheet of new tiles changes nothing about the other taps: each of
    // these does the same with it open and closed, and leaves it as it was.
    for (final window in phones) {
      for (final adding in [false, true]) {
        Future<GameProvider> start(
          WidgetTester tester, [
          GameState? state,
        ]) async {
          final provider = await pump(
            tester,
            state ?? smallGame(),
            window: window,
          );
          if (adding) await tap(tester, find.byKey(const Key('deck')));
          expect(sheet, adding ? findsOneWidget : findsNothing);
          return provider;
        }

        void sheetStays(WidgetTester tester) {
          expect(sheet, adding ? findsOneWidget : findsNothing);
          expect(tester.takeException(), isNull);
        }

        final how = '${adding ? 'sheet open' : 'sheet closed'}, $window';

        testWidgets('Unite joins a set to the one that is tapped: $how', (
          tester,
        ) async {
          final state = GameState(
            board: [
              setOf('late', 'R7 R8 R9'),
              setOf('group', 'B9 K9 Y9', type: 'GROUP'),
              setOf('early', 'R4 R5 R6'),
            ],
            rack: smallGame().rack,
          );
          final provider = await start(tester, state);
          bool uniting(String id) =>
              tester.widget<PhoneSet>(find.byKey(ValueKey(id)).last).uniting;

          await tapTile(tester, 'late-R8');
          expect(uniting('early'), isFalse);
          await tap(tester, key('phone-unite'));
          expect(find.text('Tap a set to unite'), findsOneWidget);
          for (final id in ['late', 'group', 'early']) {
            expect(uniting(id), isTrue);
          }
          // Called off by its button, by the X, and by a tap on the same set.
          final before = provider.revision;
          for (final off in ['phone-cancel-unite', 'phone-cancel', null]) {
            off == null
                ? await tapTile(tester, 'late-R8')
                : await tap(tester, key(off));
            expect(uniting('early'), isFalse);
            expect(find.byKey(const Key('set_handle')), findsOneWidget);
            await tap(tester, key('phone-unite'));
          }
          expect(provider.revision, before);

          await tapTile(tester, 'early-R4');
          expect(tilesOf(provider, 'early'), [
            'early-R4',
            'early-R5',
            'early-R6',
            'late-R7',
            'late-R8',
            'late-R9',
          ]);
          expect(provider.gameState.board, hasLength(2));
          expect(provider.gameState.board.last.type, 'RUN');
          // Nothing is marked any more: the next tap marks a set.
          expect(find.byKey(const Key('set_handle')), findsNothing);
          await tapTile(tester, 'group-K9');
          expect(provider.gameState.board, hasLength(2));
          expect(key('phone-move-set'), findsOneWidget);
          sheetStays(tester);

          await tap(tester, key('undo'));
          expect(provider.gameState.board, hasLength(3));
          expect(tilesOf(provider, 'late'), hasLength(3));
        });

        testWidgets('a tap moves no tile while a table is corrected: $how', (
          tester,
        ) async {
          final provider = await start(tester);
          final before = provider.revision;
          await tapTile(tester, 'group-K9');
          await tapTile(tester, 'group-K9');
          expect(marked(tester, 'group-K9'), isTrue);
          expect(marked(tester, 'group-B9'), isFalse);
          expect(find.text('Black 9 selected'), findsOneWidget);
          // To be changed or removed, and nothing else.
          expect(key('phone-change'), findsOneWidget);
          expect(key('phone-remove'), adding ? findsNothing : findsOneWidget);
          expect(key('sheet-remove'), adding ? findsOneWidget : findsNothing);
          for (final gone in ['phone-new-set', 'phone-to-rack', 'phone-add']) {
            expect(key(gone), findsNothing);
          }
          // No place is offered for it.
          expect(place, findsNothing);
          for (final set in tester.widgetList<PhoneSet>(
            find.byType(PhoneSet),
          )) {
            expect(set.target, isFalse);
          }
          await tapTile(tester, 'low-K3');
          expect(provider.revision, before);
          expect(marked(tester, 'group-K9'), isFalse);
          expect(marked(tester, 'low-K3'), isFalse);
          expect(key('phone-move-set'), findsOneWidget);
          expect(find.byKey(const Key('set_handle')), findsOneWidget);
          sheetStays(tester);
        });

        testWidgets('the set stays marked while it is worked on: $how', (
          tester,
        ) async {
          final provider = await start(tester);
          List<int> low() => [
            for (final set in provider.gameState.board)
              if (set.id == 'low')
                for (final tile in set.tiles) tile.value,
          ];
          void still(List<int> tiles) {
            expect(low(), tiles);
            expect(find.byKey(const Key('set_handle')), findsOneWidget);
            expect(tester.widget<PhoneSet>(key('low')).open, isTrue);
            expect(find.byType(SnackBar), findsNothing);
            expect(tester.takeException(), isNull);
          }

          // Change one, and think better of another.
          await tapTile(tester, 'low-K1');
          await tapTile(tester, 'low-K1');
          await tap(tester, key('phone-change'));
          expect(find.text('Change Black 1 to:'), findsOneWidget);
          await tap(tester, find.byKey(const Key('deck_tile_BLACK_4')));
          still([2, 3, 4]);
          await tapTile(tester, 'low-K3');
          await tap(tester, key('phone-change'));
          await tap(tester, find.byKey(const Key('deck_close')));
          still([2, 3, 4]);
          // Remove one from the same sheet, and one with the button.
          await tapTile(tester, 'low-K3');
          await tap(tester, key('phone-change'));
          await tap(tester, key('tile-remove'));
          still([2, 4]);
          await tapTile(tester, 'low-K2');
          await tap(tester, key(adding ? 'sheet-remove' : 'phone-remove'));
          still([4]);
          // And add to it.
          if (!adding) await tap(tester, key('phone-add'));
          await tap(tester, find.byKey(const Key('deck_tile_BLACK_5')));
          await tap(tester, find.byKey(const Key('deck_tile_BLACK_6')));
          still([4, 5, 6]);
          expect(provider.gameState.board, hasLength(3));
        });

        testWidgets('the bare table takes off every mark: $how', (
          tester,
        ) async {
          final provider = await start(tester);
          final before = provider.revision;
          for (final taps in [1, 2]) {
            for (var i = 0; i < taps; i++) {
              await tapTile(tester, 'group-K9');
            }
            expect(marked(tester, 'group-K9'), taps == 2);
            await tapAt(tester, bare(tester));
            expect(marked(tester, 'group-K9'), isFalse);
            expect(find.byKey(const Key('set_handle')), findsNothing);
            expect(key('go'), findsOneWidget);
            sheetStays(tester);
          }
          expect(provider.revision, before);
        });

        testWidgets('the buttons work: $how', (tester) async {
          final provider = await start(tester);
          await tapTile(tester, 'run-R3');
          await tap(tester, key('phone-split'));
          await tap(tester, key('cut-2'));
          expect(tilesOf(provider, 'run'), ['run-R3', 'run-R4']);
          await tap(tester, key('undo'));

          await tapTile(tester, 'run-R3');
          await tap(tester, key('phone-move-set'));
          await tap(tester, key('phone-forward'));
          expect(provider.gameState.board[1].id, 'run');
          await tapAt(tester, bare(tester));

          await tapTile(tester, 'group-K9');
          await tap(tester, key('phone-move-set'));
          await tap(tester, key('phone-to-rack'));
          expect(idsOf(provider.gameState.rack), contains('group-K9'));
          await tap(tester, key('undo'));

          await tapTile(tester, 'low-K1');
          await tapTile(tester, 'low-K1');
          await tap(tester, key('phone-change'));
          expect(find.text('Change Black 1 to:'), findsOneWidget);
          await tap(tester, find.byKey(const Key('deck_tile_BLACK_4')));
          expect(
            [
              for (final set in provider.gameState.board)
                if (set.id == 'low')
                  for (final tile in set.tiles) tile.value,
            ],
            [2, 3, 4],
          );
          sheetStays(tester);

          // The set is still marked.
          await tap(tester, key('phone-remove'));
          expect(provider.gameState.board, hasLength(2));
          sheetStays(tester);
        });

        testWidgets('tiles are taken off a set one by one: $how', (
          tester,
        ) async {
          final provider = await start(tester);
          await tapTile(tester, 'run-R3');
          final remove = key(adding ? 'sheet-remove' : 'phone-remove');
          for (final id in ['run-R4', 'run-R7', 'run-R3']) {
            final left = tilesOf(provider, 'run').length - 1;
            await tapTile(tester, id);
            await tap(tester, remove);
            expect(tilesOf(provider, 'run'), hasLength(left));
            expect(tilesOf(provider, 'run'), isNot(contains(id)));
            // The set waits for the next one.
            expect(find.byKey(const Key('set_handle')), findsOneWidget);
            expect(key('phone-move-set'), findsOneWidget);
            // No message lies over it.
            expect(find.byType(SnackBar), findsNothing);
          }
          await tapTile(tester, 'run-R5');
          await tap(tester, remove);
          await tapTile(tester, 'run-R6');
          await tap(tester, remove);
          expect(provider.gameState.board, hasLength(2));
          // Nothing is left to be marked.
          expect(key('go'), findsOneWidget);
          sheetStays(tester);
        });

        testWidgets('a set of one tile is that tile: $how', (tester) async {
          final provider = await start(
            tester,
            GameState(
              board: [
                setOf('one', 'K4', type: 'INVALID'),
                ...smallGame().board,
              ],
              rack: const [],
            ),
          );
          await tapTile(tester, 'one-K4');
          expect(marked(tester, 'one-K4'), isTrue);
          expect(find.byKey(const Key('set_handle')), findsNothing);
          expect(find.text('Black 4 selected'), findsOneWidget);
          // Another tap lets go of it, not of the tile alone.
          await tapTile(tester, 'one-K4');
          expect(key('go'), findsOneWidget);
          await tapTile(tester, 'one-K4');
          await tap(tester, key('phone-cancel'));
          expect(key('go'), findsOneWidget);
          // It is a set to unite with all the same.
          await tapTile(tester, 'low-K1');
          await tap(tester, key('phone-unite'));
          await tapTile(tester, 'one-K4');
          expect(tilesOf(provider, 'one'), hasLength(4));
          expect(provider.gameState.board.first.type, 'RUN');
          expect(provider.gameState.board, hasLength(3));
          sheetStays(tester);
        });

        testWidgets('a rack tile goes where the tap is: $how', (tester) async {
          final provider = await start(tester);
          await tap(tester, key('rack-strip'));
          await tapTile(tester, 'R8');
          expect(marked(tester, 'R8'), isTrue);
          expect(key('phone-add'), findsOneWidget);
          await tapTile(tester, 'run-R7');
          expect(tilesOf(provider, 'run').last, 'R8');
          await tapTile(tester, 'B1');
          await tapAt(tester, bare(tester));
          expect(provider.gameState.board, hasLength(3));
          await tapTile(tester, 'B1');
          await tap(tester, place);
          expect(idsOf(provider.gameState.board.last.tiles), ['B1']);
          // On its side a phone has no height for both.
          if (window.width < 600) sheetStays(tester);
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('rack and sheet leave some of the table: $window', (
        tester,
      ) async {
        await pump(
          tester,
          GameState(
            board: smallGame().board,
            rack: [
              for (var i = 0; i < 30; i++)
                Tile(id: 'r$i', color: 'BLACK', value: i % 13 + 1),
            ],
          ),
          window: window,
        );
        await tap(tester, find.byKey(const Key('deck')));
        expect(table(tester).height, greaterThan(110));
        await tap(tester, key('rack-strip'));
        expect(key('rack-close'), findsOneWidget);
        expect(table(tester).height, greaterThan(110));
        expect(sheet, window.width < 600 ? findsOneWidget : findsNothing);
        if (window.width > 600) {
          await tap(tester, find.byKey(const Key('deck')));
          expect(sheet, findsOneWidget);
          expect(key('rack-strip'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      });
    }

    for (final window in phones) {
      testWidgets('the empty place is at hand on a full table: $window', (
        tester,
      ) async {
        final provider = await pump(tester, crowded(), window: window);
        await tap(tester, key('rack-strip'));
        await tapTile(tester, 'J');
        final view = table(tester);
        final rect = tester.getRect(place);
        expect(rect.width, greaterThan(view.width * 0.75));
        expect(rect.height, greaterThanOrEqualTo(40));
        expect(view.expandToInclude(rect), view);
        // The last set still comes out from under it.
        scroll(tester).jumpTo(scroll(tester).maxScrollExtent);
        await tester.pump();
        expect(tester.getRect(place), rect);
        expect(tester.getRect(key('s25')).bottom, lessThanOrEqualTo(rect.top));
        await tap(tester, place);
        expect(provider.gameState.board, hasLength(27));
        final made = provider.gameState.board.last;
        expect(idsOf(made.tiles), ['J']);
        expect(whole(tester, made.id), isTrue);
        expect(tester.takeException(), isNull);
      });
    }

    for (final window in phones) {
      for (final solving in [false, true]) {
        // Sets of every length, side by side and at both edges.
        GameState mixed() => GameState(
          board: [
            for (final (i, count) in const [
              1, 5, 3, 3, 4, 3, 2, 2, 2, 6, 1, 1, 1, 13, 4, 1, 3, 3, 7, 9, 1, //
            ].indexed)
              setOf('m$i', [
                for (var v = 1; v <= count; v++) 'R$v',
              ].join(' '), type: 'INVALID'),
          ],
          rack: const [],
        );

        testWidgets(
          'the marked set grows and leaves the others: $window, '
          '${solving ? 'a challenge' : 'editing'}',
          (tester) async {
            final state = mixed();
            final provider = await pump(
              tester,
              state,
              window: window,
              challenge: solving ? challengeOf(state) : null,
            );
            final before = provider.revision;
            // In the coordinates of the table, wherever it is scrolled to.
            Rect rectOf(Finder of) =>
                tester.getRect(of).shift(Offset(0, scroll(tester).pixels));
            Map<String, Rect> all() => {
              for (final set in state.board) set.id: rectOf(key(set.id)),
            };
            final closed = all();
            for (final set in state.board) {
              for (final tile in {set.tiles.first, set.tiles.last}) {
                await tester.ensureVisible(key('tile-${tile.id}'));
                await tester.pumpAndSettle();
                final was = rectOf(key('tile-${tile.id}'));
                await tapTile(tester, tile.id);
                final now = rectOf(key('tile-${tile.id}'));
                final grown = rectOf(key(set.id));
                final reason = '${set.id}, ${tile.id}';
                expect(now.width, greaterThan(was.width + 3.9), reason: reason);
                // Under the finger, so that a second tap finds it.
                expect(now.contains(was.center), isTrue, reason: reason);
                // All of it is on the table.
                expect(grown.left, greaterThanOrEqualTo(0), reason: reason);
                expect(
                  grown.right,
                  lessThanOrEqualTo(window.width),
                  reason: reason,
                );
                for (final other in state.board) {
                  if (other.id == set.id) continue;
                  final rect = rectOf(key(other.id));
                  expect(
                    (rect.topLeft - closed[other.id]!.topLeft).distance,
                    lessThan(0.01),
                    reason: reason,
                  );
                  // Enough of every other set is left to be tapped: a part as
                  // high as it is, or as wide, and as thick as half a finger.
                  final hidden = rect.intersect(grown);
                  if (hidden.width <= 0 || hidden.height <= 0) continue;
                  final left = [
                    hidden.left - rect.left,
                    rect.right - hidden.right,
                    hidden.top - rect.top,
                    rect.bottom - hidden.bottom,
                  ].reduce((a, b) => a > b ? a : b);
                  expect(
                    left,
                    greaterThanOrEqualTo(22),
                    reason: '$reason over ${other.id}',
                  );
                }
                await tap(tester, key('phone-cancel'));
              }
            }
            expect(provider.revision, before);
            expect(tester.takeException(), isNull);
          },
        );
      }

      testWidgets('a tap just beside a set is meant for it: $window', (
        tester,
      ) async {
        await pump(tester, smallGame(), window: window);
        final rect = tester.getRect(key('run'));
        await tapAt(tester, rect.bottomCenter + const Offset(0, 3));
        expect(tester.widget<PhoneSet>(key('run')).open, isTrue);
        // With something marked it only lets go.
        final other = tester.getRect(key('low'));
        await tapAt(tester, other.bottomCenter + const Offset(0, 3));
        expect(key('go'), findsOneWidget);
      });
    }

    // A finger often taps twice. What comes up under the second tap is not
    // meant.
    for (final window in phones) {
      testWidgets('a double tap does no more than one: $window', (
        tester,
      ) async {
        final provider = await pump(
          tester,
          GameState(
            board: [setOf('one', 'K4', type: 'INVALID'), ...smallGame().board],
            rack: const [],
          ),
          window: window,
        );
        await tapTile(tester, 'one-K4');
        final remove = tester.getCenter(key('phone-remove'));
        await tester.tapAt(remove);
        await tester.pump(const Duration(milliseconds: 80));
        // Solve is there now, and publishes a challenge.
        expect(key('go'), findsOneWidget);
        await tester.tapAt(remove);
        await tester.pumpAndSettle();
        expect(find.byType(CorrectionScreen), findsOneWidget);
        expect(key('problems-dialog'), findsNothing);
        expect(provider.gameState.board, hasLength(3));
        expect(find.byType(SnackBar), findsOneWidget);

        // A message is gone with the next tap: it would lie over the buttons.
        await tapTile(tester, 'run-R5');
        expect(find.byType(SnackBar), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    // It once added a tile to the marked tile's set with every tap there.
    for (final window in [upright, const Size(844, 340)]) {
      testWidgets('with a tile marked the sheet only lets go: $window', (
        tester,
      ) async {
        final provider = await pump(tester, smallGame(), window: window);
        await tap(tester, find.byKey(const Key('deck')));
        final before = provider.revision;
        Offset beside() =>
            tester.getRect(sheet).bottomLeft + const Offset(4, -30);
        for (final where in ['deck_tile_RED_12', 'deck_color_RED', null]) {
          await tapTile(tester, 'run-R7');
          if (where == 'deck_color_RED') {
            // The colors are there while only the set is marked.
            await tap(tester, find.byKey(Key(where!)));
            expect(find.byKey(const Key('set_handle')), findsOneWidget);
            await tapAt(tester, bare(tester));
            continue;
          }
          await tapTile(tester, 'run-R7');
          expect(marked(tester, 'run-R7'), isTrue);
          where == null
              ? await tapAt(tester, beside())
              : await tap(tester, find.byKey(Key(where)));
          expect(provider.revision, before, reason: where);
          expect(marked(tester, 'run-R7'), isFalse, reason: where);
          expect(find.byKey(const Key('set_handle')), findsNothing);
          expect(find.text('Pick a tile to add'), findsOneWidget);
          expect(sheet, findsOneWidget);
        }

        // With only its set marked, one tap adds one tile to it.
        await tapTile(tester, 'run-R7');
        await tap(tester, find.byKey(const Key('deck_tile_RED_8')));
        expect(tilesOf(provider, 'run'), hasLength(6));
        await tap(tester, find.byKey(const Key('deck_tile_RED_9')));
        expect(tilesOf(provider, 'run'), hasLength(7));
        expect(find.byKey(const Key('set_handle')), findsOneWidget);
        // Beside the numbers nothing happens to it.
        await tapAt(tester, beside());
        expect(find.byKey(const Key('set_handle')), findsOneWidget);
        expect(provider.gameState.board, hasLength(3));
        expect(tester.takeException(), isNull);
      });
    }

    for (final window in phones) {
      testWidgets('the sheet has a place to remove a marked tile: $window', (
        tester,
      ) async {
        final provider = await pump(tester, smallGame(), window: window);
        await tap(tester, find.byKey(const Key('deck')));
        await tap(tester, find.byKey(const Key('deck_color_RED')));
        final numbers = [
          for (var v = 1; v <= 13; v++) find.byKey(Key('deck_tile_RED_$v')),
        ];
        List<Rect> places() => [for (final n in numbers) tester.getRect(n)];
        final before = places();
        final whole = tester.getRect(sheet);

        await tapTile(tester, 'run-R3');
        expect(key('sheet-remove'), findsNothing);
        for (final (id, name) in [
          ('run-R7', 'Red 7'),
          ('run-R3', 'Red 3'),
          ('run-R5', 'Red 5'),
        ]) {
          await tapTile(tester, id);
          expect(find.text('Remove $name'), findsOneWidget);
          final size = tester.getSize(key('sheet-remove'));
          expect(size.width, greaterThan(200));
          expect(size.height, greaterThanOrEqualTo(42));
          // Nothing moves under the finger.
          expect(places(), before);
          expect(tester.getRect(sheet), whole);
          await tap(tester, key('sheet-remove'));
          expect(tilesOf(provider, 'run'), isNot(contains(id)));
          expect(key('sheet-remove'), findsNothing);
          expect(places(), before);
          expect(find.byKey(const Key('set_handle')), findsOneWidget);
          expect(find.byType(SnackBar), findsNothing);
        }
        expect(tilesOf(provider, 'run'), ['run-R4', 'run-R6']);
        await tap(tester, key('undo'));
        expect(tilesOf(provider, 'run'), ['run-R4', 'run-R5', 'run-R6']);
        expect(provider.gameState.rack, hasLength(3));

        // A rack tile keeps the buttons it had.
        if (window.width < 600) {
          await tap(tester, key('rack-strip'));
          await tapTile(tester, 'R8');
          expect(key('sheet-remove'), findsNothing);
          expect(key('phone-remove'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('Unite needs another set', (tester) async {
      await pump(
        tester,
        GameState(board: [setOf('run', 'R3 R4 R5')], rack: const []),
      );
      await tapTile(tester, 'run-R3');
      final button = tester.widget<ButtonStyleButton>(
        find.descendant(
          of: key('phone-unite'),
          matching: find.bySubtype<ButtonStyleButton>(),
        ),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets('a question about a tile leaves the sheet open', (
      tester,
    ) async {
      final provider = await pump(
        tester,
        GameState(
          board: [
            TileSet(
              id: 'run',
              type: 'RUN',
              tiles: [tile('R3'), tile('R4'), tile('R5', confidence: 0.4)],
            ),
          ],
          rack: const [],
        ),
        vision: true,
      );
      await tap(tester, find.byKey(const Key('deck')));
      await tapTile(tester, 'R5');
      expect(find.text('Is this Red 5?'), findsOneWidget);
      await tap(tester, find.byKey(const Key('tile_no')));
      expect(find.text('Change Red 5 to:'), findsOneWidget);
      // The table is only looked at until that is done.
      await tapTile(tester, 'R3');
      expect(find.byKey(const Key('set_handle')), findsNothing);
      await tap(tester, find.byKey(const Key('deck_tile_RED_6')));
      expect(provider.gameState.board.single.tiles.last.value, 6);
      expect(sheet, findsOneWidget);
      // And its set is marked, for its next tile.
      expect(find.text('Add to this set'), findsOneWidget);
    });

    testWidgets('a new tile that waits is let go with the sheet', (
      tester,
    ) async {
      final provider = await pump(tester, smallGame());
      final before = provider.revision;
      await tap(tester, find.byKey(const Key('deck')));
      await tap(tester, find.byKey(const Key('deck_tile_RED_8')));
      expect(key('phone-change'), findsNothing);
      await tap(tester, find.byKey(const Key('deck_close')));
      expect(find.text('Correct Tiles'), findsOneWidget);
      await tapAt(tester, bare(tester));
      expect(provider.revision, before);
    });

    testWidgets('a joker goes in order wherever its run is tapped', (
      tester,
    ) async {
      final provider = await pump(
        tester,
        GameState(
          board: [setOf('run', 'R3 R4 R6 R7', type: 'INVALID')],
          rack: [tile('J'), tile('R8')],
        ),
      );
      await tap(tester, key('rack-strip'));
      await tapTile(tester, 'J');
      await tapTile(tester, 'run-R3');
      const joined = ['run-R3', 'run-R4', 'J', 'run-R6', 'run-R7'];
      expect(tilesOf(provider, 'run'), joined);
      expect(provider.gameState.board.single.type, 'RUN');
      await tapTile(tester, 'R8');
      await tapTile(tester, 'run-R4');
      expect(tilesOf(provider, 'run'), [...joined, 'R8']);
    });

    testWidgets('a tap on its own set marks another tile of it', (
      tester,
    ) async {
      final state = smallGame();
      // With a joker the order of a set is kept, so a move would show.
      final provider = await pump(
        tester,
        GameState(board: [setOf('run', 'R3 J R5 R6')], rack: state.rack),
      );
      final before = provider.revision;
      await tapTile(tester, 'run-R6');
      await tapTile(tester, 'run-R6');
      await tapTile(tester, 'run-R3');
      expect(find.text('Red 3 selected'), findsOneWidget);
      expect(provider.revision, before);
    });

    testWidgets('a set that Undo took away takes no more tiles', (
      tester,
    ) async {
      final provider = await pump(tester, smallGame());
      await tapTile(tester, 'run-R7');
      await tap(tester, key('phone-split'));
      await tap(tester, key('cut-3'));
      await tapTile(tester, 'run-R7');
      await tap(tester, key('phone-add'));
      await tap(tester, key('undo'));
      await tap(tester, find.byKey(const Key('deck_tile_RED_9')));
      expect(tester.takeException(), isNull);
      expect(provider.gameState.board, hasLength(3));
      expect(tilesOf(provider, 'run'), hasLength(5));
    });

    testWidgets('a held tile tapped again is let go', (tester) async {
      final provider = await pump(tester, smallGame());
      final before = provider.revision;
      await tapTile(tester, 'run-R7');
      await tapTile(tester, 'run-R7');
      await tapTile(tester, 'run-R7');
      expect(key('phone-move-set'), findsOneWidget);
      await tap(tester, key('phone-cancel'));
      expect(key('go'), findsOneWidget);
      expect(provider.revision, before);
    });

    testWidgets('a set moves one place at a time and stays held', (
      tester,
    ) async {
      final provider = await pump(tester, smallGame());
      List<String> order() => [
        for (final set in provider.gameState.board) set.id,
      ];
      bool canPress(String name) =>
          tester
              .widget<ButtonStyleButton>(
                find.descendant(
                  of: key(name),
                  matching: find.bySubtype<ButtonStyleButton>(),
                ),
              )
              .onPressed !=
          null;

      await tapTile(tester, 'run-R3');
      await tap(tester, key('phone-move-set'));
      expect(canPress('phone-backward'), isFalse);

      await tap(tester, key('phone-forward'));
      expect(order(), ['group', 'run', 'low']);
      await tap(tester, key('phone-forward'));
      expect(order(), ['group', 'low', 'run']);
      expect(canPress('phone-forward'), isFalse);
      await tap(tester, key('phone-backward'));
      expect(order(), ['group', 'run', 'low']);

      // Still held; Undo works, and a second tap on it lets it go.
      expect(find.text('Move the set'), findsOneWidget);
      expect(find.text('Done'), findsNothing);
      await tap(tester, key('undo'));
      expect(order(), ['group', 'low', 'run']);
      await tapTile(tester, 'run-R3');
      expect(key('go'), findsOneWidget);
    });

    testWidgets('Split, then a tap between two tiles, cuts there', (
      tester,
    ) async {
      final provider = await pump(tester, smallGame());
      await tapTile(tester, 'run-R3');
      // Nothing to cut with until Split is pressed.
      expect(key('cut-3'), findsNothing);
      await tap(tester, key('phone-split'));
      expect(find.text('Tap where to cut'), findsOneWidget);
      for (var at = 1; at <= 4; at++) {
        expect(key('cut-$at'), findsOneWidget);
      }
      expect(key('cut-5'), findsNothing);

      await tap(tester, key('cut-3'));
      expect(tilesOf(provider, 'run'), ['run-R3', 'run-R4', 'run-R5']);
      expect(provider.gameState.board, hasLength(4));
      expect(idsOf(provider.gameState.board[1].tiles), ['run-R6', 'run-R7']);
      expect(key('go'), findsOneWidget);
    });

    // A finger does not hit a line 3 px wide: anywhere on a tile cuts at the
    // side of it that is nearer.
    for (final (name, tile, dx, left) in [
      ('left of the middle', 'run-R5', 0.3, 2),
      ('right of the middle', 'run-R5', 0.7, 3),
      ('on the first tile', 'run-R3', 0.1, 1),
      ('on the last tile', 'run-R7', 0.9, 4),
    ]) {
      testWidgets('a cut takes the nearest gap: $name', (tester) async {
        final provider = await pump(tester, smallGame());
        await tapTile(tester, 'run-R3');
        await tap(tester, key('phone-split'));
        final rect = tester.getRect(key('tile-$tile'));
        await tester.tapAt(
          Offset(rect.left + rect.width * dx, rect.center.dy),
        );
        await tester.pumpAndSettle();
        expect(tilesOf(provider, 'run'), hasLength(left));
      });
    }

    testWidgets('a cut can be called off', (tester) async {
      final provider = await pump(tester, smallGame());
      final before = provider.revision;
      await tapTile(tester, 'run-R3');
      await tap(tester, key('phone-split'));
      await tap(tester, key('phone-cancel-split'));
      expect(key('cut-1'), findsNothing);
      // The set is still open.
      expect(key('phone-move-set'), findsOneWidget);

      await tap(tester, key('phone-split'));
      await tap(tester, key('phone-cancel'));
      expect(key('cut-1'), findsNothing);

      // A tap on another set opens that one, and cuts nothing.
      await tap(tester, key('phone-split'));
      await tapTile(tester, 'group-K9');
      expect(key('cut-1'), findsNothing);
      expect(find.byKey(const Key('set_handle')), findsOneWidget);
      expect(find.textContaining('Group'), findsNothing);
      // So does the rack: its tile is held as always.
      await tap(tester, key('phone-split'));
      await tap(tester, key('rack-strip'));
      await tapTile(tester, 'R8');
      expect(find.text('Tap where Red 8 goes'), findsOneWidget);
      expect(provider.revision, before);
    });

    testWidgets('a set in two lines is cut between them too', (tester) async {
      GameState long() => GameState(
        board: [
          setOf('long', [for (var v = 1; v <= 13; v++) 'R$v'].join(' ')),
        ],
        rack: const [],
      );
      final first = PhoneSet.perLine(13, 390 - 16);
      expect(first, lessThan(13));

      final provider = await pump(tester, long());
      await tapTile(tester, 'long-R1');
      await tap(tester, key('phone-split'));
      await tap(tester, key('cut-$first'));
      expect(tilesOf(provider, 'long'), hasLength(first));

      // And inside the second line.
      await tap(tester, key('undo'));
      await tapTile(tester, 'long-R1');
      await tap(tester, key('phone-split'));
      await tap(tester, key('cut-${first + 2}'));
      expect(tilesOf(provider, 'long'), hasLength(first + 2));
    });

    testWidgets('a set is auto-split', (tester) async {
      final provider = await pump(
        tester,
        GameState(
          board: [setOf('bad', 'B4 B5 B6 R8 K8 Y8', type: 'INVALID')],
          rack: const [],
        ),
      );
      await tapTile(tester, 'bad-B4');
      await tap(tester, key('phone-auto-split'));
      expect(provider.gameState.board, hasLength(2));
      expect(provider.gameState.board.any((set) => set.isInvalid), isFalse);
    });

    testWidgets('a set and a tile are removed, with an Undo', (tester) async {
      final provider = await pump(tester, smallGame());
      await tapTile(tester, 'group-K9');
      await tap(tester, key('phone-remove'));
      expect(provider.gameState.board, hasLength(2));
      expect(find.text('Removed set of 3 tiles'), findsOneWidget);
      await tap(tester, key('removed-undo'));
      expect(provider.gameState.board, hasLength(3));

      await tapTile(tester, 'run-R7');
      await tapTile(tester, 'run-R7');
      await tap(tester, key('phone-remove'));
      expect(tilesOf(provider, 'run'), hasLength(4));
      // The set is still marked, with Undo above.
      expect(find.text('Removed Red 7'), findsNothing);
      expect(find.byKey(const Key('set_handle')), findsOneWidget);
      await tap(tester, key('undo'));
      expect(tilesOf(provider, 'run'), hasLength(5));
    });

    testWidgets('a tile is changed for the right one', (tester) async {
      final provider = await pump(tester, smallGame());
      await tapTile(tester, 'group-Y9');
      await tapTile(tester, 'group-Y9');
      await tap(tester, key('phone-change'));
      expect(find.text('Change Yellow 9 to:'), findsOneWidget);
      await tap(tester, find.byKey(const Key('deck_color_RED')));
      await tap(tester, find.byKey(const Key('deck_tile_RED_9')));
      final changed = provider.gameState.board[1].tiles.firstWhere(
        (tile) => tile.id == 'group-Y9',
      );
      expect((changed.color, changed.value), ('RED', 9));
      expect(find.byKey(const Key('deck_tray')), findsNothing);
    });

    testWidgets('undo while a tile is being changed breaks nothing', (
      tester,
    ) async {
      final provider = await pump(tester, smallGame());
      await tapTile(tester, 'run-R7');
      await tap(tester, key('phone-split'));
      await tap(tester, key('cut-4'));
      final made = provider.gameState.board[1].id;
      expect(tilesOf(provider, made), ['run-R7']);
      await tapTile(tester, 'run-R7');
      await tap(tester, key('phone-change'));
      await tap(tester, key('undo'));
      await tap(tester, find.byKey(const Key('deck_tile_RED_9')));
      expect(tester.takeException(), isNull);
      expect(tilesOf(provider, 'run'), hasLength(5));
      expect(find.byKey(const Key('deck_tray')), findsNothing);
    });

    testWidgets('new tiles go on a set, to a new set and on the rack', (
      tester,
    ) async {
      final provider = await pump(tester, smallGame());
      await tap(tester, find.byKey(const Key('deck')));
      await tap(tester, find.byKey(const Key('deck_color_RED')));
      await tap(tester, find.byKey(const Key('deck_tile_RED_8')));
      expect(find.text('Tap where Red 8 goes'), findsOneWidget);
      await tapTile(tester, 'run-R5');
      expect(provider.gameState.board.first.tiles.last.value, 8);

      // The sheet stays open for the next one.
      await tap(tester, find.byKey(const Key('deck_tile_RED_12')));
      final before = provider.revision;
      await tapAt(tester, bare(tester));
      expect(provider.revision, before);
      await tap(tester, find.byKey(const Key('deck_tile_RED_12')));
      await tap(tester, place);
      expect(provider.gameState.board.last.tiles.single.value, 12);
      await tap(tester, find.byKey(const Key('deck_color_JOKER')));
      await tap(tester, find.byKey(const Key('deck_tile_JOKER_0')));
      await tap(tester, key('phone-to-rack'));
      expect(provider.gameState.rack.last.color, 'JOKER');
      expect(provider.gameState.rack, hasLength(4));

      await tap(tester, find.byKey(const Key('deck_close')));
      expect(key('go'), findsOneWidget);
    });

    testWidgets('a set that opens at the edge scrolls whole into view', (
      tester,
    ) async {
      await pump(tester, crowded());
      final view = table(tester);
      final cut = [
        for (var i = 0; i < 26; i++)
          if (tester.getRect(key('s$i')) case final rect
              when rect.top < view.bottom - 20 && rect.bottom > view.bottom)
            (i, rect),
      ];
      expect(cut, isNotEmpty);
      final (i, rect) = cut.first;
      await tester.tapAt(Offset(rect.center.dx, view.bottom - 5));
      await tester.pumpAndSettle();
      expect(whole(tester, 's$i'), isTrue);
    });
  });

  // What is marked, what is tapped, and what is marked then. `*` stands for a
  // change on the table or the rack; everything else is harmless.
  group('the flow of taps', () {
    const none = 'nothing', bare = 'the bare table', x = 'phone-cancel';
    const pick = 'deck_tile_RED_12', color = 'deck_color_YELLOW';
    // Each start is the taps that lead to it.
    const starts = {
      'nothing': <String>[],
      'a set': ['run-R5'],
      'a table tile': ['run-R5', 'run-R5'],
      'a lone tile': ['one-Y2'],
      'a rack tile': ['R8'],
      'a new tile': ['deck_tile_RED_11'],
      'Unite': ['run-R5', 'phone-unite'],
      'Split': ['run-R5', 'phone-split'],
      'Move set': ['run-R5', 'phone-move-set'],
    };
    // A table that is corrected, set by set.
    const editing = {
      'nothing': {
        'low-K2': 'set low',
        'one-Y2': 'tile one-Y2',
        'R8': 'tile R8',
        bare: none,
        'rack-close': none,
        pick: 'new RED 12',
        color: none,
      },
      'a set': {
        'run-R3': 'tile run-R3',
        'low-K2': 'set low',
        'one-Y2': 'tile one-Y2',
        'R8': 'tile R8',
        bare: none,
        'rack-close': none,
        x: none,
        pick: '*set run',
        color: 'set run',
        'phone-remove': '*nothing',
        'phone-unite': 'unite run',
        'phone-split': 'split run',
        'phone-move-set': 'move run',
      },
      'a table tile': {
        'low-K2': 'set low',
        'one-Y2': 'tile one-Y2',
        'run-R3': 'tile run-R3',
        'run-R5': 'set run',
        x: 'set run',
        'R8': 'tile R8',
        bare: none,
        'rack-close': none,
        pick: none,
        'sheet-remove': '*set run',
        'phone-change': 'change',
        'phone-change, $pick': '*set run',
        'phone-change, deck_close': 'set run',
        'phone-change, tile-remove': '*set run',
      },
      'a lone tile': {
        'low-K2': 'set low',
        'one-Y2': none,
        x: none,
        bare: none,
        pick: none,
        'sheet-remove': '*nothing',
        'phone-change, deck_tile_YELLOW_12': '*nothing',
      },
      'a rack tile': {
        'low-K2': '*nothing',
        'phone-new-place': '*nothing',
        'J': 'tile J',
        'R8': none,
        x: none,
        bare: none,
        'rack-close': none,
        pick: none,
        color: none,
        'phone-remove': '*nothing',
        'phone-change': 'change',
        'phone-change, $pick': '*nothing',
      },
      'a new tile': {
        'low-K2': '*nothing',
        'phone-new-place': '*nothing',
        'phone-to-rack': '*nothing',
        pick: 'new RED 12',
        'deck_tile_RED_11': none,
        color: none,
        'R8': 'tile R8',
        x: none,
        bare: none,
        'rack-close': none,
      },
      'Unite': {
        'low-K2': '*nothing',
        'run-R3': 'set run',
        'phone-cancel-unite': 'set run',
        x: 'set run',
        'R8': 'tile R8',
        bare: none,
        'rack-close': none,
        pick: 'set run',
      },
      'Split': {
        'run-R3': '*nothing',
        'low-K2': 'set low',
        'phone-cancel-split': 'set run',
        x: 'set run',
        'R8': 'tile R8',
        bare: none,
        'rack-close': none,
        pick: 'set run',
      },
      'Move set': {
        'phone-forward': '*move run',
        'phone-to-rack': '*nothing',
        'run-R3': none,
        'low-K2': 'set low',
        x: 'set run',
        'R8': 'tile R8',
        bare: none,
        'rack-close': none,
        pick: 'set run',
      },
    };
    // A challenge, which is about moving tiles. One tap on a tile marks it, and
    // a second one its set.
    const solving = {
      'nothing': {
        'low-K2': 'tile low-K2',
        'one-Y2': 'tile one-Y2',
        'R8': 'tile R8',
        bare: none,
        'rack-close': none,
      },
      'a table tile': {
        'low-K2': '*nothing',
        'one-Y2': '*nothing',
        'phone-new-place': '*nothing',
        'run-R3': 'tile run-R3',
        'run-R5': 'set run',
        x: none,
        'R8': 'tile R8',
        bare: none,
        'rack-close': none,
      },
      'a lone tile': {
        'low-K2': '*nothing',
        'one-Y2': none,
        x: none,
        bare: none,
      },
      'a set': {
        'run-R3': 'tile run-R3',
        'low-K2': 'tile low-K2',
        'R8': 'tile R8',
        x: none,
        bare: none,
        'rack-close': none,
        'phone-unite': 'unite run',
        'phone-split': 'split run',
        'phone-move-set': 'move run',
      },
      'a rack tile': {
        'low-K2': '*nothing',
        'phone-new-place': '*nothing',
        'J': 'tile J',
        'R8': none,
        x: none,
        bare: none,
        'rack-close': none,
      },
      'Unite': {
        'low-K2': '*nothing',
        'run-R3': 'set run',
        'phone-cancel-unite': 'set run',
        x: 'set run',
        'R8': 'tile R8',
        bare: none,
        'rack-close': none,
      },
      'Split': {
        'run-R3': '*nothing',
        'low-K2': 'tile low-K2',
        'phone-cancel-split': 'set run',
        x: 'set run',
        'R8': 'tile R8',
        bare: none,
        'rack-close': none,
      },
      'Move set': {
        'phone-forward': '*move run',
        'run-R3': none,
        'low-K2': 'tile low-K2',
        x: 'set run',
        'R8': 'tile R8',
        bare: none,
        'rack-close': none,
      },
    };

    GameState start() => GameState(
      board: [
        setOf('top', 'B1 B2 B3'),
        setOf('run', 'R3 R4 R5 R6 R7'),
        setOf('low', 'K1 K2 K3'),
        setOf('one', 'Y2', type: 'INVALID'),
      ],
      rack: smallGame().rack,
    );

    /// What the screen shows as marked.
    String now(WidgetTester tester) {
      String? open;
      for (final set in tester.widgetList<PhoneSet>(find.byType(PhoneSet))) {
        if (set.open) open = set.tileSet.id;
      }
      final title = tester.widget<Text>(key('phone-title')).data!;
      if (find.byKey(const Key('deck_tray')).evaluate().isNotEmpty &&
          find.textContaining('Change ').evaluate().isNotEmpty) {
        return 'change';
      }
      if (title == 'Move the set') return 'move $open';
      if (title == 'Tap a set to unite') return 'unite $open';
      if (title == 'Tap where to cut') return 'split $open';
      if (title.startsWith('Tap where') ||
          RegExp(r'\d selected').hasMatch(title)) {
        for (final id in [
          for (final set in start().board) ...idsOf(set.tiles),
          ...idsOf(start().rack),
        ]) {
          if (key('tile-$id').evaluate().isNotEmpty && marked(tester, id)) {
            return 'tile $id';
          }
        }
        final name = title.split(' ');
        return 'new ${name[2].toUpperCase()} ${name[3]}';
      }
      return open == null ? 'nothing' : 'set $open';
    }

    for (final (inChallenge, from, taps) in [
      for (final MapEntry(:key, :value) in editing.entries) (false, key, value),
      for (final MapEntry(:key, :value) in solving.entries) (true, key, value),
    ]) {
      testWidgets('with $from marked, ${inChallenge ? 'solving' : 'editing'}', (
        tester,
      ) async {
        Future<void> press(String what) async {
          if (what == bare) {
            final view = table(tester);
            return tapAt(tester, Offset(view.left + 3, view.top + 60));
          }
          final tile = key('tile-$what');
          final named = tile.evaluate().isNotEmpty ? tile : key(what);
          await tester.tapAt(
            tester.getCenter(
              named.evaluate().isNotEmpty ? named : find.byKey(Key(what)),
            ),
          );
          await tester.pumpAndSettle();
        }

        for (final MapEntry(key: what, value: then) in taps.entries) {
          // The menu open and the rack too, on a tall phone.
          final provider = await pump(
            tester,
            start(),
            window: const Size(390, 844),
            challenge: inChallenge ? challengeOf(start()) : null,
          );
          await press('rack-strip');
          if (!inChallenge) {
            await press('deck');
            await press('deck_color_RED');
          }
          for (final step in starts[from]!) {
            // There the first tap marks the tile, and the second one its set.
            if (inChallenge && step == 'run-R5' && from != 'a table tile') {
              await press(step);
            }
            if (inChallenge && from == 'a table tile' && marked(tester, step)) {
              continue;
            }
            await press(step);
          }
          final before = provider.revision;
          for (final step in what.split(', ')) {
            await press(step);
          }
          final changed = provider.revision != before;
          expect(
            '${changed ? '*' : ''}${now(tester)}',
            then,
            reason: '$from, then $what',
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        }
      });
    }
  });

  group('dragging', () {
    const platforms = TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.android,
      TargetPlatform.iOS,
    });

    Future<TestGesture> hold(WidgetTester tester, Offset from) async {
      final gesture = await tester.startGesture(
        from,
        kind: defaultTargetPlatform == TargetPlatform.windows
            ? PointerDeviceKind.mouse
            : PointerDeviceKind.touch,
      );
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
      return gesture;
    }

    testWidgets('a tile between sets, to the table and out of the game', (
      tester,
    ) async {
      final provider = await pump(tester, smallGame());
      var gesture = await hold(tester, tester.getCenter(key('tile-run-R7')));
      await gesture.moveTo(tester.getCenter(key('group')));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tilesOf(provider, 'group'), contains('run-R7'));

      // Above the first set: a new one, in front of it.
      gesture = await hold(tester, tester.getCenter(key('tile-run-R6')));
      final view = table(tester);
      await gesture.moveTo(Offset(6, view.top + 14));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(idsOf(provider.gameState.board.first.tiles), ['run-R6']);

      // What stands at the bottom is a place to remove it meanwhile.
      gesture = await hold(tester, tester.getCenter(key('tile-low-K1')));
      final zone = find.byKey(const Key('phone_remove_zone'));
      expect(zone, findsOneWidget);
      await gesture.moveTo(tester.getCenter(zone));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tilesOf(provider, 'low'), ['low-K2', 'low-K3']);
      expect(find.text('Removed Black 1'), findsOneWidget);
      expect(key('go'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: platforms);

    for (final window in [upright, const Size(844, 340)]) {
      for (final challenge in [false, true]) {
        for (final open in [false, true]) {
          testWidgets('a tile back to the rack: $window, '
              '${challenge ? 'a challenge' : 'editing'}, '
              'rack ${open ? 'open' : 'closed'}', (tester) async {
            final state = smallGame();
            final provider = await pump(
              tester,
              state,
              window: window,
              challenge: challenge ? challengeOf(state) : null,
            );
            Future<void> toRack(String id) async {
              final gesture = await hold(
                tester,
                tester.getCenter(key('tile-$id')),
              );
              await gesture.moveTo(
                tester.getCenter(
                  open ? find.byKey(const Key('rack_tiles')) : key('rack-strip'),
                ),
              );
              await tester.pump();
              await gesture.up();
              await tester.pumpAndSettle();
            }

            // From the rack to the table, by tapping.
            await tap(tester, key('rack-strip'));
            await tapTile(tester, 'R8');
            await tapTile(tester, 'run-R7');
            expect(idsOf(provider.gameState.rack), ['B1', 'J']);
            if (!open) {
              await tap(tester, key('rack-close'));
              expect(key('rack-strip'), findsOneWidget);
            }
            // And back, by dragging.
            await toRack('R8');
            expect(idsOf(provider.gameState.rack), contains('R8'));
            expect(tilesOf(provider, 'run'), hasLength(5));

            // One that started on the table stays there in a challenge.
            await toRack('run-R7');
            expect(
              idsOf(provider.gameState.rack).contains('run-R7'),
              !challenge,
            );
            expect(
              find.text('Tiles that started on the table stay on the table.'),
              challenge ? findsOneWidget : findsNothing,
            );
            expect(tester.takeException(), isNull);
          }, variant: platforms);
        }
      }
    }

    testWidgets('an open set by its label, onto one out of view', (
      tester,
    ) async {
      final provider = await pump(tester, crowded());
      await tapTile(tester, 's0-R1');
      final gesture = await hold(
        tester,
        tester.getCenter(find.byKey(const Key('set_handle'))),
      );
      final view = table(tester);
      await gesture.moveTo(Offset(view.center.dx, view.bottom - 4));
      for (var i = 0; i < 500; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(scroll(tester).pixels, scroll(tester).maxScrollExtent);
      await gesture.moveTo(tester.getCenter(key('s25')));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tilesOf(provider, 's25'), hasLength(7));
      expect(tilesOf(provider, 's0'), isEmpty);
      expect(tester.takeException(), isNull);
    }, variant: platforms);

    for (final (kind, bad) in [('valid', false), ('invalid', true)]) {
      testWidgets('a whole $kind set by its handle, held with a finger', (
        tester,
      ) async {
        final small = smallGame();
        final tiles = bad ? 'R3 K9 Y1' : 'R3 R4 R5';
        final provider = await pump(
          tester,
          GameState(
            board: [
              setOf('moved', tiles, type: bad ? 'INVALID' : 'RUN'),
              ...small.board,
            ],
            rack: small.rack,
          ),
        );
        List<String> order() => [
          for (final set in provider.gameState.board) set.id,
        ];
        final handle = find.byKey(const Key('set_handle'));
        await tapTile(tester, 'moved-R3');
        expect(find.textContaining('Run'), findsNothing);

        // All of the strip above the tiles is the handle, not only its mark.
        final strip = tester.getRect(handle);
        expect(strip.height, greaterThanOrEqualTo(36));
        expect(strip.width, greaterThan(100));

        // To the end of the table, by the strip's far corner.
        var gesture = await hold(tester, strip.topLeft + const Offset(3, 3));
        // Over another set and out again: that one is left alone.
        await gesture.moveTo(tester.getCenter(key('group')));
        await tester.pump();
        final view = table(tester);
        await gesture.moveTo(Offset(view.center.dx, view.bottom - 60));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(order(), ['run', 'group', 'low', 'moved']);
        expect(tilesOf(provider, 'group'), hasLength(3));
        expect(tilesOf(provider, 'moved'), hasLength(3));

        // Onto another set, by the middle of its mark: they are joined.
        await tapTile(tester, 'moved-R3');
        gesture = await hold(tester, tester.getCenter(handle));
        await gesture.moveTo(tester.getCenter(key('group')));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(tilesOf(provider, 'group'), hasLength(6));
        expect(tilesOf(provider, 'moved'), isEmpty);

        // Undo takes it back out, and Move set still moves it.
        await tap(tester, key('undo'));
        expect(tilesOf(provider, 'moved'), hasLength(3));
        await tapTile(tester, 'moved-R3');
        await tap(tester, key('phone-move-set'));
        await tap(tester, key('phone-backward'));
        expect(order(), ['run', 'group', 'moved', 'low']);
        expect(tester.takeException(), isNull);
      }, variant: platforms);
    }

    testWidgets(
      'a new tile out of the sheet, and a rack tile onto a set',
      (tester) async {
        final provider = await pump(tester, smallGame());
        await tap(tester, find.byKey(const Key('deck')));
        var gesture = await hold(
          tester,
          tester.getCenter(find.byKey(const Key('deck_tile_RED_2'))),
        );
        await gesture.moveTo(tester.getCenter(key('run')));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(provider.gameState.board.first.tiles.first.value, 2);
        await tap(tester, find.byKey(const Key('deck_close')));

        await tap(tester, key('rack-strip'));
        gesture = await hold(tester, tester.getCenter(key('tile-R8')));
        await gesture.moveTo(tester.getCenter(key('run')));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(tilesOf(provider, 'run').last, 'R8');
      },
      variant: platforms,
    );
  });

  group('the rest of the screen', () {
    testWidgets('the menu holds First meld and help', (tester) async {
      final provider = await pump(tester, smallGame());
      final before = provider.firstMeld;
      await tap(tester, key('phone-menu'));
      await tap(tester, key('first-meld'));
      expect(provider.firstMeld, !before);

      await tap(tester, key('phone-menu'));
      await tap(tester, key('how-to'));
      expect(find.text('Arranging the table'), findsOneWidget);
      final help = tester
          .widget<Text>(find.textContaining('Tap a set, then a tile of it'))
          .data!;
      expect(help.split('\n'), hasLength(4));
      expect(help, contains('to change or remove'));
      await tap(tester, find.text('Got it'));

      await tap(tester, key('phone-menu'));
      expect(find.text('End game'), findsNothing);
    });

    testWidgets('a hint shows until a set is tapped for the first time',
        (tester) async {
      HintStore.reset();
      await pump(tester, smallGame());
      expect(key('phone-hint'), findsOneWidget);

      // It is not in the way of what lies under it.
      await tester.tapAt(tester.getCenter(find.byType(PhoneSet).first));
      await tester.pumpAndSettle();
      expect(key('phone-hint'), findsNothing);

      // Not again, on this screen or the next.
      await tap(tester, key('phone-cancel'));
      expect(key('phone-hint'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await pump(tester, smallGame());
      expect(key('phone-hint'), findsNothing);
    });

    GameState unsure() => GameState(
      board: [
        TileSet(
          id: 'run',
          type: 'RUN',
          tiles: [
            tile('R3'),
            tile('R4', confidence: 0.4),
            tile('R5', confidence: 0.4),
          ],
        ),
      ],
      rack: [tile('B1', confidence: 0.4), tile('K9')],
    );

    testWidgets('a tap on an uncertain tile asks about it, and Yes settles it',
        (tester) async {
      final provider = await pump(tester, unsure(), vision: true);
      await tapTile(tester, 'R4');
      expect(find.text('Is this Red 4?'), findsOneWidget);
      expect(find.byKey(const Key('deck_tray')), findsNothing);
      await tap(tester, find.byKey(const Key('tile_yes')));
      expect(find.byKey(const Key('deck_tray')), findsNothing);
      expect(provider.gameState.board.single.tiles[1].value, 4);
      expect(provider.uncertainTiles.map((e) => e.$1.id), ['R5', 'B1']);

      // It is a tile like any other from then on: a tap opens its set.
      await tapTile(tester, 'R4');
      expect(find.byKey(const Key('deck_tray')), findsNothing);
      expect(key('phone-split'), findsOneWidget);
    });

    testWidgets('No opens the sheet, to pick the right tile', (tester) async {
      final provider = await pump(tester, unsure(), vision: true);
      await tap(tester, key('rack-strip'));
      await tapTile(tester, 'B1');
      expect(find.text('Is this Blue 1?'), findsOneWidget);
      await tap(tester, find.byKey(const Key('tile_no')));
      await tap(tester, find.byKey(const Key('deck_tile_BLUE_2')));
      expect(provider.gameState.rack.first.value, 2);
      expect(provider.uncertainTiles, hasLength(2));
    });

    testWidgets('a tile that is not there is removed, with an Undo',
        (tester) async {
      final provider = await pump(tester, unsure(), vision: true);
      await tapTile(tester, 'R5');
      await tap(tester, find.byKey(const Key('tile_no')));
      await tap(tester, key('tile-remove'));
      expect(tilesOf(provider, 'run'), ['R3', 'R4']);
      await tap(tester, key('undo'));
      expect(tilesOf(provider, 'run'), ['R3', 'R4', 'R5']);
    });

    testWidgets('a tap beside the question answers nothing', (tester) async {
      final provider = await pump(tester, unsure(), vision: true);
      await tapTile(tester, 'R4');
      expect(find.text('Is this Red 4?'), findsOneWidget);
      await tester.tapAt(const Offset(10, 300));
      await tester.pumpAndSettle();
      expect(find.text('Is this Red 4?'), findsNothing);
      expect(provider.uncertainTiles, hasLength(3));
      expect(find.byKey(const Key('deck_tray')), findsNothing);
    });

    testWidgets('uncertain tiles do not keep the table from being solved',
        (tester) async {
      final provider = await pump(tester, unsure(), vision: true);
      expect(provider.uncertainTiles, hasLength(3));
      await tap(tester, key('go'));
      expect(key('problems-dialog'), findsNothing);
    });

    final note = find.byKey(const Key('tile_note'));

    GameState threeRedFives() => GameState(
      board: smallGame().board,
      rack: [
        for (final prefix in ['a', 'b']) tile('R5', prefix: prefix),
      ],
    );

    testWidgets('a tile there are too many of says so only when tapped',
        (tester) async {
      await pump(tester, threeRedFives());
      final marked = tester
          .widgetList<TileView>(find.byType(TileView))
          .where((view) => view.conflict);
      // On the table, and in the closed rack.
      expect(marked, hasLength(3));
      expect(find.textContaining('Too many'), findsNothing);

      await tap(tester, key('rack-strip'));
      await tapTile(tester, 'aR5');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('Too many of this tile'), findsOneWidget);
      // The tile is held as always, to be changed or removed.
      expect(key('phone-change'), findsOneWidget);
      await tap(tester, key('phone-change'));
      expect(note, findsNothing);
      expect(find.byKey(const Key('deck_tray')), findsOneWidget);
    });

    testWidgets('Solve points at a tile there are too many of', (tester) async {
      await pump(tester, threeRedFives());
      await tap(tester, key('go'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(key('problems-dialog'), findsNothing);
      expect(note, findsOneWidget);
      expect(
        tester
            .widgetList<TileView>(find.byType(TileView))
            .where((view) => view.selected && view.conflict),
        hasLength(1),
      );
      // And again, though it is the same tile.
      await tester.tapAt(const Offset(10, 300));
      await tester.pumpAndSettle();
      expect(note, findsNothing);
      await tap(tester, key('go'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(note, findsOneWidget);
    });

    testWidgets('an unfinished table says why it cannot be solved', (
      tester,
    ) async {
      await pump(
        tester,
        GameState(
          board: [setOf('two', 'R3 R4', type: 'INVALID')],
          rack: [tile('B1')],
        ),
      );
      await tap(tester, key('go'));
      expect(key('problems-dialog'), findsOneWidget);
    });

    testWidgets('an empty game says how to start', (tester) async {
      await pump(tester, GameState(board: const [], rack: const []));
      expect(key('empty-table'), findsOneWidget);
      await tap(tester, find.byKey(const Key('deck')));
      await tap(tester, find.byKey(const Key('deck_tile_RED_3')));
      await tap(tester, place);
      expect(key('empty-table'), findsNothing);
    });

    testWidgets('a turn of the phone keeps the open set', (tester) async {
      await pump(tester, smallGame());
      await tapTile(tester, 'run-R3');
      tester.view.physicalSize = const Size(844, 340);
      await tester.pumpAndSettle();
      expect(key('phone-move-set'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('a challenge', () {
    for (final window in phones) {
      Future<GameProvider> solve(WidgetTester tester, GameState state) =>
          pump(tester, state, window: window, challenge: challengeOf(state));

      testWidgets('one tap marks a tile, the next one moves it: $window', (
        tester,
      ) async {
        final provider = await solve(tester, smallGame());
        final before = provider.revision;
        await tapTile(tester, 'group-K9');
        expect(marked(tester, 'group-K9'), isTrue);
        expect(marked(tester, 'group-B9'), isFalse);
        expect(find.text('Tap where Black 9 goes'), findsOneWidget);
        // The bar has nothing for it, so it stays as it is.
        expect(find.text('Submit'), findsOneWidget);
        for (final gone in [
          'phone-change',
          'phone-remove',
          'phone-new-set',
          'phone-to-rack',
          'phone-add',
        ]) {
          expect(key(gone), findsNothing);
        }
        expect(find.byKey(const Key('set_handle')), findsNothing);
        // Its own set is no place for it. All others look alike, though it
        // would make none of them valid.
        for (final set in tester.widgetList<PhoneSet>(find.byType(PhoneSet))) {
          expect(set.target, set.tileSet.id != 'group');
        }

        // A miss costs one more tap.
        await tapTile(tester, 'group-Y9');
        expect(marked(tester, 'group-Y9'), isTrue);
        expect(marked(tester, 'group-K9'), isFalse);
        expect(provider.revision, before);

        await tapTile(tester, 'low-K3');
        expect(tilesOf(provider, 'low'), hasLength(4));
        expect(tilesOf(provider, 'low'), contains('group-Y9'));
        expect(tilesOf(provider, 'group'), hasLength(2));
        // Nothing is marked any more, and it shows where the tile lies.
        expect(marked(tester, 'group-Y9'), isFalse);
        expect(landed(tester, 'group-Y9'), isTrue);
        expect(place, findsNothing);
        expect(whole(tester, 'low'), isTrue);

        // One Undo brings it back; the next tap changes nothing.
        await tap(tester, key('undo'));
        expect(tilesOf(provider, 'low'), ['low-K1', 'low-K2', 'low-K3']);
        expect(tilesOf(provider, 'group'), contains('group-Y9'));
        final after = provider.revision;
        await tapTile(tester, 'low-K1');
        expect(landed(tester, 'group-Y9'), isFalse);
        expect(marked(tester, 'low-K1'), isTrue);
        expect(provider.revision, after);
        expect(tester.takeException(), isNull);
      });

      testWidgets('a second tap on the tile marks its set: $window', (
        tester,
      ) async {
        final provider = await solve(tester, smallGame());
        await tapTile(tester, 'run-R7');
        await tapTile(tester, 'run-R7');
        expect(marked(tester, 'run-R7'), isFalse);
        expect(find.byKey(const Key('set_handle')), findsOneWidget);
        expect(key('phone-remove'), findsNothing);
        expect(key('phone-add'), findsNothing);
        await tap(tester, key('phone-split'));
        await tap(tester, key('cut-3'));
        expect(tilesOf(provider, 'run'), hasLength(3));
        expect(provider.gameState.board, hasLength(4));

        await tapTile(tester, 'low-K2');
        await tapTile(tester, 'low-K2');
        await tap(tester, key('phone-unite'));
        await tapTile(tester, 'group-K9');
        expect(tilesOf(provider, 'group'), hasLength(6));
        expect(tester.takeException(), isNull);
      });

      testWidgets('the empty place starts a set: $window', (tester) async {
        final provider = await solve(tester, smallGame());
        Map<String, Rect> sets() => {
          for (final id in ['group', 'low']) id: tester.getRect(key(id)),
        };
        final before = sets();
        await tapTile(tester, 'run-R5');
        final rect = tester.getRect(place);
        final view = table(tester);
        expect(rect.width, greaterThan(view.width * 0.75));
        expect(rect.height, greaterThanOrEqualTo(40));
        expect(view.expandToInclude(rect), view);
        // Nothing moves, and the tile is not under it.
        expect(sets(), before);
        expect(tester.getRect(key('run')).overlaps(rect), isFalse);

        await tap(tester, place);
        expect(provider.gameState.board, hasLength(4));
        expect(idsOf(provider.gameState.board.last.tiles), ['run-R5']);
        expect(tilesOf(provider, 'run'), hasLength(4));
        expect(landed(tester, 'run-R5'), isTrue);
        expect(whole(tester, provider.gameState.board.last.id), isTrue);
        expect(place, findsNothing);

        // A tile that lies alone has nothing to gain from it.
        await tapTile(tester, 'run-R5');
        expect(marked(tester, 'run-R5'), isTrue);
        expect(place, findsNothing);
        await tapTile(tester, 'run-R5');
        await tap(tester, key('undo'));
        expect(provider.gameState.board, hasLength(3));
        expect(tester.takeException(), isNull);
      });

      testWidgets('from one end of a full table to the other: $window', (
        tester,
      ) async {
        final provider = await solve(tester, crowded());
        await tapTile(tester, 's0-B1');
        scroll(tester).jumpTo(scroll(tester).maxScrollExtent);
        await tester.pump();
        expect(
          tester.getRect(key('s25')).bottom,
          lessThanOrEqualTo(tester.getRect(place).top),
        );
        await tapTile(tester, 's25-Y4');
        expect(tilesOf(provider, 's25'), hasLength(5));
        expect(whole(tester, 's25'), isTrue);
        // And back: the set is brought to him.
        await tapTile(tester, 's0-B1');
        scroll(tester).jumpTo(0);
        await tester.pump();
        await tapTile(tester, 's0-R1');
        expect(tilesOf(provider, 's0'), hasLength(3));
        expect(whole(tester, 's0'), isTrue);
        expect(tester.takeException(), isNull);
      });

      // Wherever the first tap is, and however the table scrolls after it, the
      // second tap of a double one moves nothing.
      testWidgets('a double tap moves nothing: $window', (tester) async {
        final provider = await solve(tester, crowded());
        final before = provider.revision;
        for (var down = 1; down < 12; down++) {
          final view = table(tester);
          final at = Offset(
            view.width * (0.25 + down % 3 / 4),
            view.top + view.height * down / 12,
          );
          await tester.tapAt(at);
          await tester.pump(const Duration(milliseconds: 90));
          await tester.tapAt(at);
          await tester.pumpAndSettle();
          expect(provider.revision, before, reason: '$at');
          await tapAt(tester, bare(tester));
          expect(find.text('Submit'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      });
    }

    for (final window in [upright, const Size(844, 340)]) {
      testWidgets('its tiles move, and are not changed or removed: $window', (
        tester,
      ) async {
        final state = smallGame();
        await pump(
          tester,
          state,
          window: window,
          challenge: challengeOf(state),
        );
        expect(find.text('Submit'), findsOneWidget);
        expect(find.byKey(const Key('deck')), findsNothing);
        expect(find.text('Placed: 0'), findsOneWidget);

        await tap(tester, key('rack-strip'));
        expect(find.byKey(const Key('rack_clear')), findsNothing);
        await tapTile(tester, 'R8');
        expect(key('phone-change'), findsNothing);
        expect(key('phone-remove'), findsNothing);
        await tapTile(tester, 'run-R7');
        expect(find.text('Placed: 1'), findsOneWidget);

        await tap(tester, key('phone-menu'));
        await tap(tester, key('reset-challenge'));
        expect(find.text('Placed: 0'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}

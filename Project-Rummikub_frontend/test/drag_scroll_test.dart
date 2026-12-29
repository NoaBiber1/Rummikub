import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';
import 'package:rummikub_assistant/widgets/drag_scroll.dart';

/// A wide window too short for a full table, and a narrow one: on both, the
/// sets below do not fit above the rack even at the board's smallest scale. A
/// phone has a layout of its own (phone_correction_test.dart).
const laptop = Size(1150, 500);
const narrow = Size(620, 600);

/// [count] sets of three tiles, s0 at the top of the table.
List<TileSet> manySets(int count) {
  const colors = ['RED', 'BLUE', 'YELLOW', 'BLACK'];
  return [
    for (var i = 0; i < count; i++)
      TileSet(
        id: 's$i',
        type: 'INVALID',
        tiles: [
          for (var j = 0; j < 3; j++)
            Tile(
              id: 's$i-$j',
              color: colors[((3 * i + j) ~/ 13) % 4],
              value: (3 * i + j) % 13 + 1,
            ),
        ],
      ),
  ];
}

Future<GameProvider> pumpBoard(WidgetTester tester, Size window) async {
  tester.view.physicalSize = window;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final provider = GameProvider()
    ..updateGameState(
      GameState(
        board: manySets(window == narrow ? 28 : 34),
        rack: [Tile(id: 'joker', color: 'JOKER', value: 0)],
      ),
    );
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: provider,
      child: const MaterialApp(home: CorrectionScreen()),
    ),
  );
  await tester.pump();
  return provider;
}

ScrollPosition scroll(WidgetTester tester) => tester
    .widget<DragScroll>(find.byType(DragScroll))
    .controller
    .positions
    .single;

/// The table between the header and the rack.
Rect table(WidgetTester tester) => tester.getRect(find.byType(DragScroll));

Rect rack(WidgetTester tester) =>
    tester.getRect(find.byKey(const Key('rack_tiles')));

Finder handleOf(String id) => find.descendant(
      of: find.byKey(ValueKey(id)),
      matching: find.byKey(const Key('set_handle')),
    );

/// Picks [from] up and carries it to [to]; the caller lets go.
Future<TestGesture> hold(WidgetTester tester, Finder from, Offset to) async {
  final gesture = await tester.startGesture(
    tester.getCenter(from),
    kind: defaultTargetPlatform == TargetPlatform.windows
        ? PointerDeviceKind.mouse
        : PointerDeviceKind.touch,
  );
  await tester.pump(const Duration(milliseconds: 600));
  await gesture.moveBy(const Offset(0, 20));
  await tester.pump();
  await gesture.moveTo(to);
  await tester.pump();
  return gesture;
}

/// Lets [duration] pass, frame by frame.
Future<void> wait(WidgetTester tester, Duration duration) async {
  const frame = Duration(milliseconds: 16);
  for (var t = Duration.zero; t < duration; t += frame) {
    await tester.pump(frame);
  }
}

List<String> tilesOf(GameProvider provider, String setId) => [
      for (final set in provider.gameState.board)
        if (set.id == setId)
          for (final tile in set.tiles) tile.id,
    ];

void main() {
  const platforms = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.android,
  });

  for (final (name, window) in [('laptop', laptop), ('narrow', narrow)]) {
    testWidgets(
      '$name: a set is carried to one out of view, and back up',
      (tester) async {
        final provider = await pumpBoard(tester, window);
        final last = provider.gameState.board.last.id;
        final view = table(tester);
        expect(scroll(tester).maxScrollExtent, greaterThan(100));
        expect(
          tester.getRect(find.byKey(ValueKey(last))).top,
          greaterThan(view.bottom),
        );

        // Down, onto the last set.
        final down = await hold(
          tester,
          handleOf('s0'),
          Offset(view.center.dx, view.bottom - 4),
        );
        await wait(tester, const Duration(seconds: 8));
        expect(scroll(tester).pixels, scroll(tester).maxScrollExtent);
        await down.moveTo(
          tester.getCenter(
            find.text('${provider.gameState.board.last.tiles[1].value}').last,
          ),
        );
        await tester.pump();
        await down.up();
        await tester.pumpAndSettle();
        expect(tilesOf(provider, last), containsAll(['s0-0', 's0-1', 's0-2']));
        expect(tilesOf(provider, last), hasLength(6));
        expect(tilesOf(provider, 's0'), isEmpty);

        // Up again, onto the first set there.
        scroll(tester).jumpTo(scroll(tester).maxScrollExtent);
        await tester.pump();
        final up = await hold(
          tester,
          handleOf(last),
          Offset(view.center.dx, view.top + 4),
        );
        await wait(tester, const Duration(seconds: 8));
        expect(scroll(tester).pixels, 0);
        await up.moveTo(tester.getCenter(find.byKey(const ValueKey('s1'))));
        await tester.pump();
        await up.up();
        await tester.pumpAndSettle();
        expect(tilesOf(provider, 's1'), hasLength(9));
        expect(tester.takeException(), isNull);
      },
      variant: platforms,
    );
  }

  testWidgets('let go without moving, a set joins what lies there now', (
    tester,
  ) async {
    final provider = await pumpBoard(tester, laptop);
    final view = table(tester);
    final hidden = [
      for (final set in provider.gameState.board)
        if (tester.getRect(find.byKey(ValueKey(set.id))).top > view.bottom)
          set.id,
    ];
    expect(hidden, isNotEmpty);
    // In the column of one of them, at the table's bottom edge.
    final x = tester.getCenter(find.byKey(ValueKey(hidden.last))).dx;
    final at = Offset(x, view.bottom - 12);
    final gesture = await hold(tester, handleOf('s0'), at);

    // Until a set that was out of view lies under the pointer.
    String? under;
    for (var i = 0; i < 300 && under == null; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      for (final id in hidden) {
        final rect = tester.getRect(find.byKey(ValueKey(id)));
        if (rect.deflate(8).contains(at)) under = id;
      }
    }
    expect(under, isNotNull);
    await gesture.up();
    await tester.pumpAndSettle();

    expect(tilesOf(provider, under!), hasLength(6));
    expect(tilesOf(provider, under), contains('s0-0'));
  }, variant: platforms);

  testWidgets('a whole set of 106 tiles, in threes, needs no scrolling', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1534, 712);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Groups: the test font makes "Not a valid set" wider than three tiles.
    const colors = ['RED', 'BLUE', 'BLACK', 'YELLOW'];
    final board = [
      for (var i = 0; i < 35; i++)
        TileSet(
          id: 's$i',
          type: 'GROUP',
          tiles: [
            for (final color in colors.take(i == 34 ? 4 : 3))
              Tile(id: 's$i-$color', color: color, value: i % 13 + 1),
          ],
        ),
    ];
    expect(board.fold(0, (sum, set) => sum + set.tiles.length), 106);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: GameProvider()
          ..updateGameState(GameState(board: board, rack: const [])),
        child: const MaterialApp(home: CorrectionScreen()),
      ),
    );
    await tester.pump();
    expect(scroll(tester).maxScrollExtent, 0);
  });

  testWidgets('joining two sets leaves every other set where it lay', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1534, 712);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final provider = GameProvider()
      ..updateGameState(GameState(board: manySets(9), rack: const []));
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(home: CorrectionScreen()),
      ),
    );
    await tester.pump();
    Rect rectOf(String id) => tester.getRect(find.byKey(ValueKey(id)));
    final before = {
      for (var i = 0; i < 9; i++) 's$i': rectOf('s$i').topLeft,
    };

    final gesture = await hold(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('s0')),
        matching: find.byKey(const Key('set_handle')),
      ),
      rectOf('s8').center,
    );
    await gesture.up();
    await tester.pumpAndSettle();

    expect(provider.gameState.board, hasLength(8));
    expect(rectOf('s8').width, greaterThan(rectOf('s7').width));
    for (var i = 1; i < 8; i++) {
      expect(rectOf('s$i').topLeft, before['s$i'], reason: 's$i');
    }
  });

  testWidgets('scrolling stops when the set is let go or carried away', (
    tester,
  ) async {
    await pumpBoard(tester, laptop);
    final view = table(tester);
    final gesture = await hold(
      tester,
      handleOf('s0'),
      Offset(view.center.dx, view.bottom - 4),
    );
    await wait(tester, const Duration(milliseconds: 500));
    final moved = scroll(tester).pixels;
    expect(moved, greaterThan(0));

    await gesture.moveTo(view.center);
    await wait(tester, const Duration(milliseconds: 500));
    expect(scroll(tester).pixels, moved);

    await gesture.moveTo(Offset(view.center.dx, view.bottom - 4));
    await wait(tester, const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pump();
    final end = scroll(tester).pixels;
    await wait(tester, const Duration(milliseconds: 500));
    expect(scroll(tester).pixels, end);
  });

  testWidgets('the table scrolls beside the rack, not over it', (tester) async {
    final provider = await pumpBoard(tester, laptop);
    final gesture = await hold(tester, handleOf('s0'), rack(tester).center);
    await wait(tester, const Duration(seconds: 1));
    expect(scroll(tester).pixels, 0);

    await gesture.moveTo(rack(tester).centerLeft - const Offset(50, 0));
    await wait(tester, const Duration(seconds: 1));
    expect(scroll(tester).pixels, greaterThan(100));

    // The rack still takes the set.
    await gesture.moveTo(rack(tester).center);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(provider.gameState.rack.map((t) => t.id), [
      'joker',
      's0-0',
      's0-1',
      's0-2',
    ]);
  });

  testWidgets('a tile crossing the edge on its way scrolls nothing', (
    tester,
  ) async {
    final provider = await pumpBoard(tester, laptop);
    final view = table(tester);
    final joker = find.descendant(
      of: find.byKey(const Key('rack_tiles')),
      matching: find.byKey(const ValueKey('tile-joker')),
    );
    final gesture = await hold(
      tester,
      joker,
      Offset(view.center.dx, view.bottom - 4),
    );
    await wait(tester, const Duration(milliseconds: 100));
    await gesture.moveTo(tester.getCenter(find.byKey(const ValueKey('s1'))));
    await tester.pump();
    expect(scroll(tester).pixels, 0);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tilesOf(provider, 's1'), contains('joker'));
  });

  testWidgets('a tile from the rack scrolls the table too', (tester) async {
    await pumpBoard(tester, laptop);
    final view = table(tester);
    final gesture = await hold(
      tester,
      find.byKey(const ValueKey('tile-joker')),
      Offset(view.center.dx, view.bottom - 4),
    );
    await wait(tester, const Duration(milliseconds: 800));
    expect(scroll(tester).pixels, greaterThan(50));
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a tile held on the shelf scrolls nothing yet', (tester) async {
    await pumpBoard(tester, laptop);
    scroll(tester).jumpTo(100);
    await tester.pump();

    await tester.tap(find.byKey(const Key('deck')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('deck_color_BLUE')));
    await tester.pump();
    final tile = find.byKey(const Key('deck_tile_BLUE_7'));
    final gesture = await hold(
      tester,
      tile,
      tester.getCenter(tile) + const Offset(9, 0),
    );
    await wait(tester, const Duration(seconds: 1));
    expect(scroll(tester).pixels, 100);
    await gesture.up();
    await tester.pumpAndSettle();
  });
}

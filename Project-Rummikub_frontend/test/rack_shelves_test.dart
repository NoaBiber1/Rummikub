import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/models/tile_sorting.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';
import 'package:rummikub_assistant/services/vision_parser.dart';
import 'package:rummikub_assistant/widgets/rack_widget.dart';
import 'package:rummikub_assistant/widgets/rummikub_tiles.dart';

TileDetection det(double x, double y, String color, int value) => TileDetection(
      x: x,
      y: y,
      width: 20,
      height: 30,
      confidence: 0.9,
      color: color,
      value: value,
    );

String label(Tile t) => '${t.color}${t.value}';

Tile tile(String id, String color, int value, [int? row]) =>
    Tile(id: id, color: color, value: value, rackRow: row);

void main() {
  group('rack photo -> shelves', () {
    test('two photo rows become the two shelves, left to right', () {
      final rack = VisionParser.rackTilesFromDetections([
        det(80, 20, 'YELLOW', 13),
        det(20, 20, 'JOKER', 0),
        det(50, 80, 'RED', 5),
        det(10, 80, 'BLUE', 2),
      ]);

      expect(rack.map(label), ['JOKER0', 'YELLOW13', 'BLUE2', 'RED5']);
      expect(rack.map((t) => t.rackRow), [0, 0, 1, 1]);
    });

    test('a single photo row sits on the top shelf', () {
      final rack = VisionParser.rackTilesFromDetections([
        det(20, 50, 'RED', 1),
        det(50, 50, 'RED', 2),
      ]);

      expect(rack.map((t) => t.rackRow), [0, 0]);
    });

    /// Two rows of [perRow] tiles, 60 px apart along the shelf, 100 px between
    /// shelves, turned by [degrees]. Tile `value` is its index (shelf-major).
    List<TileDetection> rackGrid(int perRow, double degrees) {
      final a = degrees * math.pi / 180;
      return [
        for (var row = 0; row < 2; row++)
          for (var i = 0; i < perRow; i++)
            TileDetection(
              x: 500 + (i * 60) * math.cos(a) - (row * 100) * math.sin(a),
              y: 500 + (i * 60) * math.sin(a) + (row * 100) * math.cos(a),
              width: 50,
              height: 80,
              confidence: 0.9,
              color: 'RED',
              value: row * perRow + i,
            ),
      ];
    }

    test('a tilted rack whose shelves overlap in y still splits in two', () {
      final boxes = rackGrid(14, 10);
      final topY = boxes.take(14).map((d) => d.y);
      final bottomY = boxes.skip(14).map((d) => d.y);
      // The case a plain "group by y" gets wrong.
      expect(topY.reduce(math.max), greaterThan(bottomY.reduce(math.min)));

      final rack = VisionParser.rackTilesFromDetections(boxes);

      expect(rack.where((t) => t.rackRow == 0).map((t) => t.value),
          [for (var i = 0; i < 14; i++) i]);
      expect(rack.where((t) => t.rackRow == 1).map((t) => t.value),
          [for (var i = 14; i < 28; i++) i]);
    });

    test('a tilt the other way splits just the same', () {
      final rack = VisionParser.rackTilesFromDetections(rackGrid(10, -8));

      expect(rack.where((t) => t.rackRow == 0), hasLength(10));
      expect(rack.where((t) => t.rackRow == 1).map((t) => t.value).first, 10);
    });

    test('stray boxes off the rack do not swallow a shelf', () {
      final boxes = [
        ...rackGrid(8, 0),
        for (var i = 0; i < 3; i++)
          TileDetection(
            x: 100.0 + i * 70,
            y: 100,
            width: 50,
            height: 80,
            confidence: 0.9,
            color: 'BLUE',
            value: 99,
          ),
      ];

      final rack = VisionParser.rackTilesFromDetections(boxes);

      // The strays join the nearest shelf (the top one); the shelves stay two.
      expect(rack.where((t) => t.rackRow == 1).map((t) => t.value),
          [for (var i = 8; i < 16; i++) i]);
      expect(rack.where((t) => t.rackRow == 0), hasLength(11));
    });

    test('tiles on a shelf are ordered along the shelf, not by raw x', () {
      final rack = VisionParser.rackTilesFromDetections(rackGrid(10, -8));

      expect(rack.where((t) => t.rackRow == 0).map((t) => t.value),
          [for (var i = 0; i < 10; i++) i]);
    });

    group('real rack photos (labeled boxes)', () {
      final photos = (jsonDecode(
        File('test/fixtures/rack_photo_layouts.json').readAsStringSync(),
      ) as List)
          .cast<Map<String, dynamic>>();

      /// Shelf sizes and mean photo y of each shelf for [photo].
      ({List<int> sizes, List<double> meanY}) layout(
          Map<String, dynamic> photo) {
        final boxes = [
          for (final b in (photo['boxes'] as List).cast<List>())
            TileDetection(
              x: (b[0] as num).toDouble(),
              y: (b[1] as num).toDouble(),
              width: (b[2] as num).toDouble(),
              height: (b[3] as num).toDouble(),
              confidence: 0.9,
              color: 'RED',
              value: 0,
            ),
        ];
        // Value = box index, so tiles map back to their box.
        final rack = VisionParser.rackTilesFromDetections([
          for (var i = 0; i < boxes.length; i++)
            TileDetection(
              x: boxes[i].x,
              y: boxes[i].y,
              width: boxes[i].width,
              height: boxes[i].height,
              confidence: 0.9,
              color: 'RED',
              value: i,
            ),
        ]);
        final sizes = <int>[0, 0];
        final sumY = <double>[0, 0];
        for (final tile in rack) {
          sizes[tile.rackRow!]++;
          sumY[tile.rackRow!] += boxes[tile.value].y;
        }
        return (
          sizes: sizes,
          meanY: [sumY[0] / sizes[0], sumY[1] / sizes[1]],
        );
      }

      Map<String, dynamic> photo(String name) =>
          photos.firstWhere((p) => p['photo'] == name);

      test('level rack: 9 + 9', () {
        expect(layout(photo('IMG_4410')).sizes, [9, 9]);
      });

      test('portrait photo with the rack tilted, rows overlap in y: 10 + 9',
          () {
        expect(layout(photo('IMG_4432')).sizes, [10, 9]);
      });

      test('handheld tilted racks (the old rule read one row)', () {
        for (final name in ['IMG_4421', 'IMG_4420']) {
          final result = layout(photo(name));
          expect(result.sizes.every((n) => n >= 9), isTrue, reason: name);
          expect(result.meanY[0], lessThan(result.meanY[1]), reason: name);
        }
      });

      test('background strays do not merge the two real shelves', () {
        final result = layout(photo('IMG_4418'));

        // 12 + 12 on the rack, 3 strays attached to the top shelf.
        expect(result.sizes, [15, 12]);
        expect(result.meanY[0], lessThan(result.meanY[1]));
      });
    });
  });

  group('Tile.rackRow', () {
    test('is layout only: not serialized, not part of equality', () {
      final on = tile('a', 'RED', 1, 1);
      final off = tile('a', 'RED', 1);

      expect(on.toJson(), off.toJson());
      expect(on.toJson().containsKey('rackRow'), isFalse);
      expect(on, off);
      expect(on.copyWith(value: 2).rackRow, 1);
    });
  });

  group('withRackRows', () {
    test('keeps the shelves tiles have and fills the top shelf first', () {
      final placed = withRackRows([
        tile('a', 'RED', 1, 1),
        tile('b', 'RED', 2),
        tile('c', 'RED', 3, 0),
        tile('d', 'RED', 4),
      ]);

      expect(placed.map((t) => t.rackRow), [1, 0, 0, 0]);
    });

    test('spills onto the bottom shelf once the top one is full', () {
      final placed = withRackRows([
        for (var i = 0; i < kRackRowCapacity + 2; i++) tile('t$i', 'RED', 1),
      ]);

      expect(placed.where((t) => t.rackRow == 0), hasLength(kRackRowCapacity));
      expect(placed.where((t) => t.rackRow == 1), hasLength(2));
      expect(placed.last.rackRow, 1);
    });

    test('past two full shelves the shorter one takes the next tile', () {
      List<int> shelves(List<Tile> rack) => [
            for (final row in [0, 1])
              withRackRows(rack).where((t) => t.rackRow == row).length,
          ];
      List<Tile> loose(int n) =>
          [for (var i = 0; i < n; i++) tile('n$i', 'RED', 1)];
      expect(shelves(loose(28)), [14, 14]);
      expect(shelves(loose(44)), [22, 22]);
      // 14 above and 30 below, as racks used to fill: evened out again.
      expect(
        shelves([
          for (var i = 0; i < 14; i++) tile('a$i', 'RED', 1, 0),
          for (var i = 0; i < 30; i++) tile('b$i', 'RED', 1, 1),
          ...loose(10),
        ]),
        [24, 30],
      );
    });

    test('takes the shelf a tile had before from `previous`', () {
      final placed = withRackRows(
        [tile('a', 'RED', 1), tile('b', 'RED', 2)],
        previous: {'b': 1},
      );

      expect(placed.map((t) => t.rackRow), [0, 1]);
    });

    test('splitRackRows keeps rack order within each shelf', () {
      final shelves = splitRackRows([
        tile('a', 'RED', 1, 1),
        tile('b', 'RED', 2, 0),
        tile('c', 'RED', 3, 1),
        tile('d', 'RED', 4, 0),
      ]);

      expect(shelves[0].map((t) => t.id), ['b', 'd']);
      expect(shelves[1].map((t) => t.id), ['a', 'c']);
    });
  });

  group('GameProvider keeps the layout', () {
    GameProvider fromPhoto() => GameProvider()
      ..updateGameState(
        GameState(
          board: const [],
          rack: [
            tile('a', 'RED', 1, 0),
            tile('b', 'RED', 2, 0),
            tile('c', 'BLUE', 3, 1),
            tile('d', 'BLUE', 4, 1),
          ],
        ),
        fromVision: true,
      );

    List<int?> rows(GameProvider p) =>
        [for (final t in p.gameState.rack) t.rackRow];

    test('a solved rack (same ids, no rows) keeps its shelves', () {
      final provider = fromPhoto();

      provider.updateGameState(
        GameState(
          board: const [],
          // As /solve returns it: ids only, no layout.
          rack: [
            Tile(id: 'c', color: 'BLUE', value: 3),
            Tile(id: 'a', color: 'RED', value: 1)
          ],
        ),
      );

      expect(provider.gameState.rack.map((t) => t.id), ['c', 'a']);
      expect(rows(provider), [1, 0]);
    });

    test('a new tile joins the top shelf; edits and deletes keep the rest', () {
      final provider = fromPhoto();

      provider.addTileToRack(Tile(color: 'BLACK', value: 9));
      expect(rows(provider), [0, 0, 1, 1, 0]);

      provider.replaceTile(
        provider.gameState.rack[2],
        provider.gameState.rack[2].copyWith(value: 8),
      );
      provider.deleteTile(provider.gameState.rack.first);
      expect(provider.gameState.rack.map((t) => t.id).take(3), ['b', 'c', 'd']);
      expect(rows(provider), [0, 1, 1, 0]);
    });

    test('Sort orders by color, then by value, across the two shelves', () {
      final provider = GameProvider()
        ..updateGameState(GameState(board: const [], rack: [
          tile('j', 'JOKER', 0, 0),
          tile('r5', 'RED', 5, 0),
          tile('b3', 'BLUE', 3, 1),
          tile('r1', 'RED', 1, 1),
          tile('b5', 'BLUE', 5, 0),
          tile('k5', 'BLACK', 5, 1),
        ]));

      provider.sortRack(byValue: false);
      expect(provider.gameState.rack.map(label),
          ['BLACK5', 'BLUE3', 'BLUE5', 'RED1', 'RED5', 'JOKER0']);
      // The break between Blue and Red is the one nearest the middle.
      expect(rows(provider), [0, 0, 0, 1, 1, 1]);

      provider.sortRack(byValue: true);
      expect(provider.gameState.rack.map(label),
          ['RED1', 'BLUE3', 'BLACK5', 'BLUE5', 'RED5', 'JOKER0']);
      expect(rows(provider), [0, 0, 1, 1, 1, 1]);
    });

    test('a full sorted rack never overfills a shelf', () {
      final sorted = [
        for (var v = 1; v <= 13; v++) tile('r$v', 'RED', v),
        for (var v = 1; v <= 13; v++) tile('b$v', 'BLUE', v),
      ];
      // One color per shelf would put 13 on each; the cut stays within 14.
      final cut = rackShelfCut(sortTiles(sorted), byValue: false);
      expect(cut, 13);
      // 26 reds and 2 blues: the only break between colors would put 26 on
      // the top shelf, so the rack is split down the middle instead.
      final reds = [
        for (var v = 1; v <= 13; v++) ...[
          tile('r$v', 'RED', v),
          tile('s$v', 'RED', v),
        ],
        tile('b1', 'BLUE', 1),
        tile('b2', 'BLUE', 2),
      ];
      expect(rackShelfCut(sortTiles(reds), byValue: false), 14);
    });

    test('Sort shares a rack fuller than a real one evenly', () {
      final rack = [
        for (var i = 0; i < 44; i++)
          tile('t$i', ['RED', 'BLUE', 'BLACK', 'YELLOW'][i % 4], i % 13 + 1),
      ];
      for (final byValue in [false, true]) {
        final sorted = byValue ? sortTilesByValue(rack) : sortTiles(rack);
        expect(rackShelfCut(sorted, byValue: byValue), inInclusiveRange(20, 24));
      }
    });

    test('a new photo replaces the old layout', () {
      final provider = fromPhoto();

      provider.updateGameState(
        GameState(
          board: const [],
          rack: [tile('n1', 'RED', 5, 1), tile('n2', 'RED', 6, 1)],
        ),
        fromVision: true,
      );

      expect(rows(provider), [1, 1]);
    });
  });

  group('RackWidget', () {
    Future<void> pumpRack(
      WidgetTester tester,
      List<Tile> tiles, {
      VoidCallback? onSort,
    }) {
      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      return tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: RackWidget(tiles: tiles, onSort: onSort),
        ),
      ));
    }

    Finder inRow(int row, Finder matching) => find.descendant(
          of: find.byKey(Key('rack_row_$row')),
          matching: matching,
        );

    testWidgets('draws two shelves with each tile on its photo shelf',
        (tester) async {
      await pumpRack(tester, [
        tile('a', 'RED', 1, 0),
        tile('b', 'RED', 2, 1),
        tile('c', 'RED', 3, 0),
        tile('d', 'RED', 4, 1),
      ]);

      expect(find.byKey(const Key('rack_row_0')), findsOneWidget);
      expect(find.byKey(const Key('rack_row_1')), findsOneWidget);
      expect(inRow(0, find.byType(TileView)), findsNWidgets(2));
      expect(inRow(1, find.byType(TileView)), findsNWidgets(2));
      expect(inRow(0, find.text('1')), findsOneWidget);
      expect(inRow(0, find.text('3')), findsOneWidget);
      expect(inRow(1, find.text('2')), findsOneWidget);
      expect(inRow(1, find.text('4')), findsOneWidget);
      // The top shelf really is above the bottom one, in photo order.
      expect(
        tester.getTopLeft(find.byKey(const Key('rack_row_0'))).dy,
        lessThan(tester.getTopLeft(find.byKey(const Key('rack_row_1'))).dy),
      );
      expect(tester.getCenter(find.text('1')).dx,
          lessThan(tester.getCenter(find.text('3')).dx));
    });

    testWidgets('an empty rack still shows both shelves', (tester) async {
      await pumpRack(tester, const []);

      expect(find.byKey(const Key('rack_row_0')), findsOneWidget);
      expect(find.byKey(const Key('rack_row_1')), findsOneWidget);
    });

    testWidgets('Sort sorts the rack; it needs two tiles', (tester) async {
      var sorted = 0;
      await pumpRack(
        tester,
        [tile('a', 'RED', 1, 0), tile('b', 'RED', 2, 1)],
        onSort: () => sorted++,
      );
      await tester.tap(find.byKey(const Key('rack_sort')));
      expect(sorted, 1);

      await pumpRack(tester, [tile('a', 'RED', 1, 0)], onSort: () => sorted++);
      await tester.tap(find.byKey(const Key('rack_sort')), warnIfMissed: false);
      expect(sorted, 1);
    });

    testWidgets('a long rack scrolls sideways instead of overflowing',
        (tester) async {
      await pumpRack(tester, [
        for (var i = 0; i < 24; i++) tile('t$i', 'RED', 1 + i % 13, 0),
      ]);

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('rack_row_0')), findsOneWidget);
    });
  });

  group('a rack fuller than two shelves show', () {
    /// The correction screen in [window] with [count] tiles on the rack, all
    /// different ids, t0 first, and an empty table.
    Future<GameProvider> pumpFull(
        WidgetTester tester, Size window, int count) async {
      tester.view.physicalSize = window;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final provider = GameProvider()
        ..updateGameState(GameState(board: const [], rack: [
          for (var i = 0; i < count; i++) tile('t$i', 'RED', 1 + i % 13),
        ]));
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(home: CorrectionScreen()),
      ));
      return provider;
    }

    Finder tilesOn(int row) => find.descendant(
        of: find.byKey(Key('rack_row_$row')), matching: find.byType(TileView));
    Rect rectOf(WidgetTester tester, String id) =>
        tester.getRect(find.byKey(ValueKey('tile-$id')));

    for (final window in const [Size(1534, 712), Size(1280, 600)]) {
      testWidgets('a whole set of 106 is in view, in $window', (tester) async {
        await pumpFull(tester, window, 106);

        expect(tester.takeException(), isNull);
        final rack = tester.getRect(find.byType(RackWidget));
        expect(rack.height, RackWidget.height);
        var last = Offset.zero;
        for (var i = 0; i < 106; i++) {
          final rect = rectOf(tester, 't$i');
          expect(rack.contains(rect.topLeft), isTrue, reason: 't$i');
          expect(rack.contains(rect.topRight), isTrue, reason: 't$i');
          // In order: on along the shelf, or down to the next.
          expect(rect.left > last.dx || rect.top > last.dy + 10, isTrue);
          last = rect.topLeft;
        }
      });
    }

    testWidgets('up to 66 tiles it still has its two shelves', (tester) async {
      await pumpFull(tester, const Size(1534, 712), 66);
      expect(tilesOn(0), findsNWidgets(33));
      expect(tilesOn(1), findsNWidgets(33));
      expect(find.byKey(const Key('rack_row_2')), findsNothing);
    });

    testWidgets('no more tiles than a real rack takes never go on three',
        (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: RackWidget(tiles: [
            for (var i = 0; i < 24; i++) tile('t$i', 'RED', 1 + i % 13, 0),
          ]),
        ),
      ));
      expect(tilesOn(0), findsNWidgets(24));
      expect(find.byKey(const Key('rack_row_2')), findsNothing);
    });

    testWidgets('a narrow window keeps two shelves and scrolls', (tester) async {
      await pumpFull(tester, const Size(700, 780), 80);
      expect(find.byKey(const Key('rack_row_2')), findsNothing);
      expect(rectOf(tester, 't0').width, greaterThan(45));
    });

    testWidgets('a tile added goes to the end and moves no other',
        (tester) async {
      final provider = await pumpFull(tester, const Size(1534, 712), 80);
      final before = [for (var i = 0; i < 80; i++) rectOf(tester, 't$i')];

      provider.addTile(
        Tile(id: 'new', color: 'BLUE', value: 5),
        TileDestination.rack,
      );
      await tester.pumpAndSettle();

      final added = provider.gameState.rack.last;
      expect(provider.gameState.rack, hasLength(81));
      for (var i = 0; i < 80; i++) {
        final moved = rectOf(tester, 't$i').topLeft - before[i].topLeft;
        expect(moved.distance, lessThan(0.01), reason: 't$i');
      }
      expect(rectOf(tester, added.id).left, greaterThan(before.last.left));
      expect(rectOf(tester, added.id).top, closeTo(before.last.top, 0.01));
    });

    int shelves(WidgetTester tester) => [
          for (var i = 0; i < 3; i++)
            if (find.byKey(Key('rack_row_$i')).evaluate().isNotEmpty) i,
        ].length;

    for (final (name, take) in <(String, Tile Function(List<Tile>))>[
      ('from its start', (rack) => rack.first),
      ('from its end', (rack) => rack.last),
      ('off the top shelf', (rack) => rack.firstWhere(
          (t) => t.rackRow == 0, orElse: () => rack.first)),
    ]) {
      testWidgets('it goes back to two even shelves, emptied $name',
          (tester) async {
        final provider = await pumpFull(tester, const Size(1534, 712), 80);
        expect(shelves(tester), 3);

        for (var left = 79; left >= 60; left--) {
          provider.deleteTile(take(provider.gameState.rack));
          await tester.pump();
          expect(provider.gameState.rack, hasLength(left));
          expect(shelves(tester), left > 66 ? 3 : 2, reason: '$left tiles');
          await tester.pumpAndSettle();
          expect(shelves(tester), left > 66 ? 3 : 2, reason: '$left tiles');
          if (left == 66) {
            expect(tilesOn(0), findsNWidgets(33));
            expect(tilesOn(1), findsNWidgets(33));
          }
        }
      });
    }

    testWidgets('dragging tiles off it to the table and the pool does too',
        (tester) async {
      final provider = await pumpFull(tester, const Size(1534, 712), 68);
      Future<void> drag(String id, Offset to) async {
        final gesture = await tester.startGesture(rectOf(tester, id).center);
        await tester.pump(const Duration(milliseconds: 600));
        await gesture.moveTo(to);
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
      }

      await drag('t0', const Offset(700, 350));
      expect(provider.gameState.rack, hasLength(67));
      expect(shelves(tester), 3);
      await drag('t2', tester.getCenter(find.byKey(const Key('deck'))));
      expect(provider.gameState.rack, hasLength(66));
      expect(shelves(tester), 2);
    });

    testWidgets('over the limit, back, and Undo', (tester) async {
      final provider = await pumpFull(tester, const Size(1534, 712), 66);
      expect(shelves(tester), 2);
      provider.addTile(
          Tile(id: 'new', color: 'BLUE', value: 5), TileDestination.rack);
      await tester.pumpAndSettle();
      expect(shelves(tester), 3);

      provider.deleteTile(provider.gameState.rack.first);
      await tester.pumpAndSettle();
      expect(shelves(tester), 2);

      // Settling on two shelves is no edit: one Undo takes back the removal.
      provider.undo();
      await tester.pumpAndSettle();
      expect(provider.gameState.rack, hasLength(67));
      expect(provider.gameState.rack.first.id, 't0');
      expect(shelves(tester), 3);
      provider.undo();
      await tester.pumpAndSettle();
      expect(provider.gameState.rack, hasLength(66));
      expect(shelves(tester), 2);
    });

    testWidgets('a rack that fits as it is keeps its uneven shelves',
        (tester) async {
      tester.view.physicalSize = const Size(1534, 712);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final provider = GameProvider()
        ..updateGameState(GameState(board: const [], rack: [
          for (var i = 0; i < 30; i++)
            tile('t$i', 'RED', 1 + i % 13, i < 24 ? 0 : 1),
        ]));
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(home: CorrectionScreen()),
      ));
      await tester.pumpAndSettle();
      expect(tilesOn(0), findsNWidgets(24));
      expect(tilesOn(1), findsNWidgets(6));
      provider.deleteTile(provider.gameState.rack.last);
      await tester.pumpAndSettle();
      expect(tilesOn(0), findsNWidgets(24));
      expect(tilesOn(1), findsNWidgets(5));
    });

    testWidgets('a tile on the third shelf can be dragged to the table',
        (tester) async {
      final provider = await pumpFull(tester, const Size(1534, 712), 106);
      final gesture =
          await tester.startGesture(rectOf(tester, 't100').center);
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(const Offset(700, 350));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(provider.gameState.rack, hasLength(105));
      expect(provider.gameState.board.single.tiles.single.id, 't100');
    });
  });

  testWidgets('the correction screen lays the rack out as in the photo',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final provider = GameProvider()
      ..updateGameState(
        GameState(
          board: const [],
          rack: VisionParser.rackTilesFromDetections([
            det(20, 20, 'RED', 7),
            det(60, 20, 'BLUE', 8),
            det(20, 80, 'BLACK', 9),
          ]),
        ),
        fromVision: true,
      );
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: provider,
      child: const MaterialApp(home: CorrectionScreen()),
    ));

    expect(
      find.descendant(
          of: find.byKey(const Key('rack_row_0')),
          matching: find.byType(TileView)),
      findsNWidgets(2),
    );
    expect(
      find.descendant(
          of: find.byKey(const Key('rack_row_1')), matching: find.text('9')),
      findsOneWidget,
    );
  });
}

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/widgets/rack_widget.dart';
import 'package:rummikub_assistant/widgets/rummikub_tiles.dart';
import 'package:rummikub_assistant/widgets/tile_widget.dart';

String label(Tile tile) => '${tile.color}${tile.value}';

Future<void> hover(WidgetTester tester, Finder target) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  addTearDown(mouse.removePointer);
  await mouse.moveTo(tester.getCenter(target));
  await tester.pump();
}

Future<GameProvider> pumpRack(WidgetTester tester) async {
  final provider = GameProvider();
  provider.updateRack([
    Tile(id: 'a', color: 'BLUE', value: 4),
    Tile(id: 'b', color: 'RED', value: 8),
  ]);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: provider,
    child: MaterialApp(
      home: Scaffold(
        body: Consumer<GameProvider>(
          builder: (context, game, _) => RackWidget(
            tiles: game.gameState.rack,
            onTileEdited: game.replaceTile,
            onTileDeleted: game.deleteTile,
          ),
        ),
      ),
    ),
  ));
  return provider;
}

Future<void> openPicker(WidgetTester tester, String value) async {
  await hover(tester, find.text(value));
  await tester.tap(find.byKey(const Key('tile_edit')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the pencil appears only while hovering the tile',
      (tester) async {
    await pumpRack(tester);
    expect(find.byKey(const Key('tile_edit')), findsNothing);

    await hover(tester, find.text('4'));

    expect(find.byKey(const Key('tile_edit')), findsOneWidget);
    expect(find.byTooltip('Change this tile'), findsOneWidget);
  });

  testWidgets('a selected tile shows its pencil without hover', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TileWidget(
          tile: Tile(color: 'RED', value: 1),
          look: TileLook.flat,
          selected: true,
          onEdit: (_) {},
        ),
      ),
    ));
    expect(find.byKey(const Key('tile_edit')), findsOneWidget);
  });

  testWidgets('a tile that cannot be changed has no pencil', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TileWidget(
          tile: Tile(color: 'RED', value: 1),
          look: TileLook.flat,
          selected: true,
        ),
      ),
    ));
    expect(find.byKey(const Key('tile_edit')), findsNothing);
  });

  testWidgets('the picker lays out one of every tile', (tester) async {
    await pumpRack(tester);
    await openPicker(tester, '4');

    expect(find.byKey(const Key('tile_picker')), findsOneWidget);
    for (final color in ['RED', 'BLUE', 'BLACK', 'YELLOW']) {
      for (var value = 1; value <= 13; value++) {
        expect(find.byKey(Key('pick_${color}_$value')), findsOneWidget);
      }
    }
    expect(find.byKey(const Key('pick_JOKER_0')), findsOneWidget);
    // The tile it is now stands out.
    expect(
      tester.widget<TileView>(find.byKey(const Key('pick_BLUE_4'))).selected,
      isTrue,
    );
  });

  testWidgets('one tap swaps the tile in place; the rack keeps its order',
      (tester) async {
    final provider = await pumpRack(tester);
    await openPicker(tester, '8');

    await tester.tap(find.byKey(const Key('pick_BLACK_11')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('tile_picker')), findsNothing);
    expect(provider.gameState.rack.map(label), ['BLUE4', 'BLACK11']);
    expect(provider.gameState.rack.last.id, 'b');
    expect(provider.correctionEdits['edit'], 1);
  });

  testWidgets('a tile can become a joker', (tester) async {
    final provider = await pumpRack(tester);
    await openPicker(tester, '8');
    await tester.tap(find.byKey(const Key('pick_JOKER_0')));
    await tester.pumpAndSettle();

    expect(provider.gameState.rack.map(label), ['BLUE4', 'JOKER0']);
  });

  testWidgets('picking the same tile changes nothing', (tester) async {
    final provider = await pumpRack(tester);
    await openPicker(tester, '4');
    await tester.tap(find.byKey(const Key('pick_BLUE_4')));
    await tester.pumpAndSettle();

    expect(provider.gameState.rack.map(label), ['BLUE4', 'RED8']);
    expect(provider.correctionEdits['edit'], isNull);
  });

  testWidgets('Remove takes out that tile only', (tester) async {
    final provider = await pumpRack(tester);
    await openPicker(tester, '4');
    await tester.tap(find.byKey(const Key('tile_remove')));
    await tester.pumpAndSettle();

    expect(provider.gameState.rack.map(label), ['RED8']);
  });

  testWidgets('tapping away leaves the tile unchanged', (tester) async {
    final provider = await pumpRack(tester);
    await openPicker(tester, '4');
    await tester.tapAt(const Offset(790, 590));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('tile_picker')), findsNothing);
    expect(provider.gameState.rack.map(label), ['BLUE4', 'RED8']);
  });

  testWidgets('the picker fits a phone, beside a tile at the bottom edge',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomRight,
          child: TileWidget(
            tile: Tile(color: 'RED', value: 1),
            look: TileLook.flat,
            selected: true,
            onEdit: (_) {},
            onDelete: () {},
          ),
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('tile_edit')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final sheet = tester.getRect(find.byKey(const Key('tile_picker')));
    expect(sheet.left, greaterThanOrEqualTo(0));
    expect(sheet.right, lessThanOrEqualTo(390));
    expect(sheet.top, greaterThanOrEqualTo(0));
    expect(sheet.bottom, lessThanOrEqualTo(844 - 58));
    expect(
      tester.getSize(find.byKey(const Key('tile_remove'))).width,
      greaterThan(0),
    );
  });
}

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rummikub_assistant/services/roboflow_debug_dump.dart';
import 'package:rummikub_assistant/services/vision_parser.dart';
import 'package:rummikub_assistant/widgets/recognition_photos.dart';

/// Only a PNG's header: it has a size, and nothing to draw.
Uint8List photo(Size size) {
  final bytes = Uint8List(24)
    ..setAll(0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    ..setAll(12, [0x49, 0x48, 0x44, 0x52]);
  ByteData.sublistView(bytes)
    ..setUint32(16, size.width.toInt())
    ..setUint32(20, size.height.toInt());
  return bytes;
}

TileDetection found(String id, String color, int value, double x) =>
    TileDetection(
      x: x,
      y: 300,
      width: 80,
      height: 110,
      confidence: 0.9,
      color: color,
      value: value,
      id: id,
    );

Finder photoOf(String name) => find.byKey(ValueKey('photo-$name'));
final dialog = find.byKey(const ValueKey('photos-dialog'));

void main() {
  Future<List<String>> pump(
    WidgetTester tester,
    Size window, {
    Size table = const Size(1600, 1200),
    Size rack = const Size(1600, 1200),
    String? selected,
    bool withRack = true,
  }) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tapped = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: RecognitionPhotos(
          key: UniqueKey(),
          dump: RoboflowDebugDump(
            tableJpeg: photo(table),
            rackJpeg: photo(rack),
            tableJson: '{}',
            rackJson: '{}',
            unfilteredSummary: '',
            tableDetections: [
              found('r5', 'RED', 5, 200),
              found('b13', 'BLUE', 13, 500),
            ],
            rackDetections: [if (withRack) found('j', 'JOKER', 0, 200)],
          ),
          selectedTileId: selected,
          isUncertain: (id) => id == 'r5',
          onTapTile: tapped.add,
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    return tapped;
  }

  testWidgets('on a computer the photos fill the sheet, side by side',
      (tester) async {
    await pump(tester, const Size(1534, 712));
    final table = tester.getRect(photoOf('Table'));
    final rack = tester.getRect(photoOf('Rack'));
    expect(table.right, lessThan(rack.left));
    expect(table.height, closeTo(rack.height, 0.1));
    expect(table.width / table.height, closeTo(4 / 3, 0.01));
    // Little of the sheet is anything but photo.
    final sheet = tester.getSize(
      find.descendant(of: dialog, matching: find.byType(Material)).first,
    );
    expect(
      (table.width * table.height + rack.width * rack.height) /
          (sheet.width * sheet.height),
      greaterThan(0.8),
    );
  });

  testWidgets('wide photos lie one above the other', (tester) async {
    await pump(
      tester,
      const Size(1200, 1000),
      table: const Size(2000, 800),
      rack: const Size(2000, 600),
    );
    final table = tester.getRect(photoOf('Table'));
    final rack = tester.getRect(photoOf('Rack'));
    expect(table.bottom, lessThan(rack.top));
    expect(table.width, closeTo(rack.width, 0.1));
  });

  testWidgets('a phone shows one at a time, as wide as it can',
      (tester) async {
    await pump(tester, const Size(390, 664), rack: const Size(1600, 700));
    expect(photoOf('Rack'), findsNothing);
    expect(tester.getSize(photoOf('Table')).width, greaterThan(330));

    // The switch stays where it is, whatever the photo's shape.
    final rack = find.byKey(const ValueKey('show-Rack'));
    final before = tester.getRect(rack);
    await tester.tap(rack);
    await tester.pump();
    expect(tester.getRect(rack), before);
    expect(photoOf('Table'), findsNothing);
    expect(photoOf('Rack'), findsOneWidget);
  });

  testWidgets('a phone opens on the photo of the marked tile', (tester) async {
    await pump(tester, const Size(390, 664), selected: 'j');
    expect(photoOf('Rack'), findsOneWidget);
  });

  testWidgets('a photo without tiles is left out', (tester) async {
    await pump(tester, const Size(390, 664), withRack: false);
    expect(photoOf('Table'), findsOneWidget);
    expect(find.byKey(const ValueKey('show-Rack')), findsNothing);
    expect(find.byKey(const ValueKey('close-photos')), findsOneWidget);
  });

  testWidgets('each box says what it was read as, and picks its tile',
      (tester) async {
    final tapped = await pump(tester, const Size(1534, 712));
    expect(find.text('5'), findsOneWidget);
    expect(find.text('13'), findsOneWidget);
    // The box lies where the tile is in the photo.
    final table = tester.getRect(photoOf('Table'));
    final box = tester.getCenter(find.byKey(const ValueKey('box-b13')));
    expect((box.dx - table.left) / table.width, closeTo(500 / 1600, 0.01));
    expect((box.dy - table.top) / table.height, closeTo(300 / 1200, 0.01));
    await tester.tap(find.byKey(const ValueKey('box-b13')));
    expect(tapped, ['b13']);
  });

  testWidgets('every window size fits', (tester) async {
    for (final window in const [
      Size(320, 568),
      Size(390, 664),
      Size(844, 390),
      Size(820, 1180),
      Size(1024, 600),
      Size(2560, 1300),
    ]) {
      for (final shape in const [Size(900, 1600), Size(3000, 500)]) {
        await pump(tester, window, table: shape);
      }
    }
  });
}

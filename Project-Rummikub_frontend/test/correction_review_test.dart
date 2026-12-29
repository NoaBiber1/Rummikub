import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/correction_screen.dart';
import 'package:rummikub_assistant/screens/results_screen.dart';
import 'package:rummikub_assistant/services/api_service.dart';
import 'package:rummikub_assistant/services/firebase_service.dart';
import 'package:rummikub_assistant/services/roboflow_debug_dump.dart';
import 'package:rummikub_assistant/services/vision_parser.dart';
import 'package:rummikub_assistant/utils/user_messages.dart';

Tile tile(String id, String color, int value, {double? confidence}) =>
    Tile(id: id, color: color, value: value, confidence: confidence);

/// A recognized run with one tile the classifier was unsure of, and a rack
/// tile it was sure of.
GameState recognized() => GameState(
      board: [
        TileSet(id: 'run', type: 'RUN', tiles: [
          tile('r4', 'RED', 4, confidence: 0.95),
          tile('r5', 'RED', 5, confidence: 0.3),
          tile('r6', 'RED', 6, confidence: 0.9),
        ]),
      ],
      rack: [tile('b9', 'BLUE', 9, confidence: 0.99)],
    );

class RecordingFirebase extends FirebaseService {
  final corrections = <Map<String, Object?>>[];

  @override
  Future<void> saveVisionCorrection({
    required GameState visionOutput,
    required GameState userCorrectedOutput,
    CorrectionStats? stats,
    List<TileDetection> boardDetections = const [],
    List<TileDetection> rackDetections = const [],
  }) async {
    corrections.add({
      'stats': stats,
      'board': boardDetections,
      'rack': rackDetections,
    });
  }
}

void main() {
  group('GameProvider review and metrics', () {
    test('only recognized tiles below the threshold are uncertain', () {
      final provider = GameProvider()
        ..updateGameState(recognized(), fromVision: true);

      expect(provider.uncertainTiles.map((e) => e.$1.id), ['r5']);
      expect(provider.uncertainTiles.single.$2, 'run');
      expect(provider.isUncertain(tile('manual', 'RED', 1)), isFalse);
    });

    test('confirming or editing a tile settles it', () {
      final provider = GameProvider()
        ..updateGameState(recognized(), fromVision: true);
      provider.confirmTile('r5');
      expect(provider.uncertainTiles, isEmpty);

      provider.updateGameState(recognized(), fromVision: true);
      expect(provider.uncertainTiles, hasLength(1),
          reason: 'a new recognition starts a new review');
      final r5 = provider.gameState.board.single.tiles[1];
      provider.replaceTile(r5, r5.copyWith(value: 5), setId: 'run');
      expect(provider.uncertainTiles, isEmpty);
    });

    test('stats count edits by kind and tiles that differ', () {
      final provider = GameProvider()
        ..updateGameState(recognized(), fromVision: true);
      final r5 = provider.gameState.board.single.tiles[1];
      provider.replaceTile(r5, r5.copyWith(color: 'BLUE'), setId: 'run');
      provider.deleteTile(provider.gameState.rack.single);
      provider.addTileToRack(tile('new', 'BLACK', 2));
      provider.confirmTile('r4');

      final stats = provider.correctionStats(provider.gameState);
      expect(stats.edits, {'edit': 1, 'delete': 1, 'add': 1, 'confirm': 1});
      expect(stats.tilesDetected, 4);
      // r5 changed, b9 deleted, one tile added.
      expect(stats.tilesChanged, 3);
    });
  });

  group('tile counts', () {
    testWidgets('Solve with a third copy says why, and does not solve',
        (tester) async {
      final provider = GameProvider()
        ..updateGameState(GameState(
          board: [
            TileSet(id: 'g', type: 'GROUP', tiles: [
              tile('a', 'RED', 5),
              tile('b', 'BLUE', 5),
              tile('c', 'BLACK', 5),
            ]),
          ],
          rack: [tile('d', 'RED', 5), tile('e', 'RED', 5)],
        ));
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: provider,
        child: const MaterialApp(home: CorrectionScreen()),
      ));

      const message = 'Found 3 copies of RED 5; a Rummikub set has only 2.';
      // Said when the player asks to solve, not while they edit.
      expect(find.text(message), findsNothing);

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('problems-dialog')), findsOneWidget);
      expect(find.text(message), findsOneWidget);
    });
  });

  group('correction screen', () {
    Future<GameProvider> pumpRecognized(
      WidgetTester tester, {
      FirebaseService? firebase,
      ApiService? api,
      RoboflowDebugDump? dump,
    }) async {
      tester.view.physicalSize = const Size(1600, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final provider = GameProvider(api: api)
        ..updateGameState(recognized(), fromVision: true, roboflowDump: dump);
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: provider,
        child: MaterialApp(home: CorrectionScreen(firebaseService: firebase)),
      ));
      return provider;
    }

    testWidgets('a tap on an uncertain tile asks about it, and Yes settles it',
        (tester) async {
      final provider = await pumpRecognized(tester);
      final badge = find.byKey(const Key('tile_uncertain_badge'));
      expect(badge, findsOneWidget);

      await tester.tap(badge, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('Is this Red 5?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tile_correct')));
      await tester.pumpAndSettle();

      expect(provider.uncertainTiles, isEmpty);
      expect(provider.gameState.board.single.tiles[1].value, 5);
      expect(badge, findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('the same on a touch screen, picking the right tile',
        (tester) async {
      final provider = await pumpRecognized(tester);
      await tester.tap(find.byKey(const Key('tile_uncertain_badge')),
          warnIfMissed: false);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pick_BLUE_5')));
      await tester.pumpAndSettle();
      expect(provider.uncertainTiles, isEmpty);
      final tiles = provider.gameState.board.single.tiles;
      expect(tiles.singleWhere((t) => t.id == 'r5').color, 'BLUE');
    });

    testWidgets('the photo toggle appears only with recognition photos',
        (tester) async {
      await pumpRecognized(tester);
      expect(find.byKey(const ValueKey('toggle-photos')), findsNothing);
    });

    testWidgets('the photo toggle shows the photos with their boxes',
        (tester) async {
      final dump = RoboflowDebugDump(
        tableJpeg: Uint8List(0),
        rackJpeg: Uint8List(0),
        tableJson: '{}',
        rackJson: '{}',
        unfilteredSummary: '',
        tableDetections: const [
          TileDetection(
            x: 10,
            y: 10,
            width: 8,
            height: 12,
            confidence: 0.9,
            color: 'RED',
            value: 5,
            classConfidence: 0.3,
            id: 'r5',
          ),
        ],
      );
      await pumpRecognized(tester, dump: dump);

      expect(find.text('Table photo'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('toggle-photos')));
      await tester.pump();
      // They open over the screen, so the whole photo fits.
      expect(find.byKey(const ValueKey('photos-dialog')), findsOneWidget);
      expect(find.text('Table photo'), findsOneWidget);
      // Only the photo and its name: no instructions above it.
      expect(find.textContaining('Tap a box'), findsNothing);
      // No rack detections: no rack photo.
      expect(find.text('Rack photo'), findsNothing);
    });

    for (final (placed, stillOn) in [(0, true), (3, false)]) {
      testWidgets('the first meld switch, with $placed tiles placed',
          (tester) async {
        Map<String, dynamic>? sent;
        final api = ApiService(
          solveUrl: 'http://127.0.0.1:8000/solve',
          client: MockClient((request) async {
            sent = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'original_state': {
                  'board': sent!['board'],
                  'rack': sent!['rack'],
                },
                // No move is an empty list; else one move that plays tiles.
                'moves': [
                  if (placed > 0)
                    {
                      'id': 1,
                      'tiles_used_from_rack': placed,
                      'value_sum': 30,
                      'board': sent!['board'],
                      'remaining_rack': sent!['rack'],
                    },
                ],
                'moves_count': placed > 0 ? 1 : 0,
                'timed_out': false,
                'is_valid': true,
                'execution_time_ms': 3,
              }),
              200,
            );
          }),
        );
        final provider = await pumpRecognized(tester,
            firebase: RecordingFirebase(), api: api);

        // A game starts before the player has opened.
        expect(provider.firstMeld, isTrue);
        await tester.tap(find.byType(FloatingActionButton));
        await tester.pumpAndSettle();

        expect(sent!['first_meld'], isTrue);
        expect(
          find.textContaining('no new sets worth 30 points'),
          placed == 0 ? findsOneWidget : findsNothing,
        );
        // Nothing changes until the player plays the move (SCRUM-139).
        expect(provider.firstMeld, isTrue);
        await tester.tap(find.byKey(const ValueKey('next-turn')));
        await tester.pumpAndSettle();
        // Off once opened; still on while the player has to draw.
        expect(provider.firstMeld, stillOn);
        // The next game starts unopened again.
        provider.endGame();
        expect(provider.firstMeld, isTrue);
      });
    }

    testWidgets('a player who has opened turns first meld off', (tester) async {
      Map<String, dynamic>? sent;
      final api = ApiService(
        solveUrl: 'http://127.0.0.1:8000/solve',
        client: MockClient((request) async {
          sent = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'original_state': {
                'board': sent!['board'],
                'rack': sent!['rack'],
              },
              'moves': [],
              'moves_count': 0,
              'timed_out': false,
              'is_valid': true,
              'execution_time_ms': 3,
            }),
            200,
          );
        }),
      );
      final provider =
          await pumpRecognized(tester, firebase: RecordingFirebase(), api: api);

      await tester.tap(find.byKey(const ValueKey('first-meld')));
      await tester.pump();
      expect(provider.firstMeld, isFalse);
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();

      expect(sent!.containsKey('first_meld'), isFalse);
      expect(find.textContaining('None of your tiles fit'), findsOneWidget);
      // Manual entry goes on with the same game.
      provider.beginManualEntry();
      expect(provider.firstMeld, isFalse);
    });

    testWidgets('a time-out with no move keeps the game as it was',
        (tester) async {
      final api = ApiService(
        solveUrl: 'http://127.0.0.1:8000/solve',
        client: MockClient((request) async => http.Response(
              jsonEncode({
                'original_state': jsonDecode(request.body),
                'moves': [],
                'moves_count': 0,
                'timed_out': true,
                'is_valid': true,
                'execution_time_ms': 3000,
              }),
              200,
            )),
      );
      final firebase = RecordingFirebase();
      final provider =
          await pumpRecognized(tester, firebase: firebase, api: api);
      final before = provider.gameState;

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();

      expect(find.byType(ResultsScreen), findsOneWidget);
      expect(find.text('The search ran out of time.'), findsOneWidget);
      // Running out of time is not "no move": nothing tells the player to
      // draw, the first meld is still ahead and the position is unchanged.
      expect(find.textContaining('draw'), findsNothing);
      expect(provider.firstMeld, isTrue);
      expect(provider.gameState.rack.map((t) => t.id),
          before.rack.map((t) => t.id));
      expect(provider.gameState.board, hasLength(before.board.length));
      // Nothing was found, so the server saved nothing (record null), and
      // the page does not call that a failed save.
      expect(find.text(UserMessages.saveFailed), findsNothing);
      expect(find.textContaining('Saved to'), findsNothing);
    });

    testWidgets('first meld is a checkbox at the top, room on a narrow window',
        (tester) async {
      final provider = await pumpRecognized(tester);
      tester.view.physicalSize = const Size(620, 844);
      await tester.pump();

      expect(tester.takeException(), isNull);
      final box = tester.getRect(find.byKey(const ValueKey('first-meld')));
      expect(box.left, greaterThanOrEqualTo(0));
      expect(box.right, lessThanOrEqualTo(620));
      // In the app bar, well above the table and the Solve button.
      expect(box.bottom, lessThan(80));
      expect(
        tester.widget<Checkbox>(find.byType(Checkbox)).value,
        provider.firstMeld,
      );
    });

    testWidgets('Solve saves the correction metrics and detections',
        (tester) async {
      final firebase = RecordingFirebase();
      final api = ApiService(
        solveUrl: 'http://127.0.0.1:8000/solve',
        client: MockClient((request) async => http.Response(
              jsonEncode({
                'original_state': jsonDecode(request.body),
                'moves': [],
                'moves_count': 0,
                'timed_out': false,
                'is_valid': true,
                'execution_time_ms': 3,
              }),
              200,
            )),
      );
      final dump = RoboflowDebugDump(
        tableJpeg: Uint8List(0),
        rackJpeg: Uint8List(0),
        tableJson: '{}',
        rackJson: '{}',
        unfilteredSummary: '',
        rackDetections: const [
          TileDetection(
            x: 1,
            y: 1,
            width: 1,
            height: 1,
            confidence: 0.9,
            color: 'BLUE',
            value: 9,
            id: 'b9',
          ),
        ],
      );
      final provider = await pumpRecognized(tester,
          firebase: firebase, api: api, dump: dump);
      provider.confirmTile('r5');
      await tester.pump();

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();

      expect(find.byType(ResultsScreen), findsOneWidget);
      final saved = firebase.corrections.single;
      final stats = saved['stats']! as CorrectionStats;
      expect(stats.edits, {'confirm': 1});
      expect(stats.tilesDetected, 4);
      expect(stats.tilesChanged, 0);
      expect((saved['rack']! as List<TileDetection>).single.id, 'b9');
      expect(provider.visionOutput, isNull);
    });
  });
}

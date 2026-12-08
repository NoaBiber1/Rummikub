import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/services/api_service.dart';

void main() {
  final state = GameState(
    board: [],
    rack: [
      Tile(id: 'r1', color: 'RED', value: 1),
      Tile(id: 'r2', color: 'RED', value: 2),
      Tile(id: 'r3', color: 'RED', value: 3),
    ],
  );

  ApiService service(MockClientHandler handler, {Duration? timeout}) =>
      ApiService(
        client: MockClient(handler),
        solveUrl: 'http://127.0.0.1:8000/solve',
        timeout: timeout ?? const Duration(seconds: 30),
      );

  Matcher solverError(String text) => throwsA(
        isA<SolverException>()
            .having((e) => e.message, 'message', contains(text)),
      );

  /// One entry of the response's `moves`: all of [tiles] as one new run,
  /// with the rest of the rack left over.
  Map<String, dynamic> moveJson(
    int id,
    List<Tile> tiles, {
    Object? solutionSteps,
  }) =>
      {
        'id': id,
        'tiles_used_from_rack': tiles.length,
        'value_sum': tiles.fold<int>(0, (sum, tile) => sum + tile.value),
        'board': [
          if (tiles.isNotEmpty)
            {
              'id': 'new',
              'type': 'RUN',
              'tiles': [for (final tile in tiles) tile.toJson()],
            },
        ],
        'remaining_rack': [
          for (final tile in state.rack)
            if (!tiles.contains(tile)) tile.toJson(),
        ],
        if (solutionSteps != null) 'solution_steps': solutionSteps,
      };

  /// A whole `/solve` response body with these [moves].
  String responseBody(
    List<Map<String, dynamic>> moves, {
    bool? timedOut = false,
    int executionTimeMs = 1,
  }) =>
      jsonEncode({
        'original_state': state.toJson(),
        'moves': moves,
        'moves_count': moves.length,
        if (timedOut != null) 'timed_out': timedOut,
        'is_valid': true,
        'execution_time_ms': executionTimeMs,
      });

  Future<SolveResult> solveWith(String body) =>
      service((_) async => http.Response(body, 200)).solveBoard(state);

  test('parses the /solve response', () async {
    final api = service((request) async {
      expect(jsonDecode(request.body), state.toJson());
      return http.Response(
        responseBody([moveJson(1, state.rack)], executionTimeMs: 42),
        200,
      );
    });

    final result = await api.solveBoard(state);

    expect(result.executionTimeMs, 42);
    expect(result.isValid, isTrue);
    expect(result.timedOut, isFalse);
    final move = result.moves.single;
    expect(identical(result.bestMove, move), isTrue);
    expect(move.id, 1);
    expect(move.tilesUsedFromRack, 3);
    expect(move.valueSum, 6);
    expect(move.state.rack, isEmpty);
    expect(move.state.board.single.tiles.map((t) => t.id), ['r1', 'r2', 'r3']);
  });

  test('first_meld is sent only for a first meld', () async {
    final bodies = <Map<String, dynamic>>[];
    final api = service((request) async {
      bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
      return http.Response(responseBody([]), 200);
    });

    await api.solveBoard(state);
    await api.solveBoard(state, firstMeld: true);

    expect(bodies[0].containsKey('first_meld'), isFalse);
    expect(bodies[1]['first_meld'], isTrue);
  });

  group('moves', () {
    test('several moves keep the backend order, best first', () async {
      final result = await solveWith(responseBody([
        moveJson(1, state.rack),
        moveJson(2, state.rack.sublist(1)),
        moveJson(3, state.rack.sublist(2)),
      ]));

      expect(result.moves.map((move) => move.id), [1, 2, 3]);
      expect(result.moves.map((move) => move.tilesUsedFromRack), [3, 2, 1]);
      expect(result.moves.map((move) => move.valueSum), [6, 5, 3]);
      expect(result.bestMove!.id, 1);
      // Each move has its own board and its own remaining rack.
      expect(result.moves[1].state.rack.map((t) => t.id), ['r1']);
      expect(result.moves[2].state.rack.map((t) => t.id), ['r1', 'r2']);
    });

    test('an empty list is a normal answer: no move', () async {
      final result = await solveWith(responseBody([]));

      expect(result.moves, isEmpty);
      expect(result.bestMove, isNull);
      expect(result.timedOut, isFalse);
      expect(result.originalState.rack, hasLength(3));
    });

    test('an empty list with a time-out is read as a time-out', () async {
      final result = await solveWith(responseBody([], timedOut: true));

      expect(result.moves, isEmpty);
      expect(result.timedOut, isTrue);
    });

    test('a time-out can come with moves', () async {
      final result = await solveWith(
        responseBody([moveJson(1, state.rack)], timedOut: true),
      );

      expect(result.moves, hasLength(1));
      expect(result.timedOut, isTrue);
    });

    test('a missing timed_out reads as not timed out', () async {
      final result = await solveWith(responseBody([], timedOut: null));
      expect(result.timedOut, isFalse);
    });

    test('a broken move makes the whole answer unreadable', () async {
      final body = jsonEncode({
        'original_state': state.toJson(),
        'moves': [
          moveJson(1, state.rack),
          {'id': 2, 'board': 'broken'},
        ],
        'timed_out': false,
        'is_valid': true,
        'execution_time_ms': 1,
      });

      await expectLater(solveWith(body), solverError('cannot read'));
    });
  });

  group('solution_steps', () {
    Future<SolveMove> moveWith(Object? solutionSteps) async {
      final result = await solveWith(responseBody([
        moveJson(1, state.rack, solutionSteps: solutionSteps),
      ]));
      return result.moves.single;
    }

    test('are parsed into SolutionStep objects', () async {
      final move = await moveWith([
        {
          'stepIndex': 0,
          'type': 'PLACE_FROM_RACK',
          'sourceSetId': null,
          'targetSetId': 'new',
          'tiles': [state.rack.first.toJson()],
          'description': 'Place red 1',
        },
      ]);

      final step = move.solutionSteps.single;
      expect(step.type, SolutionStepType.placeFromRack);
      expect(step.targetSetId, 'new');
      expect(step.tiles.map((t) => t.id), ['r1']);
      expect(step.description, 'Place red 1');
    });

    test('are empty when the backend omits them', () async {
      expect((await moveWith(null)).solutionSteps, isEmpty);
    });

    test('a malformed list does not fail the solve', () async {
      final move = await moveWith([
        {'stepIndex': 0, 'type': 'NOT_A_STEP', 'tiles': []},
      ]);

      expect(move.solutionSteps, isEmpty);
      expect(move.tilesUsedFromRack, 3);
    });
  });

  test('a rejected board shows the backend reason', () async {
    final api = service((_) async => http.Response(
          jsonEncode({
            'detail':
                'Set 1 (id=bad) is invalid: a set must contain at least 3 tiles (found 2).'
          }),
          400,
        ));

    await expectLater(api.solveBoard(state), solverError('at least 3 tiles'));
  });

  test('a server error is a readable message', () async {
    final api = service(
        (_) async => http.Response('{"detail":"Internal Server Error"}', 500));

    await expectLater(
        api.solveBoard(state), solverError('could not solve this board'));
  });

  test('an unreachable backend says where it looked', () async {
    final api =
        service((_) async => throw http.ClientException('Connection refused'));

    await expectLater(api.solveBoard(state),
        solverError('Could not reach the solver at 127.0.0.1'));
  });

  test('a silent backend times out with a readable message', () async {
    final api = service(
      (_) => Completer<http.Response>().future,
      timeout: const Duration(milliseconds: 10),
    );

    await expectLater(api.solveBoard(state), solverError('did not answer'));
  });

  test('an unreadable answer does not leak a parse error', () async {
    final api = service((_) async => http.Response('{"moves": 3}', 200));

    await expectLater(api.solveBoard(state), solverError('cannot read'));
  });

  test('the previous response shape is unreadable, not a crash', () async {
    // What the backend sent before 2026-12-08: no `moves`.
    final api = service((_) async => http.Response(
          '{"optimal_state": {"board": [], "tiles_used_from_rack": 0, '
          '"remaining_rack": []}, "is_valid": true, "execution_time_ms": 1}',
          200,
        ));

    await expectLater(api.solveBoard(state), solverError('cannot read'));
  });
}

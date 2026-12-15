import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/services/api_service.dart';
import 'package:rummikub_assistant/utils/user_messages.dart';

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

  test('an empty set is not sent to the solver', () async {
    final run = TileSet(id: 'run', type: 'RUN', tiles: [
      for (var v = 4; v <= 6; v++) Tile(id: 'b$v', color: 'BLUE', value: v),
    ]);
    final withEmpty = GameState(
      board: [TileSet(id: 'e1', type: 'INVALID', tiles: []), run],
      rack: state.rack,
    );
    final api = service((request) async {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      expect([for (final set in sent['board'] as List) set['id']], ['run']);
      return http.Response(responseBody([]), 200);
    });
    await api.solveBoard(withEmpty);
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

      await expectLater(solveWith(body), solverError(UserMessages.ourSide));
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
                'Set 1 is invalid: a set must contain at least 3 tiles (found 2).'
          }),
          400,
        ));

    await expectLater(api.solveBoard(state), solverError('at least 3 tiles'));
  });

  test('a technical rejection reason is not shown', () async {
    final api = service((_) async => http.Response(
          jsonEncode({
            'detail': 'Tile 3f2a9c1e-0b7d-4e5f-9a8b-1c2d3e4f5a6b is invalid: '
                'a JOKER must have value 0.'
          }),
          400,
        ));

    await expectLater(api.solveBoard(state), solverError(UserMessages.ourSide));
  });

  test('a repeated tile id is reported without the id', () async {
    final api = service((_) async => http.Response(
          jsonEncode({
            'detail': 'Tile id r1 appears more than once in the game state.'
          }),
          400,
        ));

    await expectLater(
        api.solveBoard(state), solverError(UserMessages.duplicateTile));
  });

  test('a server error is the "our side" message', () async {
    final api = service(
        (_) async => http.Response('{"detail":"Internal Server Error"}', 500));

    await expectLater(api.solveBoard(state), solverError(UserMessages.ourSide));
  });

  test('an unreachable server is the connection message, with no host',
      () async {
    final api =
        service((_) async => throw http.ClientException('Connection refused'));

    await expectLater(
      api.solveBoard(state),
      throwsA(isA<SolverException>()
          .having((e) => e.message, 'message', UserMessages.network)),
    );
  });

  test('a silent server times out with the connection message', () async {
    final api = service(
      (_) => Completer<http.Response>().future,
      timeout: const Duration(milliseconds: 10),
    );

    await expectLater(api.solveBoard(state), solverError(UserMessages.network));
  });

  test('an unreadable answer does not leak a parse error', () async {
    final api = service((_) async => http.Response('{"moves": 3}', 200));

    await expectLater(api.solveBoard(state), solverError(UserMessages.ourSide));
  });

  test('the previous response shape is unreadable, not a crash', () async {
    // What the backend sent before 2026-12-08: no `moves`.
    final api = service((_) async => http.Response(
          '{"optimal_state": {"board": [], "tiles_used_from_rack": 0, '
          '"remaining_rack": []}, "is_valid": true, "execution_time_ms": 1}',
          200,
        ));

    await expectLater(api.solveBoard(state), solverError(UserMessages.ourSide));
  });

  group('auth and recording (SCRUM-96)', () {
    Map<String, dynamic> solved(Map<String, dynamic> sent, {Object? record}) =>
        {
          'original_state': {'board': sent['board'], 'rack': sent['rack']},
          'moves': [],
          'moves_count': 0,
          'timed_out': false,
          'is_valid': true,
          'execution_time_ms': 1,
          if (record != null) 'record': record,
        };

    test('sends the Firebase ID token and asks to record', () async {
      late http.Request seen;
      final api = ApiService(
        solveUrl: 'http://127.0.0.1:8000/solve',
        idToken: () async => 'id-token',
        client: MockClient((request) async {
          seen = request;
          return http.Response(
            jsonEncode(solved(
              jsonDecode(request.body) as Map<String, dynamic>,
              record: {
                'history_id': 'h1',
                'challenge_id': 'sol_x',
                'points_added': 3,
                'total_tiles_dropped': 40,
              },
            )),
            200,
          );
        }),
      );

      final result = await api.solveBoard(state, record: true);

      expect(seen.headers['Authorization'], 'Bearer id-token');
      expect(jsonDecode(seen.body)['record'], isTrue);
      expect(result.record!.historyId, 'h1');
      expect(result.record!.challengeId, 'sol_x');
      expect(result.record!.pointsAdded, 3);
      expect(result.record!.totalTilesDropped, 40);
    });

    test('a plain solve does not ask to record', () async {
      late http.Request seen;
      final api = service((request) async {
        seen = request;
        return http.Response(
          jsonEncode(solved(jsonDecode(request.body) as Map<String, dynamic>)),
          200,
        );
      });

      final result = await api.solveBoard(state);

      expect(jsonDecode(seen.body).containsKey('record'), isFalse);
      expect(result.record, isNull);
    });

    test('signed out, no Authorization header is sent', () async {
      late http.Request seen;
      final api = ApiService(
        solveUrl: 'http://127.0.0.1:8000/solve',
        idToken: () async => null,
        client: MockClient((request) async {
          seen = request;
          return http.Response('{"detail": "Missing Firebase ID token."}', 401);
        }),
      );

      await expectLater(api.solveBoard(state), solverError('sign in again'));
      expect(seen.headers.containsKey('Authorization'), isFalse);
    });

    test('storage down is the "our side" message, not the server\'s',
        () async {
      final api = service((_) async => http.Response(
          '{"detail": "Score storage is unavailable, try again."}', 503));

      await expectLater(
        api.solveBoard(state, record: true),
        solverError(UserMessages.ourSide),
      );
    });

    test('submits an Arena attempt next to /solve', () async {
      late http.Request seen;
      final api = ApiService(
        solveUrl: 'https://example.com/solve',
        idToken: () async => 'id-token',
        client: MockClient((request) async {
          seen = request;
          return http.Response(
            jsonEncode({
              'attempt_id': 'a1',
              'challenge_id': 'c1',
              'tiles_placed': 3,
              'algorithm_score': 2,
              'score': 1,
              'beat_algorithm': true,
              'previous_best': 1,
              'points_added': 2,
              'total_tiles_dropped': 41,
            }),
            200,
          );
        }),
      );
      final board = [
        TileSet(id: 's', type: 'RUN', tiles: state.rack),
      ];

      final result =
          await api.submitArenaAttempt(challengeId: 'c1', board: board);

      expect(seen.url.toString(), 'https://example.com/arena/submit');
      expect(seen.headers['Authorization'], 'Bearer id-token');
      expect(jsonDecode(seen.body), {
        'challenge_id': 'c1',
        'board': [board.single.toJson()],
      });
      expect(result.tilesPlaced, 3);
      expect(result.score, 1);
      expect(result.beatAlgorithm, isTrue);
      expect(result.pointsAdded, 2);
      expect(result.totalTilesDropped, 41);
      expect(result.practice, isFalse);
    });

    for (final (status, detail, shown) in [
      (
        400,
        'Tiles that were on the board cannot be removed.',
        'Tiles that were on the board cannot be removed.'
      ),
      (
        400,
        'Tile t9 is not part of this challenge.',
        UserMessages.tileNotInChallenge
      ),
      (404, 'Challenge sol_RED:7 not found.', UserMessages.challengeGone),
      (503, 'Score storage is unavailable, try again.', UserMessages.ourSide),
    ]) {
      test('a $status "$detail" from /arena/submit shows "$shown"', () async {
        final api = service(
            (_) async => http.Response(jsonEncode({'detail': detail}), status));

        await expectLater(
          api.submitArenaAttempt(challengeId: 'c1', board: const []),
          throwsA(isA<SolverException>()
              .having((e) => e.message, 'message', shown)),
        );
      });
    }
  });
}

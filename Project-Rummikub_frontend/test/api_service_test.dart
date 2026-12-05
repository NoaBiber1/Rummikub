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

  test('parses the frozen /solve contract', () async {
    final api = service((request) async {
      expect(jsonDecode(request.body), state.toJson());
      return http.Response(
        jsonEncode({
          'original_state': state.toJson(),
          'optimal_state': {
            'board': [
              {
                'id': 'new',
                'type': 'RUN',
                'tiles': [for (final tile in state.rack) tile.toJson()],
              },
            ],
            'tiles_used_from_rack': 3,
            'remaining_rack': [],
          },
          'is_valid': true,
          'execution_time_ms': 42,
        }),
        200,
      );
    });

    final result = await api.solveBoard(state);

    expect(result.tilesUsedFromRack, 3);
    expect(result.executionTimeMs, 42);
    expect(result.isValid, isTrue);
    expect(result.optimalState.rack, isEmpty);
    expect(result.optimalState.board.single.tiles.map((t) => t.id),
        ['r1', 'r2', 'r3']);
  });

  test('first_meld is sent only for a first meld', () async {
    final bodies = <Map<String, dynamic>>[];
    final api = service((request) async {
      bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
      return http.Response(
        '{"optimal_state": {"board": [], "tiles_used_from_rack": 0, '
        '"remaining_rack": []}, "is_valid": true, "execution_time_ms": 1}',
        200,
      );
    });

    await api.solveBoard(state);
    await api.solveBoard(state, firstMeld: true);

    expect(bodies[0].containsKey('first_meld'), isFalse);
    expect(bodies[1]['first_meld'], isTrue);
  });

  group('solution_steps', () {
    Future<SolveResult> solveWith(Map<String, dynamic> extraOptimal) {
      final api = service((_) async => http.Response(
            jsonEncode({
              'original_state': state.toJson(),
              'optimal_state': {
                'board': [],
                'tiles_used_from_rack': 0,
                'remaining_rack': [],
                ...extraOptimal,
              },
              'is_valid': true,
              'execution_time_ms': 1,
            }),
            200,
          ));
      return api.solveBoard(state);
    }

    test('are parsed into SolutionStep objects', () async {
      final result = await solveWith({
        'solution_steps': [
          {
            'stepIndex': 0,
            'type': 'PLACE_FROM_RACK',
            'sourceSetId': null,
            'targetSetId': 'new',
            'tiles': [state.rack.first.toJson()],
            'description': 'Place red 1',
          },
        ],
      });

      final step = result.solutionSteps.single;
      expect(step.type, SolutionStepType.placeFromRack);
      expect(step.targetSetId, 'new');
      expect(step.tiles.map((t) => t.id), ['r1']);
      expect(step.description, 'Place red 1');
    });

    test('are empty when the backend omits them', () async {
      expect((await solveWith({})).solutionSteps, isEmpty);
    });

    test('a malformed list does not fail the solve', () async {
      final result = await solveWith({
        'solution_steps': [
          {'stepIndex': 0, 'type': 'NOT_A_STEP', 'tiles': []},
        ],
      });

      expect(result.solutionSteps, isEmpty);
      expect(result.isValid, isTrue);
    });
  });

  group('alternatives', () {
    Map<String, dynamic> runOf(List<Tile> tiles) => {
          'id': 'new',
          'type': 'RUN',
          'tiles': [for (final tile in tiles) tile.toJson()],
        };

    Future<SolveResult> solveWith(Object? alternatives) {
      final api = service((_) async => http.Response(
            jsonEncode({
              'original_state': state.toJson(),
              'optimal_state': {
                'board': [runOf(state.rack)],
                'tiles_used_from_rack': 3,
                'remaining_rack': [],
              },
              'is_valid': true,
              'execution_time_ms': 1,
              if (alternatives != null) 'alternatives': alternatives,
            }),
            200,
          ));
      return api.solveBoard(state);
    }

    test('without them the only move is the optimum', () async {
      final result = await solveWith(null);
      expect(result.alternatives, isEmpty);
      expect(result.moves.single.tilesUsedFromRack, 3);
    });

    test('are ranked after the optimum, which is not repeated', () async {
      final result = await solveWith([
        {
          'board': [runOf(state.rack)],
          'tiles_used_from_rack': 3,
          'score': 9
        },
        {'board': [], 'tiles_used_from_rack': 0, 'score': 0},
        {'board': 'broken'},
      ]);

      expect(result.moves, hasLength(2));
      final second = result.moves[1];
      expect(second.tilesUsedFromRack, 0);
      expect(second.score, 0);
      // No rack in the entry: it is the original rack minus the board.
      expect(second.state.rack.map((t) => t.id), ['r1', 'r2', 'r3']);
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
    final api =
        service((_) async => http.Response('{"optimal_state": 3}', 200));

    await expectLater(api.solveBoard(state), solverError('cannot read'));
  });

  group('auth and recording (SCRUM-96)', () {
    Map<String, dynamic> solved(Map<String, dynamic> sent, {Object? record}) =>
        {
          'original_state': {'board': sent['board'], 'rack': sent['rack']},
          'optimal_state': {
            'board': sent['board'],
            'tiles_used_from_rack': 0,
            'remaining_rack': sent['rack'],
          },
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

    test('storage down shows the server\'s message', () async {
      final api = service((_) async => http.Response(
          '{"detail": "Score storage is unavailable, try again."}', 503));

      await expectLater(
        api.solveBoard(state, record: true),
        solverError('Score storage is unavailable'),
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

    for (final (status, detail) in [
      (400, 'Tile t9 is not part of this challenge.'),
      (404, 'Challenge c1 not found.'),
    ]) {
      test('a $status from /arena/submit shows its detail', () async {
        final api = service(
            (_) async => http.Response(jsonEncode({'detail': detail}), status));

        await expectLater(
          api.submitArenaAttempt(challengeId: 'c1', board: const []),
          solverError(detail),
        );
      });
    }
  });
}

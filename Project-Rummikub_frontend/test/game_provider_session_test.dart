import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/services/api_service.dart';

void main() {
  final state = GameState(
    board: [
      TileSet(id: 's', type: 'RUN', tiles: [
        Tile(id: 'r1', color: 'RED', value: 1),
        Tile(id: 'r2', color: 'RED', value: 2),
        Tile(id: 'r3', color: 'RED', value: 3),
      ]),
    ],
    rack: [Tile(id: 'b7', color: 'BLUE', value: 7)],
  );

  test('endGame resets to a blank state without calling the backend', () {
    final requests = <http.Request>[];
    final provider = GameProvider(
      api: ApiService(
        solveUrl: 'http://127.0.0.1:8000/solve',
        client: MockClient((request) async {
          requests.add(request);
          return http.Response('{}', 200);
        }),
      ),
    )..updateGameState(state);

    provider.endGame();

    expect(provider.gameState.board, isEmpty);
    expect(provider.gameState.rack, isEmpty);
    expect(provider.endedGames, 1);
    expect(requests, isEmpty);
  });

  test('solveBoard posts to /solve with no query parameters', () async {
    Uri? solved;
    final api = ApiService(
      solveUrl: 'http://127.0.0.1:8000/solve',
      client: MockClient((request) async {
        solved = request.url;
        return http.Response(
          '{"optimal_state": {"board": [], "tiles_used_from_rack": 0, '
          '"remaining_rack": []}, "is_valid": true, "execution_time_ms": 1}',
          200,
        );
      }),
    );

    await api.solveBoard(state);

    expect(solved!.path, '/solve');
    expect(solved!.queryParameters, isEmpty);
  });
}

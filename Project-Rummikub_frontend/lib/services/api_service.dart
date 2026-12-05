import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/solver_config.dart';
import '../logic/game_state_fingerprint.dart';
import '../models/json_map.dart';
import '../models/models.dart';
import 'auth_token.dart';

/// User-visible failure from the solver backend.
class SolverException implements Exception {
  const SolverException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// HTTP client for the Python solver backend.
///
/// Every call carries the signed-in user's Firebase ID token: the backend
/// takes the player from it, and records scores only for that player.
class ApiService {
  ApiService({
    http.Client? client,
    String? solveUrl,
    String? arenaSubmitUrl,
    IdTokenProvider? idToken,
    this.timeout = const Duration(seconds: 30),
  })  : _client = client ?? http.Client(),
        _solveUrl = solveUrl ?? SolverConfig.solveUrl,
        _arenaSubmitUrl = arenaSubmitUrl ??
            SolverConfig.siblingUrl(
              solveUrl ?? SolverConfig.solveUrl,
              'arena/submit',
            ),
        _idToken = idToken ?? currentIdToken;

  final http.Client _client;
  final String _solveUrl;
  final String _arenaSubmitUrl;
  final IdTokenProvider _idToken;

  /// The solver itself stops after 5 seconds; the rest covers the network and
  /// a cold Cloud Run start.
  final Duration timeout;

  static const _genericError =
      'The solver could not solve this board. Please try again.';

  /// Posts [currentState] to `/solve`. With [firstMeld] the player has not
  /// opened yet, so the 30-point rule applies (`first_meld` in the request).
  /// With [record] the server also saves the game to history, publishes it
  /// as an Arena challenge and credits the leaderboard ([SolveResult.record]).
  ///
  /// Contract (frozen): response has `original_state`, `optimal_state`
  /// (`board`, `tiles_used_from_rack`, `remaining_rack`), `is_valid`,
  /// `execution_time_ms`, and optionally ranked `alternatives`.
  Future<SolveResult> solveBoard(
    GameState currentState, {
    bool firstMeld = false,
    bool record = false,
  }) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse(_solveUrl),
            headers: await backendHeaders(_idToken),
            body: jsonEncode({
              ...currentState.toJson(),
              if (firstMeld) 'first_meld': true,
              if (record) 'record': true,
            }),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw SolverException(
        'The solver did not answer within ${timeout.inSeconds} seconds. '
        'Check that the backend is running and try again.',
      );
    } catch (_) {
      throw SolverException(
        'Could not reach the solver at ${Uri.parse(_solveUrl).host}. '
        'Check that the backend is running and try again.',
      );
    }

    switch (response.statusCode) {
      case 200:
        try {
          return _parseSolveResult(response.body, currentState);
        } catch (_) {
          throw const SolverException(
            'The solver sent an answer the app cannot read. Please try again.',
          );
        }
      case 400:
        throw SolverException(_detailFromBody(response.body));
      case 401:
        throw const SolverException(signInAgainMessage);
      case 422:
        throw const SolverException(
          'The board could not be sent to the solver: some tile data is invalid.',
        );
      case 503:
        throw SolverException(_detailFromBody(response.body));
      default:
        throw const SolverException(_genericError);
    }
  }

  /// Sends an Arena attempt to `/arena/submit`: the server checks [board]
  /// against the stored challenge, scores it and records it. Only a 200
  /// counts; a rejected board is not saved.
  Future<ArenaAttemptResult> submitArenaAttempt({
    required String challengeId,
    required List<TileSet> board,
  }) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse(_arenaSubmitUrl),
            headers: await backendHeaders(_idToken),
            body: jsonEncode({
              'challenge_id': challengeId,
              'board': [for (final set in board) set.toJson()],
            }),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw SolverException(
        'The server did not answer within ${timeout.inSeconds} seconds. '
        'Please try again.',
      );
    } catch (_) {
      throw SolverException(
        'Could not reach the server at ${Uri.parse(_arenaSubmitUrl).host}. '
        'Please try again.',
      );
    }

    switch (response.statusCode) {
      case 200:
        try {
          return ArenaAttemptResult.fromJson(
            asStringKeyedMap(jsonDecode(response.body)),
          );
        } catch (_) {
          throw const SolverException(
            'The server sent an answer the app cannot read. Please try again.',
          );
        }
      case 400:
      case 404:
      case 503:
        throw SolverException(_detailFromBody(response.body));
      case 401:
        throw const SolverException(signInAgainMessage);
      case 422:
        throw const SolverException(
          'The board could not be sent: some tile data is invalid.',
        );
      default:
        throw const SolverException(
          'The attempt could not be scored. Please try again.',
        );
    }
  }

  SolveResult _parseSolveResult(String body, GameState currentState) {
    final decoded = asStringKeyedMap(jsonDecode(body));

    final originalJson = decoded['original_state'];
    final original = originalJson is Map
        ? GameState.fromJson(asStringKeyedMap(originalJson))
        : currentState;

    final optimal = decoded['optimal_state'];
    if (optimal is! Map) {
      throw const FormatException('optimal_state is missing');
    }
    final optimalMap = asStringKeyedMap(optimal);

    final remaining = optimalMap['rack'] ?? optimalMap['remaining_rack'];
    final optimalState = GameState.fromJson({
      'board': optimalMap['board'],
      'rack': remaining,
    });

    return SolveResult(
      originalState: original,
      optimalState: optimalState,
      tilesUsedFromRack:
          (optimalMap['tiles_used_from_rack'] as num?)?.toInt() ?? 0,
      isValid: decoded['is_valid'] == true,
      executionTimeMs: (decoded['execution_time_ms'] as num?)?.toInt() ?? 0,
      solutionSteps: _parseSolutionSteps(optimalMap['solution_steps']),
      alternatives: _parseAlternatives(
        decoded['alternatives'],
        original: original,
        optimal: optimalState,
      ),
      record: SolveRecord.tryParse(decoded['record']),
    );
  }

  /// Like the steps, alternatives are optional: a malformed entry is skipped,
  /// and so is one with the optimal board (Move 1 already shows it).
  List<SolveMove> _parseAlternatives(
    Object? raw, {
    required GameState original,
    required GameState optimal,
  }) {
    if (raw is! List) return const [];
    final seen = {GameStateFingerprint.canonical(optimal.copyWith(rack: []))};
    final moves = <SolveMove>[];
    for (final entry in raw) {
      try {
        final map = asStringKeyedMap(entry);
        final board = GameState.fromJson({'board': map['board'], 'rack': []});
        final key = GameStateFingerprint.canonical(board);
        if (!seen.add(key)) continue;
        final onBoard = {
          for (final set in board.board)
            for (final tile in set.tiles) tile.id,
        };
        final rackJson = map['rack'] ?? map['remaining_rack'];
        final rack = rackJson is List
            ? GameState.fromJson({'board': [], 'rack': rackJson}).rack
            : [
                for (final tile in original.rack)
                  if (!onBoard.contains(tile.id)) tile,
              ];
        moves.add(SolveMove(
          state: board.copyWith(rack: rack),
          tilesUsedFromRack: (map['tiles_used_from_rack'] as num?)?.toInt() ??
              original.rack.length - rack.length,
          score: map['score'] as num?,
          solutionSteps: _parseSolutionSteps(map['solution_steps']),
        ));
      } catch (_) {
        continue;
      }
    }
    return moves;
  }

  /// Steps only power the optional walkthrough, so a missing or malformed
  /// list yields no steps instead of failing the whole solve.
  List<SolutionStep> _parseSolutionSteps(Object? raw) {
    if (raw is! List) return const [];
    try {
      return [
        for (final step in raw) SolutionStep.fromJson(asStringKeyedMap(step)),
      ];
    } catch (_) {
      return const [];
    }
  }

  String _detailFromBody(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic> && decoded['detail'] != null) {
        final detail = decoded['detail'];
        if (detail is String && detail.isNotEmpty) {
          return detail;
        }
        return detail.toString();
      }
    } catch (_) {
      // Fall through to the generic message.
    }
    return _genericError;
  }
}

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/solver_config.dart';
import '../models/json_map.dart';
import '../models/models.dart';
import '../utils/user_messages.dart';
import 'auth_token.dart';

/// User-visible failure from the solver. [message] is always plain text for
/// the player; the technical detail is logged where it is thrown.
class SolverException implements UserFacingException {
  const SolverException(this.message);

  @override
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

  /// The solver itself stops after 3 seconds; the rest covers the network and
  /// a cold Cloud Run start.
  final Duration timeout;

  static const _genericError =
      'The solver could not solve this board. Please try again.';

  /// Posts [currentState] to `/solve`. With [firstMeld] the player has not
  /// opened yet, so the 30-point rule applies (`first_meld` in the request).
  /// With [record] the server also saves the game to history, publishes it
  /// as an Arena challenge and credits the leaderboard ([SolveResult.record]).
  ///
  /// The response has `original_state`, `moves` (up to 5, best first, each
  /// with `id`, `tiles_used_from_rack`, `value_sum`, `board`,
  /// `remaining_rack`, `solution_steps`), `moves_count`, `timed_out`,
  /// `is_valid` and `execution_time_ms`. An empty `moves` is a normal answer.
  Future<SolveResult> solveBoard(
    GameState currentState, {
    bool firstMeld = false,
    bool record = false,
  }) async {
    // An empty set is no move: it never goes to the solver.
    if (currentState.board.any((set) => set.isEmpty)) {
      currentState = currentState.copyWith(board: [
        for (final set in currentState.board)
          if (set.isNotEmpty) set,
      ]);
    }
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
    } on TimeoutException catch (error, stack) {
      logError('Solve: no answer from $_solveUrl within ${timeout.inSeconds} s',
          error, stack);
      throw const SolverException(UserMessages.network);
    } catch (error, stack) {
      logError('Solve: could not reach $_solveUrl', error, stack);
      throw const SolverException(UserMessages.network);
    }

    switch (response.statusCode) {
      case 200:
        try {
          return _parseSolveResult(response.body, currentState);
        } catch (error, stack) {
          logError('Solve: unreadable answer', error, stack);
          logHttpError('Solve', _solveUrl, response);
          throw const SolverException(UserMessages.ourSide);
        }
      case 400:
        throw SolverException(plainServerReason(
          _detailFromBody(response.body),
          where: 'Solve',
        ));
      case 401:
        throw const SolverException(signInAgainMessage);
      default:
        // 422 (the app sent a malformed board), 503 (storage down), 5xx.
        logHttpError('Solve', _solveUrl, response);
        throw SolverException(userMessageForStatus(response.statusCode));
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
    } on TimeoutException catch (error, stack) {
      logError(
          'Arena submit: no answer from $_arenaSubmitUrl within '
          '${timeout.inSeconds} s',
          error,
          stack);
      throw const SolverException(UserMessages.network);
    } catch (error, stack) {
      logError('Arena submit: could not reach $_arenaSubmitUrl', error, stack);
      throw const SolverException(UserMessages.network);
    }

    switch (response.statusCode) {
      case 200:
        try {
          return ArenaAttemptResult.fromJson(
            asStringKeyedMap(jsonDecode(response.body)),
          );
        } catch (error, stack) {
          logError('Arena submit: unreadable answer', error, stack);
          logHttpError('Arena submit', _arenaSubmitUrl, response);
          throw const SolverException(UserMessages.ourSide);
        }
      case 400:
        throw SolverException(plainServerReason(
          _detailFromBody(response.body),
          where: 'Arena submit',
        ));
      case 401:
        throw const SolverException(signInAgainMessage);
      case 404:
        logHttpError('Arena submit', _arenaSubmitUrl, response);
        throw const SolverException(UserMessages.challengeGone);
      default:
        // 422 (the app sent a malformed board), 503 (storage down), 5xx.
        logHttpError('Arena submit', _arenaSubmitUrl, response);
        throw SolverException(userMessageForStatus(response.statusCode));
    }
  }

  SolveResult _parseSolveResult(String body, GameState currentState) {
    final decoded = asStringKeyedMap(jsonDecode(body));

    final originalJson = decoded['original_state'];
    final original = originalJson is Map
        ? GameState.fromJson(asStringKeyedMap(originalJson))
        : currentState;

    // An empty list is a normal answer (no move, or no move found in time).
    // A missing list is not: the app cannot tell what the solver found.
    final movesJson = decoded['moves'];
    if (movesJson is! List) {
      throw const FormatException('moves is missing');
    }

    return SolveResult(
      originalState: original,
      // The backend sends the moves best first; the order is kept.
      moves: [for (final entry in movesJson) _parseMove(entry)],
      timedOut: decoded['timed_out'] == true,
      isValid: decoded['is_valid'] == true,
      executionTimeMs: (decoded['execution_time_ms'] as num?)?.toInt() ?? 0,
      record: SolveRecord.tryParse(decoded['record']),
    );
  }

  /// One entry of `moves`. A broken entry fails the whole answer (the caller
  /// turns it into a readable error): dropping it would shift the ranks.
  SolveMove _parseMove(Object? entry) {
    final map = asStringKeyedMap(entry);
    return SolveMove(
      id: (map['id'] as num).toInt(),
      state: GameState.fromJson({
        'board': map['board'],
        'rack': map['remaining_rack'],
      }),
      tilesUsedFromRack: (map['tiles_used_from_rack'] as num).toInt(),
      valueSum: (map['value_sum'] as num).toInt(),
      solutionSteps: _parseSolutionSteps(map['solution_steps']),
    );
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

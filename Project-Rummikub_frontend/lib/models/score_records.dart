import 'json_map.dart';

/// What `/solve` with `record: true` stored on the server: the history entry
/// and the Arena challenge the board was published as (null when the move
/// placed nothing). Solving does not count toward the leaderboard.
class SolveRecord {
  const SolveRecord({
    required this.historyId,
    required this.challengeId,
  });

  factory SolveRecord.fromJson(Map<String, dynamic> json) => SolveRecord(
        historyId: json['history_id'] as String,
        challengeId: json['challenge_id'] as String?,
      );

  /// Null when [raw] is missing (a request that did not record) or malformed.
  static SolveRecord? tryParse(Object? raw) {
    if (raw is! Map) return null;
    try {
      return SolveRecord.fromJson(asStringKeyedMap(raw));
    } catch (_) {
      return null;
    }
  }

  final String historyId;
  final String? challengeId;
}

/// The server's verdict on an Arena attempt (`/arena/submit`).
class ArenaAttemptResult {
  const ArenaAttemptResult({
    required this.attemptId,
    required this.challengeId,
    required this.tilesPlaced,
    required this.algorithmScore,
    required this.score,
    required this.beatAlgorithm,
    required this.previousBest,
    required this.pointsAdded,
    required this.tilesBeatingAlgorithm,
    this.practice = false,
  });

  factory ArenaAttemptResult.fromJson(Map<String, dynamic> json) =>
      ArenaAttemptResult(
        attemptId: json['attempt_id'] as String,
        challengeId: json['challenge_id'] as String,
        tilesPlaced: (json['tiles_placed'] as num).toInt(),
        algorithmScore: (json['algorithm_score'] as num).toInt(),
        score: (json['score'] as num).toInt(),
        beatAlgorithm: json['beat_algorithm'] == true,
        previousBest: (json['previous_best'] as num).toInt(),
        pointsAdded: (json['points_added'] as num).toInt(),
        tilesBeatingAlgorithm: (json['tiles_beating_algorithm'] as num).toInt(),
        practice: json['practice'] == true,
      );

  final String attemptId;
  final String challengeId;

  /// Rack tiles the player put on the board.
  final int tilesPlaced;
  final int algorithmScore;

  /// `tilesPlaced - algorithmScore`: above 0 beats the algorithm.
  final int score;
  final bool beatAlgorithm;

  /// The most tiles the player placed in an earlier win on this challenge
  /// (0 without one).
  final int previousBest;

  /// Added to the leaderboard: only a win counts, and only beyond the
  /// player's earlier best win on this challenge.
  final int pointsAdded;

  /// The player's leaderboard total after this attempt: tiles placed in
  /// challenges where they beat the algorithm.
  final int tilesBeatingAlgorithm;

  /// The player solved this position with Solve, so it counts nothing.
  final bool practice;
}

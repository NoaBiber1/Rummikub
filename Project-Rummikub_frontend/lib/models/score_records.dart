import 'json_map.dart';

/// What `/solve` with `record: true` stored on the server: the history entry,
/// the Arena challenge the board was published as (null when the move placed
/// nothing), and the leaderboard change.
class SolveRecord {
  const SolveRecord({
    required this.historyId,
    required this.challengeId,
    required this.pointsAdded,
    required this.totalTilesDropped,
  });

  factory SolveRecord.fromJson(Map<String, dynamic> json) => SolveRecord(
        historyId: json['history_id'] as String,
        challengeId: json['challenge_id'] as String?,
        pointsAdded: (json['points_added'] as num).toInt(),
        totalTilesDropped: (json['total_tiles_dropped'] as num).toInt(),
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
  final int pointsAdded;
  final int totalTilesDropped;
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
    required this.totalTilesDropped,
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
        totalTilesDropped: (json['total_tiles_dropped'] as num).toInt(),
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

  /// The player's best on this challenge before this attempt.
  final int previousBest;

  /// Added to the leaderboard: only a new best counts.
  final int pointsAdded;
  final int totalTilesDropped;

  /// The player solved this position with Solve, so it counts nothing.
  final bool practice;
}

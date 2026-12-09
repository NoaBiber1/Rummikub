import 'game_state.dart';
import 'score_records.dart';
import 'solution_step.dart';

/// One move the solver offers: the position after it and how to get there.
///
/// In the `/solve` response this is one entry of `moves`:
/// `{id, tiles_used_from_rack, value_sum, board, remaining_rack,
/// solution_steps}`.
class SolveMove {
  const SolveMove({
    this.id = 1,
    required this.state,
    required this.tilesUsedFromRack,
    this.valueSum = 0,
    this.solutionSteps = const [],
  });

  /// The move's rank among the moves of one solve: 1 is the best move.
  final int id;

  /// Board and rack after the move (`board` and `remaining_rack`).
  final GameState state;

  /// How many rack tiles the move plays.
  final int tilesUsedFromRack;

  /// Sum of the values of the rack tiles played; a joker counts 30.
  ///
  /// [id] and [valueSum] keep their defaults for a single move that did not
  /// come from `/solve` (a challenge attempt, a game opened from history).
  /// Such a move is never listed in the solutions sidebar.
  final int valueSum;

  /// Step-by-step walkthrough; may be empty.
  final List<SolutionStep> solutionSteps;
}

/// The answer of `/solve`, as the Python backend sends it:
/// `{original_state, moves, moves_count, timed_out, is_valid,
/// execution_time_ms, record}`.
class SolveResult {
  const SolveResult({
    required this.originalState,
    required this.moves,
    required this.timedOut,
    required this.isValid,
    required this.executionTimeMs,
    this.record,
  });

  final GameState originalState;

  /// Up to 5 moves, best first. Empty when no tile can be played, or when
  /// the search ran out of time before it found a move ([timedOut] tells the
  /// two apart). `moves_count` is not kept: it is `moves.length`.
  final List<SolveMove> moves;

  /// The search stopped at its time limit, so the result may be incomplete:
  /// there may be more moves, or better ones, than the ones in [moves].
  final bool timedOut;

  final bool isValid;

  /// How long the backend took to find all the moves.
  final int executionTimeMs;

  /// What the server saved, when the solve was sent with `record: true`.
  /// Null without `record`, when storage was unavailable, or after a
  /// time-out that found no move (nothing is saved then).
  final SolveRecord? record;

  /// The top-ranked move, or null when there is none.
  SolveMove? get bestMove => moves.isEmpty ? null : moves.first;
}

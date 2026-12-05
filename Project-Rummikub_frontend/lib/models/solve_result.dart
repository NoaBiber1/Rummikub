import 'game_state.dart';
import 'score_records.dart';
import 'solution_step.dart';

/// One move the solver offers: the position after it and how to get there.
class SolveMove {
  const SolveMove({
    required this.state,
    required this.tilesUsedFromRack,
    this.score,
    this.solutionSteps = const [],
  });

  /// Board and rack after the move.
  final GameState state;
  final int tilesUsedFromRack;

  /// Ranking score from the backend (tiles placed first, then their points);
  /// null for the optimal move of a backend that does not rank.
  final num? score;
  final List<SolutionStep> solutionSteps;
}

/// Solver API contract. Frozen with the Python backend:
/// `optimal_state.board`, `tiles_used_from_rack`, `remaining_rack`.
/// `optimal_state.solution_steps` is additive and may be missing.
/// `alternatives` (`[{board, tiles_used_from_rack, score, solution_steps}]`,
/// best first) is additive too: without it [moves] holds just the optimum.
class SolveResult {
  const SolveResult({
    required this.originalState,
    required this.optimalState,
    required this.tilesUsedFromRack,
    required this.isValid,
    required this.executionTimeMs,
    this.solutionSteps = const [],
    this.alternatives = const [],
    this.record,
  });

  final GameState originalState;
  final GameState optimalState;
  final int tilesUsedFromRack;
  final bool isValid;
  final int executionTimeMs;
  final List<SolutionStep> solutionSteps;

  /// Ranked moves other than the optimum (an entry with the optimal board is
  /// dropped when parsed).
  final List<SolveMove> alternatives;

  /// What the server saved, when the solve was sent with `record: true`.
  final SolveRecord? record;

  /// Move 1 is the optimum, then the alternatives in the backend's order.
  List<SolveMove> get moves => [
        SolveMove(
          state: optimalState,
          tilesUsedFromRack: tilesUsedFromRack,
          score: null,
          solutionSteps: solutionSteps,
        ),
        ...alternatives,
      ];
}

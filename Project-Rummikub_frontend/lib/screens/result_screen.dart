import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/game_provider.dart';
import '../services/firebase_service.dart';
import '../widgets/rummikub_tiles.dart';
import '../widgets/solution_steps_viewer.dart';

/// Shows before vs after. Saves history + global moves unless [readOnly].
///
/// With [alternatives] the solver's ranked moves are offered as Move 1 (the
/// optimum, which is what gets saved), Move 2, ...; each shows its own
/// placed tiles, walkthrough and board.
class ResultScreen extends StatefulWidget {
  const ResultScreen({
    super.key,
    required this.beforeState,
    required this.afterState,
    required this.tilesDropped,
    this.executionTimeMs,
    this.algorithmScore,
    this.challengeId,
    this.algorithmAfterState,
    this.relativeScore,
    this.solutionSteps = const [],
    this.alternatives = const [],
    this.readOnly = false,
    this.firstMeld = false,
    this.firebaseService,
  });

  final GameState beforeState;
  final GameState afterState;
  final int tilesDropped;

  /// Solver time reported by `/solve`; null for arena attempts and history.
  final int? executionTimeMs;
  final int? algorithmScore;

  /// When set, this is a human arena attempt (not a solver publish).
  final String? challengeId;

  /// Solver output for this puzzle, shown after a community attempt.
  final GameState? algorithmAfterState;

  /// Backend score of a community attempt: tiles placed minus the algorithm's.
  final int? relativeScore;

  /// Step-by-step moves from `/solve`; the walkthrough is hidden when empty.
  final List<SolutionStep> solutionSteps;

  /// Ranked moves after the optimum, best first (from `/solve`).
  final List<SolveMove> alternatives;
  final bool readOnly;

  /// Solved as the player's first meld (the 30-point rule).
  final bool firstMeld;

  /// Test seam; defaults to the Firestore-backed service.
  final FirebaseService? firebaseService;

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  String? _saveError;
  bool _saved = false;
  int _selected = 0;

  late final List<SolveMove> _moves = [
    SolveMove(
      state: widget.afterState,
      tilesUsedFromRack: widget.tilesDropped,
      solutionSteps: widget.solutionSteps,
    ),
    ...widget.alternatives,
  ];

  SolveMove get _move => _moves[_selected];

  /// The game continues from the move the player picked.
  bool get _followsGame => !widget.readOnly && widget.challengeId == null;

  void _select(int index) {
    setState(() => _selected = index);
    if (_followsGame && _saved) {
      context.read<GameProvider>().updateGameState(_move.state);
    }
  }

  /// Rack tiles that ended up on the board, in rack order.
  List<Tile> get _placedFromRack {
    final afterRack = _move.state.rack.map((t) => t.id).toSet();
    return widget.beforeState.rack
        .where((tile) => !afterRack.contains(tile.id))
        .toList();
  }

  @override
  void initState() {
    super.initState();
    if (!widget.readOnly) {
      _save();
    }
  }

  Future<void> _save() async {
    try {
      final firebase = widget.firebaseService ?? FirebaseService();
      final challengeId = widget.challengeId;
      if (challengeId != null) {
        await firebase.saveArenaAttempt(
          challengeId: challengeId,
          beforeState: widget.beforeState,
          afterState: widget.afterState,
          tilesDropped: widget.tilesDropped,
          algorithmScore: widget.algorithmScore ?? 0,
        );
      } else {
        await firebase.saveSolverSolution(
          beforeState: widget.beforeState,
          afterState: widget.afterState,
          tilesDropped: widget.tilesDropped,
          solutionSteps: widget.solutionSteps,
          firstMeld: widget.firstMeld,
        );
      }
      if (mounted) {
        context.read<GameProvider>().updateGameState(
              _followsGame ? _move.state : widget.afterState,
            );
        setState(() => _saved = true);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _saveError = _readable(error));
      }
    }
  }

  static String _readable(Object error) {
    final text = error.toString();
    const prefix = 'Exception: ';
    return text.startsWith(prefix) ? text.substring(prefix.length) : text;
  }

  String get _headline {
    final tilesDropped = _move.tilesUsedFromRack;
    if (_move.state.isRackEmpty && tilesDropped > 0) {
      return 'You Won! Rack is empty.';
    }
    if (widget.algorithmScore != null) {
      final target = widget.algorithmScore!;
      if (widget.tilesDropped >= target) {
        return widget.tilesDropped > target
            ? 'You beat the algorithm!'
            : 'You matched the algorithm.';
      }
      return 'Under the algorithm score.';
    }
    if (tilesDropped == 0) {
      return 'No legal move this turn.';
    }
    return _moves.length > 1 ? 'Move ${_selected + 1}' : 'Solution';
  }

  static String _formatScore(num score) => score == score.roundToDouble()
      ? '${score.round()}'
      : score.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final placed = _placedFromRack;
    final moved = placed.map((tile) => tile.id).toSet();
    final algorithmScore = widget.algorithmScore;
    final executionTimeMs = widget.executionTimeMs;
    final move = _move;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.readOnly ? 'Game details' : 'Result'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            _headline,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          if (_moves.length > 1) ...[
            const SizedBox(height: 12),
            Wrap(
              key: const ValueKey('move-choices'),
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < _moves.length; i++)
                  ChoiceChip(
                    key: ValueKey('move-$i'),
                    selected: i == _selected,
                    onSelected: (_) => _select(i),
                    label: Text(
                      'Move ${i + 1} · ${_moves[i].tilesUsedFromRack} '
                      'tile${_moves[i].tilesUsedFromRack == 1 ? '' : 's'}'
                      '${_moves[i].score == null ? '' : ' · score ${_formatScore(_moves[i].score!)}'}',
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Text('Tiles dropped from rack: ${move.tilesUsedFromRack}'),
          if (executionTimeMs != null) Text('Solved in $executionTimeMs ms'),
          if (algorithmScore != null) Text('Algorithm score: $algorithmScore'),
          if (widget.relativeScore != null)
            Text(
              'Score vs algorithm: ${widget.relativeScore! > 0 ? '+' : ''}'
              '${widget.relativeScore}',
              key: const ValueKey('relative-score'),
            ),
          if (!widget.readOnly && !_saved && _saveError == null)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Saving to history...'),
            ),
          if (!widget.readOnly && _saved)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                widget.challengeId != null
                    ? 'Saved to history.'
                    : 'Saved to history and published to community challenges.',
              ),
            ),
          if (_saveError != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Could not save: $_saveError',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          const SizedBox(height: 24),
          Text('Placed from your rack', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          if (placed.isEmpty)
            Text(
              move.tilesUsedFromRack == 0 && widget.algorithmScore == null
                  ? widget.firstMeld
                      ? 'Your rack has no new sets worth 30 points yet. '
                          'Keep your tiles and draw one.'
                      : 'None of your tiles fit on the board. Keep them and draw a tile.'
                  : 'No rack tiles were placed.',
              style: theme.textTheme.bodyMedium,
            )
          else
            Wrap(
              key: const ValueKey('placed-from-rack'),
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final tile in placed)
                  TileView(tile: tile, highlighted: true),
              ],
            ),
          if (move.solutionSteps.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text('How to get there', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            // A new viewer per move, so it starts at that move's first step.
            KeyedSubtree(
              key: ValueKey('steps-of-move-$_selected'),
              child: SolutionStepsViewer(
                key: const ValueKey('solution-steps'),
                steps: move.solutionSteps,
              ),
            ),
          ],
          const SizedBox(height: 24),
          Text('After', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            moved.isEmpty
                ? 'The board is unchanged.'
                : 'Highlighted tiles came from your rack.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          GameBoardView(
            gameState: move.state,
            highlightedTileIds: moved,
          ),
          const SizedBox(height: 32),
          Text('Before', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          GameBoardView(gameState: widget.beforeState),
          if (widget.algorithmAfterState != null) ...[
            const SizedBox(height: 32),
            Text(
              'Algorithm solution',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              'The board after the solver move (${widget.algorithmScore ?? 0} tiles dropped).',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            GameBoardView(gameState: widget.algorithmAfterState!),
          ],
        ],
      ),
    );
  }
}

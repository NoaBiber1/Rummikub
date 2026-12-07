import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/game_provider.dart';
import '../services/firebase_service.dart';
import '../widgets/rummikub_tiles.dart';
import '../widgets/solution_steps_viewer.dart';
import '../widgets/table_page.dart';
import '../widgets/tabletop.dart';

/// Where a player goes from a challenge's result: the screen pops with it.
enum ChallengeNext { tryAgain, moreChallenges }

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

  /// A challenge attempt on a position the player solved with Solve: saved,
  /// but not counted toward the leaderboard.
  bool _practice = false;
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
        final counted = await firebase.saveArenaAttempt(
          challengeId: challengeId,
          beforeState: widget.beforeState,
          afterState: widget.afterState,
          tilesDropped: widget.tilesDropped,
          algorithmScore: widget.algorithmScore ?? 0,
          algorithmAfterState: widget.algorithmAfterState,
          firstMeld: widget.firstMeld,
        );
        _practice = !counted;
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
    // A challenge is judged against the algorithm, even when the rack empties.
    if (widget.algorithmScore != null) {
      final target = widget.algorithmScore!;
      final missing = target - widget.tilesDropped;
      if (missing < 0) return 'You beat the algorithm!';
      if (missing == 0) return 'You matched the algorithm!';
      return 'The algorithm placed $missing more '
          'tile${missing == 1 ? '' : 's'}.';
    }
    if (_move.state.isRackEmpty && tilesDropped > 0) {
      return 'You Won! Rack is empty.';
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
    final placed = _placedFromRack;
    final moved = placed.map((tile) => tile.id).toSet();
    final algorithmScore = widget.algorithmScore;
    final executionTimeMs = widget.executionTimeMs;
    final move = _move;
    const gap = SizedBox(height: 12);
    const muted = TextStyle(color: TableColors.muted);

    return TablePage(
      title: widget.readOnly ? 'Game details' : 'Result',
      builder: (context, padding) => ListView(
        padding: padding,
        children: [
          TableSheet(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _headline,
                  style: const TextStyle(
                    color: TableColors.ink,
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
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
                          backgroundColor: TableColors.cream,
                          selectedColor: TablePill.gold,
                          side: const BorderSide(
                            color: TableColors.fieldBorder,
                          ),
                          labelStyle: const TextStyle(
                            color: TableColors.ink,
                            fontWeight: FontWeight.w600,
                          ),
                          label: Text(
                            'Move ${i + 1} · ${_moves[i].tilesUsedFromRack} '
                            'tile${_moves[i].tilesUsedFromRack == 1 ? '' : 's'}'
                            '${_moves[i].score == null ? '' : ' · score ${_formatScore(_moves[i].score!)}'}',
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TablePill(
                      'Tiles dropped from rack: ${move.tilesUsedFromRack}',
                      icon: Icons.south_east,
                      background: move.tilesUsedFromRack > 0
                          ? TablePill.gold
                          : TableColors.tan,
                    ),
                    if (widget.firstMeld)
                      const TablePill(
                        'First meld · 30+ points',
                        key: ValueKey('first-meld-pill'),
                        icon: Icons.flag_outlined,
                      ),
                    if (executionTimeMs != null)
                      TablePill(
                        'Solved in $executionTimeMs ms',
                        icon: Icons.timer_outlined,
                      ),
                    if (algorithmScore != null)
                      TablePill(
                        'Algorithm score: $algorithmScore',
                        icon: Icons.smart_toy_outlined,
                      ),
                    if (widget.relativeScore != null)
                      TablePill(
                        'Score vs algorithm: '
                        '${widget.relativeScore! > 0 ? '+' : ''}'
                        '${widget.relativeScore}',
                        key: const ValueKey('relative-score'),
                        icon: Icons.compare_arrows,
                      ),
                  ],
                ),
                if (!widget.readOnly && !_saved && _saveError == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 10),
                    child: Text('Saving to history...', style: muted),
                  ),
                if (!widget.readOnly && _saved)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.cloud_done_outlined,
                          size: 16,
                          color: TableColors.muted,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            widget.challengeId != null
                                ? _practice
                                    ? 'Saved to history. You solved this '
                                        'position with Solve, so it does not '
                                        'count toward the leaderboard.'
                                    : 'Saved to history.'
                                : widget.tilesDropped > 0
                                    ? 'Saved to history and published to '
                                        'community challenges.'
                                    : 'Saved to history.',
                            key: const ValueKey('save-note'),
                            style: muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_saveError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      'Could not save: $_saveError',
                      style: const TextStyle(color: Color(0xFFB3261E)),
                    ),
                  ),
                if (!widget.readOnly && widget.challengeId != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          key: const ValueKey('more-challenges'),
                          onPressed: () => Navigator.pop(
                              context, ChallengeNext.moreChallenges),
                          icon: const Icon(Icons.extension_outlined),
                          label: const Text('More challenges'),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('try-again'),
                          onPressed: () =>
                              Navigator.pop(context, ChallengeNext.tryAgain),
                          icon: const Icon(Icons.restart_alt),
                          label: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          gap,
          TableSheet(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SheetTitle('Placed from your rack'),
                if (placed.isEmpty)
                  Text(
                    move.tilesUsedFromRack == 0 && widget.algorithmScore == null
                        ? widget.firstMeld
                            ? 'Your rack has no new sets worth 30 points '
                                'yet. Keep your tiles and draw one.'
                                '${widget.readOnly ? '' : ' Already opened? '
                                    'Turn off First meld and solve again.'}'
                            : 'None of your tiles fit on the board. Keep '
                                'them and draw a tile.'
                        : 'No rack tiles were placed.',
                    style: const TextStyle(color: TableColors.ink),
                  )
                else
                  Wrap(
                    key: const ValueKey('placed-from-rack'),
                    spacing: 4,
                    runSpacing: 6,
                    children: [
                      for (final tile in placed)
                        TileView(
                          tile: tile,
                          look: TileLook.flat,
                          highlighted: true,
                        ),
                    ],
                  ),
              ],
            ),
          ),
          if (move.solutionSteps.isNotEmpty) ...[
            gap,
            TableSheet(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SheetTitle('How to get there'),
                  // A new viewer per move, so it starts at that move's first
                  // step.
                  KeyedSubtree(
                    key: ValueKey('steps-of-move-$_selected'),
                    child: SolutionStepsViewer(
                      key: const ValueKey('solution-steps'),
                      steps: move.solutionSteps,
                    ),
                  ),
                ],
              ),
            ),
          ],
          gap,
          TableSheet(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SheetTitle(
                  'After',
                  note: moved.isEmpty
                      ? 'The board is unchanged.'
                      : 'Highlighted tiles came from your rack.',
                ),
                GameBoardView(
                  gameState: move.state,
                  highlightedTileIds: moved,
                ),
              ],
            ),
          ),
          gap,
          TableSheet(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SheetTitle('Before'),
                GameBoardView(gameState: widget.beforeState),
              ],
            ),
          ),
          if (widget.algorithmAfterState != null) ...[
            gap,
            TableSheet(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SheetTitle(
                    'Algorithm solution',
                    note: 'The board after the solver move '
                        '(${widget.algorithmScore ?? 0} tiles dropped).',
                  ),
                  GameBoardView(gameState: widget.algorithmAfterState!),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

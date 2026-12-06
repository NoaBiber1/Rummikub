import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../logic/set_labels.dart';
import '../models/models.dart';
import '../providers/game_provider.dart';
import '../services/api_service.dart';
import '../widgets/rummikub_tiles.dart';
import '../widgets/solution_steps_viewer.dart';
import '../widgets/table_page.dart';
import '../widgets/tabletop.dart';

/// Shows before vs after.
///
/// A solve was already saved by the server (`/solve` with `record: true`,
/// passed in as [solveRecord]). A challenge attempt is sent to the server's
/// `/arena/submit` when the screen opens, unless [readOnly]: the server scores
/// it and saves it, and only its answer counts.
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
    this.solveRecord,
    this.api,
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

  /// What the server saved for this solve; null for challenge attempts and
  /// history.
  final SolveRecord? solveRecord;

  /// Test seam; defaults to the [GameProvider]'s.
  final ApiService? api;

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

  /// "Set 2" or "New set 1" for every set of the picked move: its steps and
  /// both boards use the same names.
  Map<String, String> get _setLabels =>
      solveSetLabels(widget.beforeState, _move.state);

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

  /// The server's verdict on this challenge attempt, once it answered.
  ArenaAttemptResult? _arenaResult;

  @override
  void initState() {
    super.initState();
    if (widget.readOnly) return;
    if (widget.challengeId != null) {
      _submitAttempt();
    } else if (widget.solveRecord != null) {
      _saved = true;
    } else {
      _saveError = 'the server did not record this game.';
    }
  }

  Future<void> _submitAttempt() async {
    try {
      final api = widget.api ?? context.read<GameProvider>().api;
      final result = await api.submitArenaAttempt(
        challengeId: widget.challengeId!,
        board: widget.afterState.board,
      );
      if (mounted) {
        context.read<GameProvider>().updateGameState(widget.afterState);
        setState(() {
          _arenaResult = result;
          _practice = result.practice;
          _saved = true;
        });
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

  /// What the server saved, and what it added to the leaderboard.
  String get _saveNote {
    final arena = _arenaResult;
    final points = arena?.pointsAdded ?? widget.solveRecord?.pointsAdded ?? 0;
    final leaderboard = points > 0 ? ' +$points on the leaderboard.' : '';
    if (widget.challengeId != null) {
      if (_practice) {
        return 'Saved to history. You solved this position with Solve, so it '
            'does not count toward the leaderboard.';
      }
      return 'Saved to history.$leaderboard';
    }
    if (widget.solveRecord?.challengeId != null) {
      return 'Saved to history and published to community challenges.'
          '$leaderboard';
    }
    return 'Saved to history.$leaderboard';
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
                            _saveNote,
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
                      setLabels: _setLabels,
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
                  setLabels: _setLabels,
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
                GameBoardView(
                  gameState: widget.beforeState,
                  setLabels: _setLabels,
                ),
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

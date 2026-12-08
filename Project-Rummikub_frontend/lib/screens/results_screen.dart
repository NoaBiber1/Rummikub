import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/game_provider.dart';
import '../services/firebase_service.dart';
import '../widgets/rummikub_tiles.dart';
import '../widgets/solution_steps_viewer.dart';
import '../widgets/solutions_sidebar.dart';
import '../widgets/table_page.dart';
import '../widgets/tabletop.dart';

/// Shows the outcome of a turn: before vs after. It is used in three ways.
///
/// 1. After Solve: [moves] holds the solver's ranked moves (0 to 5, best
///    first). A sidebar lists them with the status of the solve, and the
///    selected one is shown in full. Move 1 is what gets saved.
/// 2. After a community-challenge attempt ([challengeId] is set): [moves]
///    holds the player's own board as its single move.
/// 3. From history ([readOnly]): [moves] holds the saved move. Nothing is
///    saved again.
///
/// Only the first way has the sidebar.
class ResultsScreen extends StatefulWidget {
  const ResultsScreen({
    super.key,
    required this.beforeState,
    required this.moves,
    this.timedOut = false,
    this.executionTimeMs,
    this.algorithmScore,
    this.challengeId,
    this.algorithmAfterState,
    this.relativeScore,
    this.readOnly = false,
    this.firstMeld = false,
    this.firebaseService,
  });

  final GameState beforeState;

  /// The moves to show, best first. May be empty after Solve: no tile can be
  /// played, or (with [timedOut]) no move was found in time.
  final List<SolveMove> moves;

  /// The solve stopped at its time limit, so [moves] may be incomplete.
  final bool timedOut;

  /// Solver time reported by `/solve`; null for arena attempts and history.
  final int? executionTimeMs;
  final int? algorithmScore;

  /// When set, this is a human arena attempt (not a solver publish).
  final String? challengeId;

  /// Solver output for this puzzle, shown after a community attempt.
  final GameState? algorithmAfterState;

  /// Backend score of a community attempt: tiles placed minus the algorithm's.
  final int? relativeScore;
  final bool readOnly;

  /// Solved as the player's first meld (the 30-point rule).
  final bool firstMeld;

  /// Test seam; defaults to the Firestore-backed service.
  final FirebaseService? firebaseService;

  @override
  State<ResultsScreen> createState() => _ResultsScreenState();
}

class _ResultsScreenState extends State<ResultsScreen> {
  /// From this width up the solutions are a sidebar on the left; below it
  /// (a phone) they are a strip pinned above the solution.
  static const _wideLayoutWidth = 700.0;
  static const _sidebarWidth = 240.0;
  static const _errorColor = Color(0xFFB3261E);

  String? _saveError;
  bool _saved = false;

  /// A challenge attempt on a position the player solved with Solve: saved,
  /// but not counted toward the leaderboard.
  bool _practice = false;

  /// Index in `widget.moves` of the move that is shown in full.
  int _selected = 0;

  /// The top-ranked move: the one that is saved. Null when there is none.
  SolveMove? get _best => widget.moves.isEmpty ? null : widget.moves.first;

  /// The move that is shown in full. Null when there is none.
  SolveMove? get _move => widget.moves.isEmpty ? null : widget.moves[_selected];

  /// A fresh solve: it has the sidebar, and the game continues from the move
  /// the player picked.
  bool get _isSolve => !widget.readOnly && widget.challengeId == null;

  /// History is not saved again. A time-out that found no move is not saved
  /// either: there is no solution to record.
  bool get _saves =>
      !widget.readOnly && !(widget.timedOut && widget.moves.isEmpty);

  void _select(int index) {
    setState(() => _selected = index);
    final move = _move;
    if (_isSolve && move != null) {
      context.read<GameProvider>().updateGameState(move.state);
    }
  }

  /// Rack tiles that [move] put on the board, in rack order.
  List<Tile> _placedFromRack(SolveMove move) {
    final afterRack = move.state.rack.map((t) => t.id).toSet();
    return widget.beforeState.rack
        .where((tile) => !afterRack.contains(tile.id))
        .toList();
  }

  @override
  void initState() {
    super.initState();
    if (_saves) {
      _save();
    }
  }

  Future<void> _save() async {
    // What is saved is always the best move, whichever one is on screen.
    // With no move the position stays as it was and no tile was dropped.
    final best = _best;
    final afterState = best?.state ?? widget.beforeState;
    final tilesDropped = best?.tilesUsedFromRack ?? 0;
    try {
      final firebase = widget.firebaseService ?? FirebaseService();
      final challengeId = widget.challengeId;
      if (challengeId != null) {
        final counted = await firebase.saveArenaAttempt(
          challengeId: challengeId,
          beforeState: widget.beforeState,
          afterState: afterState,
          tilesDropped: tilesDropped,
          algorithmScore: widget.algorithmScore ?? 0,
          algorithmAfterState: widget.algorithmAfterState,
          firstMeld: widget.firstMeld,
        );
        _practice = !counted;
      } else {
        await firebase.saveSolverSolution(
          beforeState: widget.beforeState,
          afterState: afterState,
          tilesDropped: tilesDropped,
          solutionSteps: best?.solutionSteps ?? const [],
          firstMeld: widget.firstMeld,
          timedOut: widget.timedOut,
        );
      }
      if (mounted) {
        // The game goes on from the move on screen (the player may have
        // picked another one while the save was running).
        final shown = _move;
        if (shown != null) {
          context.read<GameProvider>().updateGameState(shown.state);
        }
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

  String _headline(SolveMove move) {
    final tilesDropped = move.tilesUsedFromRack;
    // A challenge is judged against the algorithm, even when the rack empties.
    if (widget.algorithmScore != null) {
      final target = widget.algorithmScore!;
      final missing = target - tilesDropped;
      if (missing < 0) return 'You beat the algorithm!';
      if (missing == 0) return 'You matched the algorithm!';
      return 'The algorithm placed $missing more '
          'tile${missing == 1 ? '' : 's'}.';
    }
    if (move.state.isRackEmpty && tilesDropped > 0) {
      return 'You Won! Rack is empty.';
    }
    // A game from history that was saved with no move.
    if (tilesDropped == 0) {
      return 'No legal move this turn.';
    }
    return widget.moves.length > 1 ? 'Solution ${move.id}' : 'Solution';
  }

  /// What to tell a player who has no move: draw a tile.
  String get _noMoveAdvice => widget.firstMeld
      ? 'Your rack has no new sets worth 30 points '
          'yet. Keep your tiles and draw one.'
          '${widget.readOnly ? '' : ' Already opened? '
              'Turn off First meld and solve again.'}'
      : 'None of your tiles fit on the board. Keep '
          'them and draw a tile.';

  @override
  Widget build(BuildContext context) {
    final move = _move;
    final sheets = move == null ? _emptySheets() : _moveSheets(move);

    return TablePage(
      title: widget.readOnly ? 'Game details' : 'Results',
      // With the sidebar the page uses the whole width, so the sidebar is at
      // the window's left edge. The solution itself keeps its usual width.
      maxWidth: _isSolve ? double.infinity : TablePage.maxContentWidth,
      builder: (context, padding) {
        if (!_isSolve) {
          return ListView(padding: padding, children: sheets);
        }
        return LayoutBuilder(
          builder: (context, constraints) => _withSidebar(
            wide: constraints.maxWidth >= _wideLayoutWidth,
            padding: padding,
            sheets: sheets,
          ),
        );
      },
    );
  }

  /// The solutions list next to the solution: a sidebar on the left when
  /// [wide], else a strip on top. Either way it stays in place while the
  /// solution scrolls.
  Widget _withSidebar({
    required bool wide,
    required EdgeInsets padding,
    required List<Widget> sheets,
  }) {
    final sidebar = SolutionsSidebar(
      moves: widget.moves,
      selected: _selected,
      onSelect: _select,
      timedOut: widget.timedOut,
      executionTimeMs: widget.executionTimeMs ?? 0,
      horizontal: !wide,
    );
    // Half of the gap between the sidebar and the solution. Each side keeps
    // its half as padding, so the sheets' shadows are not cut off.
    const halfGap = 8.0;

    // One Flex for both layouts (a row or a column): turning a phone keeps
    // the solution's scroll position and the walkthrough's current step.
    return Flex(
      direction: wide ? Axis.horizontal : Axis.vertical,
      crossAxisAlignment:
          wide ? CrossAxisAlignment.start : CrossAxisAlignment.stretch,
      children: [
        if (wide)
          SizedBox(
            width: padding.left + _sidebarWidth + halfGap,
            // Scrolls by itself on a screen too short for five entries.
            child: SingleChildScrollView(
              primary: false,
              padding: EdgeInsets.fromLTRB(
                padding.left,
                padding.top,
                halfGap,
                padding.bottom,
              ),
              child: sidebar,
            ),
          )
        else
          Padding(
            padding: EdgeInsets.fromLTRB(
              padding.left,
              padding.top,
              padding.right,
              0,
            ),
            child: sidebar,
          ),
        Expanded(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints:
                  const BoxConstraints(maxWidth: TablePage.maxContentWidth),
              child: ListView(
                padding: wide
                    ? EdgeInsets.fromLTRB(
                        halfGap,
                        padding.top,
                        padding.right,
                        padding.bottom,
                      )
                    : EdgeInsets.fromLTRB(
                        padding.left,
                        12,
                        padding.right,
                        padding.bottom,
                      ),
                children: sheets,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The page when the solver returned no move: one message and the
  /// position, which is unchanged.
  List<Widget> _emptySheets() {
    // After a time-out the app must not say that there is no move: the
    // search just did not get to one.
    final timedOut = widget.timedOut;
    return [
      TableSheet(
        key: const ValueKey('no-moves'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              timedOut
                  ? 'The search ran out of time.'
                  : 'No legal move this turn.',
              style: _headlineStyle,
            ),
            const SizedBox(height: 8),
            Text(
              timedOut
                  ? 'No move was found before the time limit, but there '
                      'may still be one. Go back and press Solve to try '
                      'again.'
                  : _noMoveAdvice,
              style: const TextStyle(color: TableColors.ink),
            ),
            if (widget.firstMeld) ...[
              const SizedBox(height: 12),
              const TablePill(
                'First meld · 30+ points',
                key: ValueKey('first-meld-pill'),
                icon: Icons.flag_outlined,
              ),
            ],
            ..._saveStatus(tilesDropped: 0),
          ],
        ),
      ),
      const SizedBox(height: 12),
      TableSheet(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SheetTitle('Board and rack'),
            GameBoardView(gameState: widget.beforeState),
          ],
        ),
      ),
    ];
  }

  static const _headlineStyle = TextStyle(
    color: TableColors.ink,
    fontSize: 24,
    fontWeight: FontWeight.w800,
  );

  /// The lines under the pills that say how saving went.
  List<Widget> _saveStatus({required int tilesDropped}) {
    const muted = TextStyle(color: TableColors.muted);
    final String savedNote;
    if (widget.challengeId != null) {
      savedNote = _practice
          ? 'Saved to history. You solved this '
              'position with Solve, so it does not '
              'count toward the leaderboard.'
          : 'Saved to history.';
    } else if (tilesDropped > 0 && !widget.timedOut) {
      savedNote = 'Saved to history and published to '
          'community challenges.';
    } else {
      // Nothing to publish: no tile was placed, or the solve timed out and
      // its move may not be the best one.
      savedNote = 'Saved to history.';
    }

    return [
      if (_saves && !_saved && _saveError == null)
        const Padding(
          padding: EdgeInsets.only(top: 10),
          child: Text('Saving to history...', style: muted),
        ),
      if (_saves && _saved)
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
                  savedNote,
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
            style: const TextStyle(color: _errorColor),
          ),
        ),
    ];
  }

  /// The page for one move, shown in full: headline, tiles placed from the
  /// rack, the walkthrough, and the board after and before.
  List<Widget> _moveSheets(SolveMove move) {
    final placed = _placedFromRack(move);
    final moved = placed.map((tile) => tile.id).toSet();
    final algorithmScore = widget.algorithmScore;
    const gap = SizedBox(height: 12);

    return [
      TableSheet(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_headline(move), style: _headlineStyle),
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
                // A game from history whose solve hit the time limit. After
                // Solve the sidebar's status line says it instead.
                if (widget.readOnly && widget.timedOut)
                  const TablePill(
                    'Solved with timeout',
                    key: ValueKey('timed-out-pill'),
                    icon: Icons.timer_off_outlined,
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
            // Saved is the best move, so the note goes by its tile count.
            ..._saveStatus(tilesDropped: _best?.tilesUsedFromRack ?? 0),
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
                move.tilesUsedFromRack == 0 && algorithmScore == null
                    ? _noMoveAdvice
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
                    '(${algorithmScore ?? 0} tiles dropped).',
              ),
              GameBoardView(gameState: widget.algorithmAfterState!),
            ],
          ),
        ),
      ],
    ];
  }
}

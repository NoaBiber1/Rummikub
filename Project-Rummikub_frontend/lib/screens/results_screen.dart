import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../logic/plural.dart';
import '../logic/set_labels.dart';
import '../models/models.dart';
import '../providers/game_provider.dart';
import '../services/api_service.dart';
import '../utils/user_messages.dart';
import '../widgets/rummikub_tiles.dart';
import '../widgets/solution_steps_viewer.dart';
import '../widgets/solutions_sidebar.dart';
import '../widgets/table_page.dart';
import '../widgets/tabletop.dart';

/// Where a player goes from a challenge's result: the screen pops with it.
enum ChallengeNext { tryAgain, moreChallenges }

/// What the player chose on a Solve result: the screen pops with it.
///
/// Nothing is applied to the game while the result is shown. Only
/// [SolveNext.apply] and [SolveNext.play] change the board and the rack,
/// with the one move the player picked. [SolveNext.dontApply] and Back (no value) leave the board
/// and the rack exactly as they were before Solve.
class SolveNext {
  /// Apply [move] (the solution the player picked) and go back to the board,
  /// which then shows the position after the move.
  const SolveNext.apply(SolveMove this.move) : nextTurn = false;

  /// Play [move] (the solution the player picked), then start the next turn.
  const SolveNext.play(SolveMove this.move) : nextTurn = true;

  const SolveNext._({required this.nextTurn}) : move = null;

  /// No move to play (the solver found none): straight to the next turn.
  static const skipTurn = SolveNext._(nextTurn: true);

  /// Start over: back to the board as it was before Solve, nothing applied.
  static const dontApply = SolveNext._(nextTurn: false);

  /// The move to apply to the board and the rack; null applies nothing.
  final SolveMove? move;

  /// Go on to the Play screen for the photos of the next turn.
  final bool nextTurn;
}

/// Shows the outcome of a turn: before vs after. It is used in three ways.
///
/// 1. After Solve: [moves] holds the solver's ranked moves (0 to 5, best
///    first). A sidebar lists them with the status of the solve, and the
///    selected one is shown in full. Selecting a move only shows it: the
///    player confirms one with Apply (back to the board after the move,
///    [SolveNext.apply]) or Next turn ([SolveNext.play]), or leaves the game
///    untouched with Back to my board, no changes. The server already saved
///    move 1 (`/solve` with `record: true`, passed in as [solveRecord]).
/// 2. After a community-challenge attempt ([challengeId] is set): [moves]
///    holds the player's own board as its single move. It is sent to the
///    server's `/arena/submit` when the screen opens: the server scores it
///    and saves it, and only its answer counts.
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
    this.solveRecord,
    this.api,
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

  /// What the server saved for this solve; null for challenge attempts and
  /// history.
  final SolveRecord? solveRecord;

  /// Test seam; defaults to the [GameProvider]'s.
  final ApiService? api;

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

  /// The server's verdict on this challenge attempt, once it answered.
  ArenaAttemptResult? _arenaResult;

  /// Index in `widget.moves` of the move that is shown in full.
  int _selected = 0;

  /// The top-ranked move: the one that is saved. Null when there is none.
  SolveMove? get _best => widget.moves.isEmpty ? null : widget.moves.first;

  /// The move that is shown in full. Null when there is none.
  SolveMove? get _move => widget.moves.isEmpty ? null : widget.moves[_selected];

  /// "Set 2" or "New set 1" for every set of [move]: its steps and both
  /// boards use the same names.
  Map<String, String> _setLabels(SolveMove move) =>
      solveSetLabels(widget.beforeState, move.state);

  /// A fresh solve: it has the sidebar, and the game continues from the move
  /// the player confirms with Play.
  bool get _isSolve => !widget.readOnly && widget.challengeId == null;

  /// History is not saved again. A time-out that found no move is not saved
  /// either (the server records nothing): there is no solution to record.
  bool get _saves =>
      !widget.readOnly && !(widget.timedOut && widget.moves.isEmpty);

  /// Shows move [index] in full. Nothing is applied to the game until the
  /// player presses Play.
  void _select(int index) => setState(() => _selected = index);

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
    if (!_saves) return;
    if (widget.challengeId != null) {
      _submitAttempt();
    } else if (widget.solveRecord != null) {
      // The server saved move 1 while it solved.
      _saved = true;
    } else {
      debugPrint('[error] Solve answered without a record: game not saved');
      _saveError = UserMessages.saveFailed;
    }
  }

  Future<void> _submitAttempt() async {
    // A challenge attempt is a single move: the player's own board.
    final attempt = _best!;
    try {
      final api = widget.api ?? context.read<GameProvider>().api;
      final result = await api.submitArenaAttempt(
        challengeId: widget.challengeId!,
        board: attempt.state.board,
      );
      if (mounted) {
        context.read<GameProvider>().updateGameState(attempt.state);
        setState(() {
          _arenaResult = result;
          _practice = result.practice;
          _saved = true;
        });
      }
    } catch (error, stack) {
      logError('Arena attempt not saved', error, stack);
      if (mounted) {
        setState(() => _saveError = _attemptSaveError(error));
      }
    }
  }

  /// A specific reason (the board broke a rule, the challenge is gone, the
  /// sign-in expired) is worth showing; any other failure gets the plain
  /// save message.
  static String _attemptSaveError(Object error) {
    final message = userMessageFor(error);
    if (error is! SolverException ||
        message == UserMessages.network ||
        message == UserMessages.ourSide) {
      return UserMessages.saveFailed;
    }
    return "Couldn't save this attempt: $message";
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
    // the solution's scroll position.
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
            ..._saveStatus(),
            if (_isSolve)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [_nextTurnButton(), _dontApplyButton()],
                ),
              ),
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

  /// No move to play: straight back to the Play screen with both photos
  /// cleared, ready to photograph the table and rack of the next turn.
  Widget _nextTurnButton() => Tooltip(
        message: 'Go to the main screen to photograph the next turn.',
        child: FilledButton.icon(
          key: const ValueKey('next-turn'),
          onPressed: () => Navigator.pop(context, SolveNext.skipTurn),
          icon: const Icon(Icons.photo_camera_outlined),
          label: const Text('Next turn'),
        ),
      );

  /// Start over: back to the board as it was before Solve. Nothing is
  /// applied, so a tile can still be fixed and solved again.
  Widget _dontApplyButton() => Tooltip(
        message: 'Your board and rack stay exactly as they were before Solve.',
        child: OutlinedButton.icon(
          key: const ValueKey('dont-apply'),
          onPressed: () => Navigator.pop(context, SolveNext.dontApply),
          icon: const Icon(Icons.undo),
          label: const Text('Back to my board, no changes'),
        ),
      );

  /// The player's choice on a move: apply the solution shown (only that one
  /// is applied to the board and the rack) and see the board after it, apply
  /// it and go on to the next turn's photos, or leave the game exactly as it
  /// was.
  Widget _solveActions(SolveMove move) {
    final several = widget.moves.length > 1;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (several)
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Text(
                'Compare the solutions in the list and pick one. Your board '
                'and rack change only when you apply it.',
                key: ValueKey('choose-hint'),
                style: TextStyle(color: TableColors.muted, fontSize: 13),
              ),
            ),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              Tooltip(
                message: 'Your board shows this solution played: the new '
                    'sets on the table, the tiles gone from your rack.',
                child: FilledButton.icon(
                  key: const ValueKey('apply-move'),
                  onPressed: () =>
                      Navigator.pop(context, SolveNext.apply(move)),
                  icon: const Icon(Icons.check_circle_outline),
                  label: Text(
                    several
                        ? 'Play solution ${move.id} on my board'
                        : 'Play this solution on my board',
                  ),
                ),
              ),
              Tooltip(
                message: 'Plays this solution and goes to the main screen '
                    'to photograph the table and rack of your next turn.',
                child: OutlinedButton.icon(
                  key: const ValueKey('play-move'),
                  onPressed: () => Navigator.pop(context, SolveNext.play(move)),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Play it & photograph next turn'),
                ),
              ),
              _dontApplyButton(),
            ],
          ),
        ],
      ),
    );
  }

  static const _headlineStyle = TextStyle(
    color: TableColors.ink,
    fontSize: 24,
    fontWeight: FontWeight.w800,
  );

  /// What the server saved, and what it added to the leaderboard.
  String get _saveNote {
    // Only a challenge won against the algorithm scores; solving does not.
    if (widget.challengeId != null) {
      if (_practice) {
        return 'Saved. You solved this position with Solve, so it does not '
            'count toward the leaderboard.';
      }
      final result = _arenaResult;
      final points = result?.pointsAdded ?? 0;
      if (points > 0) {
        return 'Saved to your history. +$points on the leaderboard.';
      }
      if (result != null && !result.beatAlgorithm) {
        return 'Saved to your history. Beat the algorithm to score on the '
            'leaderboard.';
      }
      return 'Saved to your history.';
    }
    // The server publishes every best move that places tiles, also the one
    // found before a time-out.
    if (widget.solveRecord?.challengeId != null) {
      return 'Saved to your history and shared as a community challenge.';
    }
    return 'Saved to your history.';
  }

  /// The lines under the pills that say how saving went.
  List<Widget> _saveStatus() {
    const muted = TextStyle(color: TableColors.muted, fontSize: 13);
    final savedNote = _saveNote;

    return [
      if (_saves && !_saved && _saveError == null)
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: Text('Saving...', style: muted),
        ),
      if (_saves && _saved)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Row(
            children: [
              const Icon(
                Icons.check,
                size: 14,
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
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            _saveError!,
            style: const TextStyle(color: _errorColor),
          ),
        ),
    ];
  }

  /// The page for one move, shown in full: the headline with the tiles
  /// placed from the rack, the steps, and the board after and before.
  List<Widget> _moveSheets(SolveMove move) {
    final placed = _placedFromRack(move);
    final moved = placed.map((tile) => tile.id).toSet();
    final algorithmScore = widget.algorithmScore;
    final labels = _setLabels(move);
    final count = move.tilesUsedFromRack;
    final isChallenge = widget.challengeId != null;
    // A game from history whose solve hit the time limit. After Solve the
    // sidebar's status line says it instead.
    final timedOutPill = widget.readOnly && widget.timedOut;
    const gap = SizedBox(height: 12);
    const ink = TextStyle(color: TableColors.ink);

    return [
      TableSheet(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_headline(move), style: _headlineStyle),
            const SizedBox(height: 12),
            if (placed.isEmpty)
              Text(
                count == 0 && algorithmScore == null
                    ? _noMoveAdvice
                    : 'No rack tiles were placed.',
                key: const ValueKey('no-move-note'),
                style: ink,
              )
            else ...[
              Text(
                '${isChallenge ? 'You placed' : 'Place'} '
                '${countOf(count, 'tile')} from your rack',
                key: const ValueKey('placed-count'),
                style: ink.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Wrap(
                key: const ValueKey('placed-from-rack'),
                spacing: 3,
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
            if (widget.firstMeld ||
                timedOutPill ||
                algorithmScore != null ||
                widget.relativeScore != null) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (widget.firstMeld)
                    const TablePill(
                      'First meld · 30+ points',
                      key: ValueKey('first-meld-pill'),
                      icon: Icons.flag_outlined,
                    ),
                  if (timedOutPill)
                    const TablePill(
                      'Solved with timeout',
                      key: ValueKey('timed-out-pill'),
                      icon: Icons.timer_off_outlined,
                    ),
                  if (algorithmScore != null)
                    TablePill(
                      'Algorithm: ${countOf(algorithmScore, 'tile')}',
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
            ],
            ..._saveStatus(),
            if (_isSolve) _solveActions(move),
            if (!widget.readOnly && isChallenge)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('more-challenges'),
                      onPressed: () =>
                          Navigator.pop(context, ChallengeNext.moreChallenges),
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
      if (move.solutionSteps.isNotEmpty) ...[
        gap,
        TableSheet(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SheetTitle('How to play it'),
              SolutionStepsViewer(
                key: const ValueKey('solution-steps'),
                steps: move.solutionSteps,
                before: widget.beforeState,
                after: move.state,
                setLabels: labels,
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
              setLabels: labels,
            ),
          ],
        ),
      ),
      gap,
      TableSheet(
        child: Theme(
          // No divider lines: the sheet is the frame.
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            key: const ValueKey('before'),
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.zero,
            iconColor: TableColors.ink,
            collapsedIconColor: TableColors.ink,
            title: const Text(
              'Before',
              style: TextStyle(
                color: TableColors.ink,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            children: [
              GameBoardView(
                gameState: widget.beforeState,
                setLabels: labels,
              ),
            ],
          ),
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

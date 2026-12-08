import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../config/vision_config.dart';
import '../logic/challenge_scoring.dart';
import '../logic/set_validator.dart';
import '../models/models.dart';
import '../providers/game_provider.dart';
import '../services/file_download.dart';
import '../services/firebase_service.dart';
import '../services/roboflow_debug_dump.dart';
import '../services/vision_parser.dart';
import '../widgets/fit_board.dart';
import '../widgets/rack_widget.dart';
import '../widgets/rummikub_tiles.dart';
import '../widgets/table_page.dart';
import '../widgets/table_set.dart';
import '../widgets/tabletop.dart';
import '../widgets/tile_deck.dart';
import '../widgets/tile_picker.dart';
import '../widgets/tile_widget.dart';
import 'result_screen.dart';

/// Human-in-the-loop editor, drawn as the player's view of the table: sets
/// lie on it, the rack stands in front, the pool's stacks along the horizon.
///
/// Everything is done by handling the tiles. They are dragged between sets,
/// the rack and the bare table, where they start a new set (or tapped, then
/// placed with a `+` slot). A set is cut by clicking between two of its tiles
/// or by pulling its tail away, and moved or united by dragging its label. The
/// pool is the deck: it opens a tray of new tiles to drag in, and takes back
/// any tile or set dropped on it. A tile's pencil swaps it for the right one.
/// Invalid sets get a red outline. Tiles recognition was unsure of are outlined, and a stepper walks
/// through them; the recognized photos with their boxes are one toggle away.
class CorrectionScreen extends StatefulWidget {
  const CorrectionScreen(
      {super.key,
      this.arenaChallenge,
      this.challengeNumber,
      this.firebaseService});

  final ArenaChallenge? arenaChallenge;

  /// The challenge's number on the community list, for the title.
  final int? challengeNumber;

  /// Test seam for the `vision_corrections` write and the result's save;
  /// defaults to Firestore.
  final FirebaseService? firebaseService;

  bool get isArena => arenaChallenge != null;

  @override
  State<CorrectionScreen> createState() => _CorrectionScreenState();
}

class _CorrectionScreenState extends State<CorrectionScreen> {
  static const _ink = TableColors.ink;
  static const _error = Color(0xFFB3261E);

  final _boardKey = GlobalKey();

  bool _isBusy = false;

  /// Taken in hand with a tap, to place with a `+` slot.
  TileDrag? _hand;

  /// Being dragged right now.
  TileDrag? _dragging;
  bool _deckOpen = false;

  /// The review stepper is open; [_reviewSkips] uncertain tiles were skipped.
  bool _reviewing = false;
  int _reviewSkips = 0;

  bool _showPhotos = false;

  @override
  void initState() {
    super.initState();
    if (!widget.isArena) {
      context.read<GameProvider>().startCorrectionTimer();
    }
  }

  void _clearHand() => setState(() => _hand = null);

  Future<void> _onSolvePressed(GameState currentState) async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      final game = context.read<GameProvider>();
      final firstMeld = game.firstMeld;
      final result =
          await game.api.solveBoard(currentState, firstMeld: firstMeld);
      if (!mounted) return;
      final vision = game.visionOutput;
      if (vision != null) {
        final dump = game.lastRoboflowDump;
        try {
          await (widget.firebaseService ?? FirebaseService())
              .saveVisionCorrection(
            visionOutput: vision,
            userCorrectedOutput: currentState,
            stats: game.correctionStats(currentState),
            boardDetections: dump?.tableDetections ?? const [],
            rackDetections: dump?.rackDetections ?? const [],
          );
        } catch (_) {
          // Training log must not block the solve result.
        }
        if (!mounted) return;
        game.clearVisionOutput();
      }
      game.updateGameState(result.optimalState);
      // Opened: from here on the whole board may be used.
      if (result.tilesUsedFromRack > 0) game.firstMeld = false;
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => ResultScreen(
            beforeState: result.originalState,
            afterState: result.optimalState,
            tilesDropped: result.tilesUsedFromRack,
            executionTimeMs: result.executionTimeMs,
            solutionSteps: result.solutionSteps,
            alternatives: result.alternatives,
            firstMeld: firstMeld,
            firebaseService: widget.firebaseService,
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      _showError(error);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  /// Ends the game and goes back to the capture screen, ready for new photos.
  void _onEndGame() {
    context.read<GameProvider>().endGame();
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  /// Scores the attempt here, like the backend's `challenge_scoring.py`
  /// did: the board must be valid and made only of the challenge's tiles.
  Future<void> _onArenaSubmit(GameState currentState) async {
    if (_isBusy) return;
    final challenge = widget.arenaChallenge!;
    final int placed;
    try {
      placed = ChallengeScoring.countPlacedRackTiles(
        challenge.initialState,
        currentState.board,
        firstMeld: challenge.firstMeld,
      );
    } on FormatException catch (error) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message)),
      );
      return;
    }

    setState(() => _isBusy = true);
    try {
      final next = await Navigator.push<ChallengeNext>(
        context,
        MaterialPageRoute(
          builder: (_) => ResultScreen(
            beforeState: challenge.initialState,
            afterState: currentState,
            tilesDropped: placed,
            algorithmScore: challenge.algorithmScore,
            challengeId: challenge.id,
            algorithmAfterState: challenge.algorithmAfterState,
            relativeScore:
                ChallengeScoring.score(placed, challenge.algorithmScore),
            firstMeld: challenge.firstMeld,
            firebaseService: widget.firebaseService,
          ),
        ),
      );
      if (!mounted) return;
      switch (next) {
        case ChallengeNext.tryAgain:
          _onResetArena();
        case ChallengeNext.moreChallenges:
          Navigator.pop(context);
        case null:
          break;
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  /// Rack tiles of the challenge that now lie on the table.
  int _placedNow(GameState state) {
    final rack = {
      for (final tile in widget.arenaChallenge!.initialState.rack) tile.id,
    };
    return [
      for (final set in state.board)
        for (final tile in set.tiles)
          if (rack.contains(tile.id)) tile,
    ].length;
  }

  /// The goal, and how far the player is, where the deck stands otherwise.
  Widget _goalBar(GameState state) {
    final challenge = widget.arenaChallenge!;
    final target = challenge.algorithmScore;
    final placed = _placedNow(state);
    return SizedBox(
      height: 44,
      child: Center(
        child: Wrap(
          key: const ValueKey('challenge-goal'),
          spacing: 8,
          runSpacing: 4,
          alignment: WrapAlignment.center,
          children: [
            TablePill(
              'Match the algorithm: $target tile${target == 1 ? '' : 's'}',
              icon: Icons.smart_toy_outlined,
              background: TableColors.cream,
            ),
            TablePill(
              'Placed: $placed',
              key: const ValueKey('challenge-placed'),
              icon: placed >= target ? Icons.check : Icons.south_east,
              background: placed >= target ? TablePill.gold : TableColors.tan,
            ),
            if (challenge.firstMeld)
              const TablePill(
                'First meld · 30+ points',
                background: TablePill.gold,
              ),
          ],
        ),
      ),
    );
  }

  void _showError(Object error) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(_messageFromError(error)),
        backgroundColor: Theme.of(context).colorScheme.error,
      ),
    );
  }

  String _messageFromError(Object error) {
    final text = error.toString();
    const prefix = 'Exception: ';
    return text.startsWith(prefix) ? text.substring(prefix.length) : text;
  }

  /// Takes [drag] in hand; taking the same thing again puts it back.
  void _take(TileDrag drag) {
    final hand = _hand;
    final same = hand != null &&
        hand.fromSetId == drag.fromSetId &&
        hand.fromDeck == drag.fromDeck &&
        hand.wholeSet == drag.wholeSet &&
        hand.single?.id == drag.single?.id;
    setState(() => _hand = same ? null : drag);
  }

  void _onTileTap(Tile tile, {String? setId}) =>
      _take(TileDrag(tile, fromSetId: setId));

  /// Selects the tile made from a detection box, wherever it is now.
  void _selectTileById(String tileId) {
    final state = context.read<GameProvider>().gameState;
    for (final set in state.board) {
      for (final tile in set.tiles) {
        if (tile.id == tileId) return _onTileTap(tile, setId: set.id);
      }
    }
    for (final tile in state.rack) {
      if (tile.id == tileId) return _onTileTap(tile);
    }
  }

  /// Puts what is in hand on [destination].
  void _place(TileDestination destination) {
    final hand = _hand;
    if (hand != null) _put(hand, destination);
  }

  /// Puts the challenge back as it was published.
  void _onResetArena() {
    context
        .read<GameProvider>()
        .beginArena(widget.arenaChallenge!.initialState);
    setState(() {
      _hand = null;
      _dragging = null;
    });
  }

  /// Tiles that started on the challenge's table: they must stay on it.
  bool _startedOnTable(List<Tile> tiles) {
    final challenge = widget.arenaChallenge;
    if (challenge == null) return false;
    final table = {
      for (final set in challenge.initialState.board)
        for (final tile in set.tiles) tile.id,
    };
    return tiles.any((tile) => table.contains(tile.id));
  }

  /// Puts [drag] on [destination]: a deck tile is added, the rest moves, and
  /// a whole set put on another one joins it.
  void _put(TileDrag drag, TileDestination destination) {
    final game = context.read<GameProvider>();
    final setId = drag.fromSetId;
    if (destination.kind == TileDestKind.rack &&
        _startedOnTable(
          drag.wholeSet
              ? game.gameState.board
                  .firstWhere((s) => s.id == setId,
                      orElse: () => TileSet(type: 'INVALID', tiles: []))
                  .tiles
              : drag.tiles,
        )) {
      _dropDone();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tiles that started on the table stay on the table.'),
        ),
      );
      return;
    }
    if (drag.fromDeck) {
      final tile = drag.tiles.single;
      game.addTile(Tile(color: tile.color, value: tile.value), destination);
    } else if (drag.wholeSet && destination.kind == TileDestKind.newSet) {
      game.moveSet(setId!, destination.index ?? game.gameState.board.length);
    } else if (drag.wholeSet &&
        destination.kind == TileDestKind.insertIntoSet) {
      game.mergeSets(setId!, destination.setId!, index: destination.index);
    } else if (drag.tiles.isEmpty) {
      game.removeSetFromBoard(setId!);
    } else {
      game.moveTiles(
        tileIds: [for (final tile in drag.tiles) tile.id],
        fromSetId: setId,
        destination: destination,
      );
    }
    _dropDone();
  }

  /// What is dropped on the deck leaves the game.
  void _onReturned(TileDrag drag) {
    final game = context.read<GameProvider>();
    if (drag.wholeSet) {
      game.removeSetFromBoard(drag.fromSetId!);
    } else {
      game.deleteTiles(
        [for (final tile in drag.tiles) tile.id],
        setId: drag.fromSetId,
      );
    }
    _dropDone();
  }

  void _dropDone() => setState(() {
        _hand = null;
        _dragging = null;
      });

  bool _onDragNotification(TileDragNotification notification) {
    setState(() => _dragging = notification.drag);
    return true;
  }

  /// Where on the board a set put down at [pointer] belongs: before the first
  /// set that comes after that spot in reading order.
  int _boardIndexAt(Offset pointer) {
    final count = context.read<GameProvider>().gameState.board.length;
    final wrap = _boardKey.currentContext?.findRenderObject() as RenderWrap?;
    if (wrap == null) return count;
    // Below the last row counts as that row.
    var spot = wrap.globalToLocal(pointer);
    spot = Offset(spot.dx, math.min(spot.dy, wrap.size.height - 20));
    var index = 0;
    for (var child = wrap.firstChild;
        child != null && index < count;
        child = wrap.childAfter(child)) {
      final at = (child.parentData! as WrapParentData).offset & child.size;
      if (spot.dy < at.top ||
          (spot.dy <= at.bottom && spot.dx < at.center.dx)) {
        break;
      }
      index++;
    }
    return index;
  }

  /// The New set spot: takes what is in hand, else adds an empty set.
  void _onNewSet() {
    if (_hand != null) return _place(TileDestination.newSet);
    context
        .read<GameProvider>()
        .addSetToBoard(TileSet(type: 'INVALID', tiles: []));
  }

  Future<void> _exportRoboflowDump(RoboflowDebugDump dump) async {
    downloadBytes(dump.tableJpeg, 'rummikub-table-sent.jpg', 'image/jpeg');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    downloadBytes(dump.rackJpeg, 'rummikub-rack-sent.jpg', 'image/jpeg');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    downloadBytes(
      Uint8List.fromList(utf8.encode(dump.tableJson)),
      'rummikub-table-workflow.json',
      'application/json',
    );
    await Future<void>.delayed(const Duration(milliseconds: 350));
    downloadBytes(
      Uint8List.fromList(utf8.encode(dump.rackJson)),
      'rummikub-rack-workflow.json',
      'application/json',
    );
    await Clipboard.setData(
      ClipboardData(
        text:
            '${dump.unfilteredSummary}\n\n=== TABLE WORKFLOW JSON ===\n${dump.tableJson}\n\n=== RACK WORKFLOW JSON ===\n${dump.rackJson}',
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Downloaded the exact JPEGs + JSON. JSON also copied to the clipboard.',
        ),
      ),
    );
  }

  void _startReview() {
    setState(() {
      _reviewing = true;
      _reviewSkips = 0;
    });
  }

  void _endReview() {
    setState(() => _reviewing = false);
    _clearHand();
  }

  /// The tile the review stepper shows, selected so it stands out in place.
  (Tile, String?)? _reviewTarget(GameProvider game) {
    final pending = game.uncertainTiles;
    if (pending.isEmpty) return null;
    return pending[_reviewSkips % pending.length];
  }

  Future<void> _editReviewed(
    BuildContext anchor,
    Tile tile,
    String? setId,
  ) async {
    final result = await showTilePicker(anchor, tile);
    if (!mounted || result == null) return;
    final game = context.read<GameProvider>();
    if (result.delete) {
      game.deleteTile(tile, setId: setId);
    } else {
      game.replaceTile(
        tile,
        tile.copyWith(color: result.color, value: result.value),
        setId: setId,
      );
    }
  }

  /// Copies of each (color, value) on the board and the rack, for the tray.
  static Map<(String, int), int> _inPlay(GameState state) {
    final counts = <(String, int), int>{};
    for (final tile in [
      for (final set in state.board) ...set.tiles,
      ...state.rack,
    ]) {
      final key = (tile.color, tile.value);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    return counts;
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<GameProvider>(
      builder: (context, gameProvider, _) {
        final gameState = gameProvider.gameState;
        final groupingOff = VisionParser.disableSpatialGrouping &&
            gameProvider.visionOutput != null;
        final dump = gameProvider.lastRoboflowDump;
        final (boardValid, boardError) =
            SetValidator.validateBoard(gameState.board);
        final (countsValid, countsError) =
            SetValidator.validateTileCounts(gameState);
        // One line, so fixing sets does not push the board up and down.
        final invalid = gameState.board.where((s) => s.isInvalid).length;
        final stateError = !boardValid
            ? switch (invalid) {
                0 => boardError,
                1 => '1 set, outlined in red, is not valid yet.',
                _ => '$invalid sets, outlined in red, are not valid yet.',
              }
            : !countsValid
                ? countsError
                : null;
        final hasTiles = !gameState.isBoardEmpty || !gameState.isRackEmpty;
        final showError = !groupingOff && stateError != null && hasTiles;
        final canSubmit =
            !groupingOff && stateError == null && hasTiles && !_isBusy;
        final showSubmit = !groupingOff || widget.isArena;
        final uncertain = gameProvider.uncertainTiles;
        final reviewTarget = _reviewing ? _reviewTarget(gameProvider) : null;
        // What stands out: the tile under review, else what is in hand.
        final hand = _hand;
        final marked = reviewTarget == null
            ? hand
            : TileDrag(reviewTarget.$1, fromSetId: reviewTarget.$2);
        final hint = groupingOff
            ? 'Raw detections, not grouped into sets. Hover a tile to change '
                'it.'
            : hand != null
                ? 'Tap a + slot on a set or the rack, or New set, to '
                    'place ${hand.wholeSet ? 'the set' : 'the tile'}. '
                    'Tap it again to cancel.'
                : widget.arenaChallenge?.firstMeld ?? false
                    ? 'First meld: leave the sets on the table, and lay new '
                        'sets worth 30 points or more from your rack.'
                    : widget.isArena
                        ? 'Place as many rack tiles as you can. Drag tiles '
                            'anywhere, and sets by their label; table tiles '
                            'must stay on the table.'
                        : 'Drag tiles anywhere, and sets by their label. '
                            'Click between two tiles to split them, or pull '
                            'the rest away. Drop on the stacks to remove.';

        return Theme(
          data: tableTheme,
          child: NotificationListener<TileDragNotification>(
            onNotification: _onDragNotification,
            child: Stack(
              children: [
                Scaffold(
                  extendBodyBehindAppBar: true,
                  backgroundColor: const Color(0xFFE6D8BC),
                  appBar: AppBar(
                    backgroundColor: Colors.transparent,
                    surfaceTintColor: Colors.transparent,
                    elevation: 0,
                    scrolledUnderElevation: 0,
                    foregroundColor: _ink,
                    title: Text(
                      !widget.isArena
                          ? 'Correct Tiles'
                          : widget.challengeNumber == null
                              ? 'Challenge'
                              : 'Challenge #${widget.challengeNumber}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    actions: [
                      if (widget.isArena)
                        TextButton.icon(
                          key: const ValueKey('reset-challenge'),
                          style: TextButton.styleFrom(foregroundColor: _ink),
                          onPressed: _isBusy ? null : _onResetArena,
                          icon: const Icon(Icons.restart_alt),
                          label: const Text('Reset'),
                        ),
                      if (dump != null)
                        IconButton(
                          key: const ValueKey('toggle-photos'),
                          tooltip: _showPhotos ? 'Hide photos' : 'View photos',
                          isSelected: _showPhotos,
                          icon: const Icon(Icons.photo_outlined),
                          selectedIcon: const Icon(Icons.photo),
                          onPressed: () =>
                              setState(() => _showPhotos = !_showPhotos),
                        ),
                      if (!widget.isArena)
                        TextButton.icon(
                          key: const ValueKey('end-game'),
                          style: TextButton.styleFrom(foregroundColor: _ink),
                          onPressed: _isBusy ? null : _onEndGame,
                          icon: const Icon(Icons.stop_circle_outlined),
                          label: const Text('End game'),
                        ),
                    ],
                  ),
                  body: Builder(
                    // Below the transparent app bar, which the table runs behind.
                    builder: (context) {
                      final top = MediaQuery.paddingOf(context).top;
                      return Stack(
                        children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter:
                                  TabletopPainter(horizon: top + 30, gap: 160),
                            ),
                          ),
                          Column(
                            children: [
                              SizedBox(height: top),
                              // A challenge is played with its own tiles: no
                              // deck to add or remove any.
                              if (widget.isArena)
                                _goalBar(gameState)
                              else
                                SizedBox(
                                  height: 90,
                                  child: Center(
                                    child: DeckButton(
                                      key: const Key('deck'),
                                      open: _deckOpen,
                                      onTap: () => setState(
                                          () => _deckOpen = !_deckOpen),
                                      onTileReturned: _onReturned,
                                      offerRemoval: _dragging != null &&
                                          !_dragging!.fromDeck,
                                    ),
                                  ),
                                ),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          if (showError)
                                            Row(
                                              children: [
                                                const Icon(Icons.error_outline,
                                                    size: 18, color: _error),
                                                const SizedBox(width: 6),
                                                Flexible(
                                                  child: Text(
                                                    stateError,
                                                    key: const ValueKey(
                                                        'state-error'),
                                                    style: const TextStyle(
                                                      color: _error,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          // A phone has room for one of the two.
                                          if (!showError ||
                                              hand != null ||
                                              MediaQuery.sizeOf(context)
                                                      .width >=
                                                  700)
                                            Text(
                                              hint,
                                              style: TextStyle(
                                                color:
                                                    _ink.withValues(alpha: 0.8),
                                                fontSize: 13,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    if (!_reviewing && uncertain.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(left: 8),
                                        child: OutlinedButton.icon(
                                          key: const ValueKey(
                                              'review-uncertain'),
                                          onPressed: _startReview,
                                          icon: const Icon(
                                            Icons.help_outline,
                                            color: kUncertainTileColor,
                                          ),
                                          label: Text(
                                            'Review ${uncertain.length} uncertain '
                                            'tile${uncertain.length == 1 ? '' : 's'}',
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              if (_reviewing)
                                _ReviewCard(
                                  target: reviewTarget,
                                  remaining: uncertain.length,
                                  onConfirm: (tile) =>
                                      gameProvider.confirmTile(tile.id),
                                  onEdit: _editReviewed,
                                  onSkip: () => setState(() => _reviewSkips++),
                                  onDone: _endReview,
                                ),
                              if (_deckOpen && !widget.isArena)
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: DeckTray(
                                    inPlay: _inPlay(gameState),
                                    picked: hand != null && hand.fromDeck
                                        ? (
                                            hand.tiles.single.color,
                                            hand.tiles.single.value,
                                          )
                                        : null,
                                    onPick: (tile) =>
                                        _take(TileDrag(tile, fromDeck: true)),
                                    onClose: () =>
                                        setState(() => _deckOpen = false),
                                  ),
                                ),
                              Expanded(
                                // The bare table: a drop starts a new set there, a
                                // tap puts back what is in hand.
                                child: DragTarget<TileDrag>(
                                  onWillAcceptWithDetails: (_) => !groupingOff,
                                  onAcceptWithDetails: (details) => _put(
                                    details.data,
                                    TileDestination.newSetAt(
                                      _boardIndexAt(details.offset),
                                    ),
                                  ),
                                  builder: (context, _, __) => GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: hand == null ? null : _clearHand,
                                    child: LayoutBuilder(
                                      builder: (context, viewport) => ListView(
                                        padding: const EdgeInsets.fromLTRB(
                                            16, 8, 16, 16),
                                        children: [
                                          if (gameProvider.lastVisionDebug !=
                                              null)
                                            Text(
                                              gameProvider.lastVisionDebug!,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall,
                                            ),
                                          if (VisionConfig.debugDump &&
                                              dump != null)
                                            Align(
                                              alignment: Alignment.centerLeft,
                                              child: OutlinedButton.icon(
                                                onPressed: () =>
                                                    _exportRoboflowDump(dump),
                                                icon:
                                                    const Icon(Icons.download),
                                                label: const Text(
                                                    'Download JPEG + JSON'),
                                              ),
                                            ),
                                          if (dump != null &&
                                              (_showPhotos || groupingOff)) ...[
                                            const SizedBox(height: 12),
                                            for (final (label, jpeg, detections)
                                                in [
                                              (
                                                'Table photo',
                                                dump.tableJpeg,
                                                dump.tableDetections,
                                              ),
                                              (
                                                'Rack photo',
                                                dump.rackJpeg,
                                                dump.rackDetections,
                                              ),
                                            ])
                                              if (detections.isNotEmpty) ...[
                                                Text(
                                                  label,
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .titleSmall
                                                      ?.copyWith(color: _ink),
                                                ),
                                                const SizedBox(height: 8),
                                                _RawDetectionMap(
                                                  key: ValueKey('photo-$label'),
                                                  jpeg: jpeg,
                                                  detections: detections,
                                                  selectedTileId:
                                                      marked?.single?.id,
                                                  isUncertain: (id) =>
                                                      uncertain.any(
                                                    (entry) =>
                                                        entry.$1.id == id,
                                                  ),
                                                  onTapTile: _selectTileById,
                                                ),
                                                const SizedBox(height: 12),
                                              ],
                                          ],
                                          const SizedBox(height: 8),
                                          if (groupingOff)
                                            _ungroupedTileWrap(
                                              tiles: [
                                                for (final set
                                                    in gameState.board)
                                                  for (final tile in set.tiles)
                                                    (tile, set.id),
                                              ],
                                            )
                                          else
                                            // Shrinks to stay above the rack: the list
                                            // padding and the gap above take 32 px.
                                            FitBoard(
                                              key: const Key('fit_board'),
                                              maxHeight:
                                                  viewport.maxHeight - 32,
                                              child:
                                                  _board(gameProvider, marked),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              RackWidget(
                                tiles: gameState.rack,
                                selectedTileId:
                                    marked != null && marked.fromRack
                                        ? marked.single?.id
                                        : null,
                                isUncertain: gameProvider.isUncertain,
                                onTileTap: _onTileTap,
                                // A challenge's tiles cannot be changed,
                                // removed or cleared.
                                onTileEdited: widget.isArena
                                    ? null
                                    : (original, updated) => gameProvider
                                        .replaceTile(original, updated),
                                onTileDeleted: widget.isArena
                                    ? null
                                    : (tile) {
                                        gameProvider.deleteTile(tile);
                                        _clearHand();
                                      },
                                onClear: widget.isArena
                                    ? null
                                    : () => gameProvider.updateRack(const []),
                                // A rack tile in hand has nowhere new to go there.
                                onPlaceHere: hand != null && !hand.fromRack
                                    ? () => _place(TileDestination.rack)
                                    : null,
                                onTileDropped: (drag) =>
                                    _put(drag, TileDestination.rack),
                              ),
                              if (showSubmit) const SizedBox(height: 72),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                  floatingActionButtonLocation:
                      FloatingActionButtonLocation.centerFloat,
                  floatingActionButton: showSubmit
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!widget.isArena) ...[
                              FilterChip(
                                key: const ValueKey('first-meld'),
                                label: const Text('First meld'),
                                tooltip: 'You have not opened yet: only new '
                                    'sets from your rack, worth 30 points or '
                                    'more',
                                selected: gameProvider.firstMeld,
                                backgroundColor: TableColors.cream,
                                selectedColor: TableColors.hot,
                                onSelected: _isBusy
                                    ? null
                                    : (on) => gameProvider.firstMeld = on,
                              ),
                              const SizedBox(width: 12),
                            ],
                            FloatingActionButton.extended(
                              backgroundColor: canSubmit
                                  ? TableColors.wood
                                  : TableColors.woodDisabled,
                              foregroundColor: Colors.white,
                              onPressed: canSubmit
                                  ? () => widget.isArena
                                      ? _onArenaSubmit(gameState)
                                      : _onSolvePressed(gameState)
                                  : null,
                              icon: Icon(
                                widget.isArena ? Icons.check : Icons.play_arrow,
                              ),
                              label: Text(widget.isArena ? 'Submit' : 'Solve'),
                            ),
                          ],
                        )
                      : null,
                ),
                if (_isBusy)
                  const Positioned.fill(
                    child: AbsorbPointer(
                      child: ColoredBox(
                        color: Color(0x803B2A14),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// The sets lying on the table, then a free spot for a new one.
  Widget _board(GameProvider game, TileDrag? marked) {
    final hand = _hand;
    return Wrap(
      key: _boardKey,
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 24,
      runSpacing: 6,
      children: [
        for (final set in game.gameState.board)
          TableSet(
            key: ValueKey(set.id),
            tileSet: set,
            selectedTileIds: marked != null && marked.fromSetId == set.id
                ? {for (final tile in marked.tiles) tile.id}
                : const {},
            inHand:
                marked != null && marked.wholeSet && marked.fromSetId == set.id,
            isUncertain: game.isUncertain,
            onTileTap: (tile) => _onTileTap(tile, setId: set.id),
            onTileEdited: widget.isArena
                ? null
                : (original, updated) =>
                    game.replaceTile(original, updated, setId: set.id),
            onTileDeleted: widget.isArena
                ? null
                : (tile) {
                    game.deleteTile(tile, setId: set.id);
                    _clearHand();
                  },
            onHandleTap: () => _take(TileDrag.set(set)),
            onSplitAfter: (index) {
              game.splitSet(set.id, index + 1);
              _clearHand();
            },
            onAutoSplit: hand == null &&
                    set.isInvalid &&
                    (SetValidator.splitIntoValidSets(set.tiles)?.length ?? 0) >
                        1
                ? () => game.autoSplitSet(set.id)
                : null,
            // What lies in a set already has nowhere new to go there.
            onPlaceHere: hand != null && hand.fromSetId != set.id
                ? () => _place(
                      TileDestination.insertIntoSet(set.id, set.tiles.length),
                    )
                : null,
            onDropped: (drag, at) {
              // Its own tail, or the set itself, let go where it was.
              if (drag.fromSetId == set.id && drag.single == null) return;
              _put(drag, TileDestination.insertIntoSet(set.id, at));
            },
          ),
        NewSetSlot(
          key: const Key('add_set'),
          onTap: _onNewSet,
          onTileDropped: (drag) => _put(drag, TileDestination.newSet),
        ),
      ],
    );
  }

  Widget _ungroupedTileWrap({
    required List<(Tile tile, String? setId)> tiles,
  }) {
    final game = context.read<GameProvider>();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final entry in tiles)
          TileWidget(
            tile: entry.$1,
            look: TileLook.flat,
            selected: entry.$1.id == _hand?.single?.id,
            uncertain: game.isUncertain(entry.$1),
            onTap: () => _onTileTap(entry.$1, setId: entry.$2),
            onEdit: (updated) {
              game.replaceTile(entry.$1, updated, setId: entry.$2);
              _clearHand();
            },
            onDelete: () {
              game.deleteTile(entry.$1, setId: entry.$2);
              _clearHand();
            },
          ),
      ],
    );
  }
}

/// Steps through the tiles recognition was unsure of, one at a time: each is
/// selected in place, and can be confirmed, edited or skipped.
class _ReviewCard extends StatelessWidget {
  const _ReviewCard({
    required this.target,
    required this.remaining,
    required this.onConfirm,
    required this.onEdit,
    required this.onSkip,
    required this.onDone,
  });

  final (Tile, String?)? target;
  final int remaining;
  final ValueChanged<Tile> onConfirm;
  final void Function(BuildContext anchor, Tile tile, String? setId) onEdit;
  final VoidCallback onSkip;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final target = this.target;
    return Container(
      key: const ValueKey('review-card'),
      constraints: const BoxConstraints(maxWidth: 760),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: tableSheet(),
      child: Material(
        type: MaterialType.transparency,
        child: target == null
            ? Row(
                children: [
                  const Icon(
                    Icons.check_circle_outline,
                    color: TableColors.wood,
                  ),
                  const SizedBox(width: 12),
                  const Expanded(child: Text('All uncertain tiles reviewed.')),
                  TextButton(onPressed: onDone, child: const Text('Close')),
                ],
              )
            : Row(
                children: [
                  TileView(
                    tile: target.$1,
                    look: TileLook.flat,
                    uncertain: true,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Wrap(
                      spacing: 16,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$remaining left to review',
                              style: const TextStyle(
                                color: TableColors.ink,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '${target.$2 == null ? 'Rack' : 'Board'} tile, '
                              '${((target.$1.confidence ?? 0) * 100).round()}% '
                              'sure. Is it right?',
                              style: const TextStyle(
                                color: TableColors.muted,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            FilledButton(
                              key: const ValueKey('review-confirm'),
                              onPressed: () => onConfirm(target.$1),
                              child: const Text('Looks right'),
                            ),
                            Builder(
                              builder: (button) => OutlinedButton(
                                key: const ValueKey('review-edit'),
                                onPressed: () =>
                                    onEdit(button, target.$1, target.$2),
                                child: const Text('Change'),
                              ),
                            ),
                            if (remaining > 1)
                              TextButton(
                                key: const ValueKey('review-skip'),
                                onPressed: onSkip,
                                child: const Text('Skip'),
                              ),
                            TextButton(
                              key: const ValueKey('review-done'),
                              onPressed: onDone,
                              child: const Text('Done'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// A recognized photo with an outline per detection box. The box of the
/// selected tile is highlighted; tapping a box selects its tile.
class _RawDetectionMap extends StatefulWidget {
  const _RawDetectionMap({
    super.key,
    required this.jpeg,
    required this.detections,
    this.selectedTileId,
    this.isUncertain,
    this.onTapTile,
  });

  final Uint8List jpeg;
  final List<TileDetection> detections;
  final String? selectedTileId;
  final bool Function(String tileId)? isUncertain;
  final ValueChanged<String>? onTapTile;

  @override
  State<_RawDetectionMap> createState() => _RawDetectionMapState();
}

class _RawDetectionMapState extends State<_RawDetectionMap> {
  ui.Image? _image;
  var _ready = false;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void didUpdateWidget(_RawDetectionMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.jpeg, widget.jpeg)) {
      _ready = false;
      _decode();
    }
  }

  Future<void> _decode() async {
    try {
      final image = await decodeImageFromList(widget.jpeg);
      if (!mounted) return;
      setState(() {
        _image = image;
        _ready = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _image = null;
        _ready = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const SizedBox(
        height: 160,
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final image = _image;
    if (image == null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.memory(
          widget.jpeg,
          height: 220,
          width: double.infinity,
          fit: BoxFit.contain,
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        const maxHeight = 360.0;
        final scale = math.min(
          constraints.maxWidth / image.width,
          maxHeight / image.height,
        );
        final width = image.width * scale;
        final height = image.height * scale;
        // The selected box is drawn last so its outline is on top.
        final ordered = [
          for (final d in widget.detections)
            if (d.id != widget.selectedTileId) d,
          for (final d in widget.detections)
            if (d.id != null && d.id == widget.selectedTileId) d,
        ];
        return Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: width,
              height: height,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Image.memory(widget.jpeg, fit: BoxFit.fill),
                  ),
                  for (final detection in ordered)
                    _positionedDetection(context, detection, scale),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _positionedDetection(
    BuildContext context,
    TileDetection detection,
    double scale,
  ) {
    final id = detection.id;
    final selected = id != null && id == widget.selectedTileId;
    final uncertain = id != null && (widget.isUncertain?.call(id) ?? false);
    final outline = selected
        ? TableColors.hot
        : uncertain
            ? kUncertainTileColor
            : Colors.white70;
    final foreground =
        detection.color == 'YELLOW' ? Colors.black87 : Colors.white;
    return Positioned(
      left: (detection.x - detection.width / 2) * scale,
      top: (detection.y - detection.height / 2) * scale,
      width: math.max(16.0, detection.width * scale),
      height: math.max(20.0, detection.height * scale),
      child: GestureDetector(
        key: id == null ? null : ValueKey('box-$id'),
        behavior: HitTestBehavior.opaque,
        onTap: id == null || widget.onTapTile == null
            ? null
            : () => widget.onTapTile!(id),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: selected ? outline.withValues(alpha: 0.25) : null,
            border: Border.all(color: outline, width: selected ? 3 : 1.5),
            borderRadius: BorderRadius.circular(3),
          ),
          child: Align(
            alignment: Alignment.topLeft,
            child: ColoredBox(
              color: colorForTile(detection.color).withValues(alpha: 0.85),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Text(
                  detection.shortLabel,
                  style: TextStyle(
                    color: foreground,
                    fontWeight: FontWeight.bold,
                    fontSize: 10,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

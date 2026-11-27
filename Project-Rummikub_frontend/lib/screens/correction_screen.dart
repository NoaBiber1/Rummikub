import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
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
import '../widgets/table_set.dart';
import '../widgets/tabletop.dart';
import '../widgets/tile_deck.dart';
import '../widgets/tile_widget.dart';
import 'result_screen.dart';

/// Human-in-the-loop editor, drawn as the player's view of the table: sets
/// lie on it, the rack stands in front, the pool's stacks along the horizon.
///
/// Tiles are dragged between sets and the rack (or tapped, then placed with a
/// `+` slot). The pool is the deck: it opens a tray of new tiles to drag in,
/// and takes back any tile dropped on it. Tiles are edited or deleted with
/// their own hover buttons, not by tapping them. Invalid sets get a red
/// outline. Tiles recognition was unsure of are outlined, and a stepper walks
/// through them; the recognized photos with their boxes are one toggle away.
class CorrectionScreen extends StatefulWidget {
  const CorrectionScreen(
      {super.key, this.arenaChallenge, this.firebaseService});

  final ArenaChallenge? arenaChallenge;

  /// Test seam for the `vision_corrections` write; defaults to Firestore.
  final FirebaseService? firebaseService;

  bool get isArena => arenaChallenge != null;

  @override
  State<CorrectionScreen> createState() => _CorrectionScreenState();
}

class _CorrectionScreenState extends State<CorrectionScreen> {
  static const _ink = Color(0xFF4A3520);
  static const _wood = Color(0xFF8A5A2D);

  bool _isBusy = false;
  String? _selectedTileId;
  String? _selectedSetId;

  /// A new tile taken in hand from the deck tray, as (color, value).
  (String, int)? _deckPick;
  bool _deckOpen = false;

  /// The review stepper is open; [_reviewSkips] uncertain tiles were skipped.
  bool _reviewing = false;
  int _reviewSkips = 0;

  bool _showPhotos = false;

  /// A tile is in hand: one picked on the table or the rack, or from the deck.
  bool get _hasSelection => _selectedTileId != null || _deckPick != null;

  @override
  void initState() {
    super.initState();
    if (!widget.isArena) {
      context.read<GameProvider>().startCorrectionTimer();
    }
  }

  void _clearSelection() {
    setState(() {
      _selectedTileId = null;
      _selectedSetId = null;
      _deckPick = null;
    });
  }

  Future<void> _onSolvePressed(GameState currentState) async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      final game = context.read<GameProvider>();
      final result = await game.api.solveBoard(currentState);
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
      );
    } on FormatException catch (error) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message)),
      );
      return;
    }

    setState(() => _isBusy = true);
    try {
      await Navigator.push<void>(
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
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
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

  /// Selects [tile]; tapping the selected tile again deselects it. Editing
  /// goes through the tile's own Edit button, never a tap.
  void _onTileTap(Tile tile, {String? setId}) {
    if (_selectedTileId == tile.id && _selectedSetId == setId) {
      _clearSelection();
      return;
    }
    setState(() {
      _selectedTileId = tile.id;
      _selectedSetId = setId;
      _deckPick = null;
    });
  }

  /// Takes a deck tile in hand; picking it again puts it back.
  void _onDeckPick(String color, int value) {
    if (_deckPick == (color, value)) return _clearSelection();
    setState(() {
      _deckPick = (color, value);
      _selectedTileId = null;
      _selectedSetId = null;
    });
  }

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

  /// Puts the tile in hand on [destination].
  void _onDrop(TileDestination destination) {
    final game = context.read<GameProvider>();
    final pick = _deckPick;
    if (pick != null) {
      game.addTile(Tile(color: pick.$1, value: pick.$2), destination);
    } else if (_selectedTileId != null) {
      game.moveTile(
        tileId: _selectedTileId!,
        fromSetId: _selectedSetId,
        destination: destination,
      );
    } else {
      return;
    }
    _clearSelection();
  }

  /// A tile dragged onto [destination]: a deck tile is added, others move.
  void _onDragged(TileDrag drag, TileDestination destination) {
    final game = context.read<GameProvider>();
    final tile = drag.tile;
    if (drag.fromDeck) {
      game.addTile(Tile(color: tile.color, value: tile.value), destination);
    } else {
      game.moveTile(
        tileId: tile.id,
        fromSetId: drag.fromSetId,
        destination: destination,
      );
    }
    _clearSelection();
  }

  /// A tile dragged back onto the deck leaves the game.
  void _onReturned(TileDrag drag) {
    context.read<GameProvider>().deleteTile(drag.tile, setId: drag.fromSetId);
    _clearSelection();
  }

  /// The New set spot: takes the tile in hand, else adds an empty set.
  void _onNewSet() {
    if (_hasSelection) return _onDrop(TileDestination.newSet);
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
    _clearSelection();
  }

  /// The tile the review stepper shows, selected so it stands out in place.
  (Tile, String?)? _reviewTarget(GameProvider game) {
    final pending = game.uncertainTiles;
    if (pending.isEmpty) return null;
    return pending[_reviewSkips % pending.length];
  }

  Future<void> _editReviewed(Tile tile, String? setId) async {
    final result = await showDialog<TileEditResult>(
      context: context,
      builder: (_) => TileEditDialog(tile: tile),
    );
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
        final stateError = !boardValid
            ? boardError
            : !countsValid
                ? countsError
                : null;
        final hasTiles = !gameState.isBoardEmpty || !gameState.isRackEmpty;
        final canSubmit =
            !groupingOff && stateError == null && hasTiles && !_isBusy;
        final showSubmit = !groupingOff || widget.isArena;
        final uncertain = gameProvider.uncertainTiles;
        final reviewTarget = _reviewing ? _reviewTarget(gameProvider) : null;
        final selectedTileId = reviewTarget?.$1.id ?? _selectedTileId;
        final selectedSetId =
            reviewTarget != null ? reviewTarget.$2 : _selectedSetId;
        final hint = groupingOff
            ? 'Raw detections, not grouped into sets. Hover a tile to edit or '
                'delete it.'
            : _hasSelection
                ? 'Tap a + slot on a set or the rack, or New set, to place '
                    'the tile. Tap the tile again to cancel.'
                : 'Drag tiles between sets and the rack. Hover a tile to edit '
                    'or delete it; ✂ splits its set after it. The stacks up '
                    'top add tiles, and take back any tile dropped on them.';

        return Stack(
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
                  widget.isArena ? 'Challenge' : 'Correct Tiles',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                actions: [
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
                          painter: TabletopPainter(horizon: top + 30, gap: 160),
                        ),
                      ),
                      Column(
                        children: [
                          SizedBox(height: top),
                          SizedBox(
                            height: 90,
                            child: Center(
                              child: DeckButton(
                                key: const Key('deck'),
                                open: _deckOpen,
                                onTap: () =>
                                    setState(() => _deckOpen = !_deckOpen),
                                onTileReturned: _onReturned,
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Row(
                              children: [
                                Expanded(
                                  child: !groupingOff &&
                                          stateError != null &&
                                          hasTiles
                                      ? Row(
                                          children: [
                                            Icon(
                                              Icons.error_outline,
                                              size: 18,
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .error,
                                            ),
                                            const SizedBox(width: 6),
                                            Flexible(
                                              child: Text(
                                                stateError,
                                                key: const ValueKey(
                                                  'state-error',
                                                ),
                                                style: TextStyle(
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .error,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                          ],
                                        )
                                      : Text(
                                          hint,
                                          style: TextStyle(
                                            color: _ink.withValues(alpha: 0.8),
                                            fontSize: 13,
                                          ),
                                        ),
                                ),
                                if (!_reviewing && uncertain.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(left: 8),
                                    child: FilledButton.tonalIcon(
                                      key: const ValueKey('review-uncertain'),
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
                          if (_deckOpen)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: DeckTray(
                                inPlay: _inPlay(gameState),
                                picked: _deckPick,
                                onPick: _onDeckPick,
                                onClose: () =>
                                    setState(() => _deckOpen = false),
                              ),
                            ),
                          Expanded(
                            child: LayoutBuilder(
                              builder: (context, viewport) => ListView(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 8, 16, 16),
                                children: [
                                  if (gameProvider.lastVisionDebug != null)
                                    Text(
                                      gameProvider.lastVisionDebug!,
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                  if (VisionConfig.debugDump && dump != null)
                                    Align(
                                      alignment: Alignment.centerLeft,
                                      child: OutlinedButton.icon(
                                        onPressed: () =>
                                            _exportRoboflowDump(dump),
                                        icon: const Icon(Icons.download),
                                        label:
                                            const Text('Download JPEG + JSON'),
                                      ),
                                    ),
                                  if (_reviewing)
                                    _ReviewCard(
                                      target: reviewTarget,
                                      remaining: uncertain.length,
                                      onConfirm: (tile) =>
                                          gameProvider.confirmTile(tile.id),
                                      onEdit: _editReviewed,
                                      onSkip: () =>
                                          setState(() => _reviewSkips++),
                                      onDone: _endReview,
                                    ),
                                  if (dump != null &&
                                      (_showPhotos || groupingOff)) ...[
                                    const SizedBox(height: 12),
                                    for (final (label, jpeg, detections) in [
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
                                          selectedTileId: selectedTileId,
                                          isUncertain: (id) => uncertain.any(
                                            (entry) => entry.$1.id == id,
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
                                        for (final set in gameState.board)
                                          for (final tile in set.tiles)
                                            (tile, set.id),
                                      ],
                                    )
                                  else
                                    // Shrinks to stay above the rack: the list
                                    // padding and the gap above take 32 px.
                                    FitBoard(
                                      key: const Key('fit_board'),
                                      maxHeight: viewport.maxHeight - 32,
                                      child: _board(
                                        gameProvider,
                                        selectedTileId: selectedTileId,
                                        selectedSetId: selectedSetId,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          RackWidget(
                            tiles: gameState.rack,
                            selectedTileId:
                                selectedSetId == null ? selectedTileId : null,
                            isUncertain: gameProvider.isUncertain,
                            onTileTap: _onTileTap,
                            onTileEdited: (original, updated) =>
                                gameProvider.replaceTile(original, updated),
                            onTileDeleted: (tile) =>
                                gameProvider.deleteTile(tile),
                            onClear: () => gameProvider.updateRack(const []),
                            // A rack tile in hand has nowhere new to go there.
                            onPlaceHere: _hasSelection &&
                                    (_selectedTileId == null ||
                                        _selectedSetId != null)
                                ? () => _onDrop(TileDestination.rack)
                                : null,
                            onTileDropped: (drag) =>
                                _onDragged(drag, TileDestination.rack),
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
                  ? FloatingActionButton.extended(
                      backgroundColor:
                          canSubmit ? _wood : const Color(0xFFBDAE95),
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
                    )
                  : null,
            ),
            if (_isBusy)
              const Positioned.fill(
                child: AbsorbPointer(
                  child: ColoredBox(
                    color: Color(0x80000000),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  /// The sets lying on the table, then a free spot for a new one.
  Widget _board(
    GameProvider game, {
    required String? selectedTileId,
    required String? selectedSetId,
  }) {
    final board = game.gameState.board;
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 24,
      runSpacing: 6,
      children: [
        for (final (index, set) in board.indexed)
          TableSet(
            key: ValueKey(set.id),
            tileSet: set,
            selectedTileId: selectedSetId == set.id ? selectedTileId : null,
            isUncertain: game.isUncertain,
            onTileTap: (tile) => _onTileTap(tile, setId: set.id),
            onTileEdited: (original, updated) =>
                game.replaceTile(original, updated, setId: set.id),
            onTileDeleted: (tile) => game.deleteTile(tile, setId: set.id),
            onSplitAfter: (index) {
              game.splitSet(set.id, index + 1);
              _clearSelection();
            },
            onUniteWithNext: index == board.length - 1
                ? null
                : () {
                    game.mergeWithNextSet(set.id);
                    _clearSelection();
                  },
            onAutoSplit: !_hasSelection &&
                    set.isInvalid &&
                    (SetValidator.splitIntoValidSets(set.tiles)?.length ?? 0) >
                        1
                ? () => game.autoSplitSet(set.id)
                : null,
            onDelete: () => game.removeSetFromBoard(set.id),
            // A set tile in hand is already in its own set.
            onPlaceHere: _hasSelection &&
                    (_selectedTileId == null || _selectedSetId != set.id)
                ? () => _onDrop(
                      TileDestination.insertIntoSet(set.id, set.tiles.length),
                    )
                : null,
            onTileDropped: (drag, at) =>
                _onDragged(drag, TileDestination.insertIntoSet(set.id, at)),
          ),
        NewSetSlot(
          key: const Key('add_set'),
          onTap: _onNewSet,
          onTileDropped: (drag) => _onDragged(drag, TileDestination.newSet),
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
            selected:
                entry.$1.id == _selectedTileId && _selectedSetId == entry.$2,
            uncertain: game.isUncertain(entry.$1),
            onTap: () => _onTileTap(entry.$1, setId: entry.$2),
            onEdit: (updated) {
              game.replaceTile(entry.$1, updated, setId: entry.$2);
              _clearSelection();
            },
            onDelete: () {
              game.deleteTile(entry.$1, setId: entry.$2);
              _clearSelection();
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
  final void Function(Tile tile, String? setId) onEdit;
  final VoidCallback onSkip;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final target = this.target;
    return Card(
      key: const ValueKey('review-card'),
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: target == null
            ? Row(
                children: [
                  const Icon(Icons.check_circle_outline),
                  const SizedBox(width: 12),
                  const Expanded(child: Text('All uncertain tiles reviewed.')),
                  TextButton(onPressed: onDone, child: const Text('Close')),
                ],
              )
            : Row(
                children: [
                  TileView(tile: target.$1, uncertain: true),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$remaining left to review',
                          style: theme.textTheme.titleSmall,
                        ),
                        Text(
                          '${target.$2 == null ? 'Rack' : 'Board'} tile, '
                          '${((target.$1.confidence ?? 0) * 100).round()}% sure. '
                          'Is it right?',
                          style: theme.textTheme.bodySmall,
                        ),
                        Wrap(
                          spacing: 4,
                          children: [
                            FilledButton(
                              key: const ValueKey('review-confirm'),
                              onPressed: () => onConfirm(target.$1),
                              child: const Text('Looks right'),
                            ),
                            OutlinedButton(
                              key: const ValueKey('review-edit'),
                              onPressed: () => onEdit(target.$1, target.$2),
                              child: const Text('Fix'),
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
        ? Theme.of(context).colorScheme.primary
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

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
import '../utils/user_messages.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/drag_scroll.dart';
import '../widgets/fit_board.dart';
import '../widgets/free_board.dart';
import '../widgets/phone_correction.dart';
import '../widgets/pool_shelf.dart';
import '../widgets/rack_widget.dart';
import '../widgets/rummikub_tiles.dart';
import '../widgets/table_page.dart';
import '../widgets/table_set.dart';
import '../widgets/tabletop.dart';
import '../widgets/tile_deck.dart';
import '../widgets/tile_picker.dart';
import '../widgets/tile_widget.dart';
import 'results_screen.dart';

/// Human-in-the-loop editor, drawn as the player's view of the table: sets
/// lie on it, the rack stands in front, the pool's stacks along the horizon.
///
/// Everything is done by dragging, as at a real table; tapping a tile does
/// nothing (on a touch screen it shows the tile's pencil). Tiles are dragged
/// between sets, the rack and the bare table, where they start a new set
/// right where they are let go ([FreeBoard]). A set is cut with the Split
/// button under it (held, slid to the cut, let go), and moved or united by
/// dragging its label; held near the top or bottom edge of the table, it
/// scrolls the table to sets out of view ([DragScroll]). A tile's pencil swaps
/// it for the right one. The rack's Sort orders it.
///
/// The pool stands at the middle of the horizon ([DeckButton]: drop tiles and
/// sets on it to remove them) and opens a low shelf of new tiles in the same
/// place ([PoolShelf]), off the table.
///
/// The table keeps its bounds while it is edited. On a wide window it keeps
/// its scale too, the one at which a full table fits ([tableScale]); Solve
/// stands beside the rack, the notes are in the top bar and the review card on
/// the horizon. On a screen too narrow for the shelf it opens over the table,
/// and gets out of the way while something is dragged.
///
/// A phone, upright or on its side, gets a layout of its own, made for tapping
/// ([PhoneCorrection]); the rest of this screen's window sizes share this one.
///
/// Invalid sets get a red outline. So do tiles there are more of than one
/// Rummikub set has (a third copy, a third joker: usually a misread tile),
/// with one line saying which; both go as soon as the
/// conflict is fixed. Everything that still keeps the table from being
/// solved is listed when Solve (or Submit) is pressed. First meld is a checkbox at the top, part of the
/// game's state. Tiles recognition was unsure of are outlined, and a stepper
/// walks through them; the recognized photos with their boxes are one toggle
/// away.
class CorrectionScreen extends StatefulWidget {
  const CorrectionScreen(
      {super.key,
      this.arenaChallenge,
      this.challengeNumber,
      this.firebaseService});

  final ArenaChallenge? arenaChallenge;

  /// The challenge's number on the community list, for the title.
  final int? challengeNumber;

  /// Test seam for the `vision_corrections` write; defaults to Firestore.
  final FirebaseService? firebaseService;

  bool get isArena => arenaChallenge != null;

  @override
  State<CorrectionScreen> createState() => _CorrectionScreenState();
}

class _CorrectionScreenState extends State<CorrectionScreen> {
  static const _ink = TableColors.ink;

  /// From this width on Solve stands beside the rack, not under it.
  static const _wideFrom = 1000.0;

  /// Kept free on both sides of the rack for it, so the rack stays centered.
  static const _besideRack = 150.0;

  /// The strip along the horizon where the pool stands.
  static const _horizonHeight = 90.0;

  final _boardKey = GlobalKey();
  final _boardScroll = ScrollController();

  bool _isBusy = false;

  /// Being dragged right now.
  TileDrag? _dragging;
  bool _deckOpen = false;
  String _deckColor = 'RED';

  /// The review stepper is open; [_reviewSkips] uncertain tiles were skipped.
  bool _reviewing = false;
  int _reviewSkips = 0;

  /// The tile whose box was tapped in a recognition photo, to find it here.
  String? _spotlight;

  /// The rack's Sort orders by value next (groups), else by color (runs).
  bool _sortByValueNext = false;

  late final GameProvider _game;

  /// [GameProvider.revision] right after the removal the shown "Removed …"
  /// snackbar names; null when none is shown. Any later change hides it, so
  /// its Undo can only take back that removal.
  int? _removalRevision;

  @override
  void initState() {
    super.initState();
    _game = context.read<GameProvider>()..addListener(_onGameChanged);
    if (!widget.isArena) _game.startCorrectionTimer();
  }

  @override
  void dispose() {
    _game.removeListener(_onGameChanged);
    _boardScroll.dispose();
    super.dispose();
  }

  void _onGameChanged() {
    final shown = _removalRevision;
    if (shown == null || _game.revision == shown) return;
    _removalRevision = null;
    if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
  }

  static String _tileName(Tile tile) {
    if (tile.color == 'JOKER') return 'Joker';
    final color = tile.color[0] + tile.color.substring(1).toLowerCase();
    return '$color ${tile.value}';
  }

  /// After a removal: says what went, with an Undo that brings it back. It
  /// replaces any snackbar shown now instead of waiting behind it.
  void _showRemoved(String what) {
    final revision = _game.revision;
    final messenger = ScaffoldMessenger.of(context)..removeCurrentSnackBar();
    _removalRevision = revision;
    messenger
        .showSnackBar(SnackBar(
          key: const ValueKey('removed-snackbar'),
          content: Text('Removed $what'),
          persist: false,
          duration: const Duration(seconds: 5),
          action: SnackBarAction(
            key: const ValueKey('removed-undo'),
            label: 'Undo',
            onPressed: () {
              if (_game.revision == revision) _game.undo();
            },
          ),
        ))
        .closed
        .then((_) {
      if (_removalRevision == revision) _removalRevision = null;
    });
  }

  static String _countTiles(int n) => n == 1 ? '1 tile' : '$n tiles';

  /// Deletes [tile] from the rack or [setId], with an Undo.
  void _deleteTile(Tile tile, {String? setId}) {
    final before = _game.revision;
    _game.deleteTile(tile, setId: setId);
    if (_game.revision != before) _showRemoved(_tileName(tile));
  }

  /// Asks first (unless the rack is empty already); Undo brings it back.
  Future<void> _onClearRack() async {
    final count = _game.gameState.rack.length;
    if (count == 0) return;
    if (!await confirmClearRack(context, count) || !mounted) return;
    _game.updateRack(const []);
    _showRemoved('${_countTiles(count)} from the rack');
  }

  /// What keeps [state] from being solved (or submitted), in plain words;
  /// empty when it is ready. Shown only when the player asks to go on.
  static List<String> _problems(GameState state) {
    final invalid = state.board.where((s) => s.isInvalid).length;
    final (boardValid, boardError) = SetValidator.validateBoard(state.board);
    final (countsValid, countsError) = SetValidator.validateTileCounts(state);
    return [
      if (invalid == 1)
        'One set on the table is not a valid run or group yet. It is '
            'outlined in red.'
      else if (invalid > 1)
        '$invalid sets on the table are not valid runs or groups yet. They '
            'are outlined in red.'
      else if (!boardValid)
        boardError,
      if (!countsValid) countsError,
    ];
  }

  /// Explains why the board cannot go on yet; the player keeps editing.
  Future<void> _showProblems(List<String> problems) {
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('problems-dialog'),
        backgroundColor: TableColors.cream,
        icon: const Icon(Icons.info_outline, color: TableColors.wood),
        title: Text(
          widget.isArena ? 'Not ready to submit' : 'Not ready to solve',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final problem in problems)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 7, right: 8),
                      child: Icon(Icons.circle, size: 6, color: _ink),
                    ),
                    Expanded(
                      child: Text(
                        problem,
                        style: const TextStyle(color: _ink, height: 1.35),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        actions: [
          FilledButton(
            key: const ValueKey('problems-ok'),
            onPressed: () => Navigator.pop(context),
            child: const Text('Keep editing'),
          ),
        ],
      ),
    );
  }

  /// Solve (or Submit): goes on when the table is ready, else says why not.
  void _onGo() {
    // An empty set never held a tile: it goes instead of blocking the move.
    final game = context.read<GameProvider>()..dropEmptySets();
    final state = game.gameState;
    final problems = _problems(state);
    if (problems.isNotEmpty) {
      _showProblems(problems);
      return;
    }
    widget.isArena ? _onArenaSubmit(state) : _onSolvePressed(state);
  }

  Future<void> _onSolvePressed(GameState currentState) async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      final game = context.read<GameProvider>();
      final firstMeld = game.firstMeld;
      // The server saves the game, publishes the challenge and credits the
      // leaderboard as it solves (record: true).
      final result = await game.api
          .solveBoard(currentState, firstMeld: firstMeld, record: true);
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
      // Nothing is applied while the result is shown: the player picks one
      // of the solutions and plays it, or leaves the board as it is.
      final next = await Navigator.push<SolveNext>(
        context,
        MaterialPageRoute(
          builder: (_) => ResultsScreen(
            beforeState: result.originalState,
            moves: result.moves,
            timedOut: result.timedOut,
            executionTimeMs: result.executionTimeMs,
            firstMeld: firstMeld,
            solveRecord: result.record,
          ),
        ),
      );
      if (!mounted) return;
      // Only the solution the player picked is applied.
      final played = next?.move;
      if (played != null) {
        // One undo step: Undo goes back to the board before the solve.
        game.applySolution(played.state);
        // Opened: from here on the whole board may be used.
        if (played.tilesUsedFromRack > 0) game.firstMeld = false;
      }
      if (next != null && next.nextTurn) {
        // On to the Play screen for the next photos.
        game.startNextTurn();
        Navigator.of(context).popUntil((route) => route.isFirst);
        return;
      }
      // Apply: this screen now shows the board after the move. Start over
      // (Don't apply) or Back: nothing was applied, so it still shows the
      // board as it was before Solve, and a wrong tile can still be fixed
      // and solved again.
    } catch (error, stack) {
      logError('Solve failed', error, stack);
      if (!mounted) return;
      _showError(error);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  /// Ends the game and goes back to the capture screen, ready for new photos.
  Future<void> _onEndGame() async {
    if (!await confirmEndGame(context) || !mounted) return;
    context.read<GameProvider>().endGame();
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  /// Checks the attempt here first, like the backend's `challenge_scoring.py`,
  /// so an illegal board is refused at once; the result screen then sends it
  /// to `/arena/submit`, whose score is the one that counts.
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
      await _showProblems([error.message]);
      return;
    }
    if (!mounted) return;

    setState(() => _isBusy = true);
    try {
      final next = await Navigator.push<ChallengeNext>(
        context,
        MaterialPageRoute(
          builder: (_) => ResultsScreen(
            beforeState: challenge.initialState,
            // The player's own board, as the page's single move.
            moves: [
              SolveMove(state: currentState, tilesUsedFromRack: placed),
            ],
            algorithmScore: challenge.algorithmScore,
            challengeId: challenge.id,
            algorithmAfterState: challenge.algorithmAfterState,
            relativeScore:
                ChallengeScoring.score(placed, challenge.algorithmScore),
            firstMeld: challenge.firstMeld,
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

  /// The goal, and how far the player is, where the pool stands otherwise.
  /// [short] fits a phone in one line.
  Widget _goals(GameState state, {bool short = false}) {
    final challenge = widget.arenaChallenge!;
    final target = challenge.algorithmScore;
    final placed = _placedNow(state);
    return Wrap(
      key: const ValueKey('challenge-goal'),
      spacing: 8,
      runSpacing: 4,
      alignment: WrapAlignment.center,
      children: [
        TablePill(
          short
              ? 'Goal: over $target'
              : 'Beat the algorithm: more than $target',
          icon: Icons.smart_toy_outlined,
          background: TableColors.cream,
        ),
        TablePill(
          'Placed: $placed',
          key: const ValueKey('challenge-placed'),
          icon: placed > target ? Icons.check : Icons.south_east,
          background: placed > target ? TablePill.gold : TableColors.tan,
        ),
        if (challenge.firstMeld)
          TablePill(
            short ? 'First meld · 30+' : 'First meld · 30+ points',
            background: TablePill.gold,
          ),
      ],
    );
  }

  void _showError(Object error) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(userMessageFor(error)),
        backgroundColor: Theme.of(context).colorScheme.error,
      ),
    );
  }

  /// A box tapped in a recognition photo: its tile stands out here, until
  /// the same box is tapped again.
  void _spotlightTile(String tileId) =>
      setState(() => _spotlight = _spotlight == tileId ? null : tileId);

  /// Opens both recognition photos over the screen, each fitted whole into
  /// its half (side by side on a wide window, one above the other on a
  /// narrow one), with pinch or scroll to zoom. Tapping a box closes them
  /// and marks its tile on the table or in the rack.
  Future<void> _showPhotos(
    RoboflowDebugDump dump, {
    String? marked,
    Set<String> uncertainIds = const {},
  }) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => _PhotosDialog(
        dump: dump,
        selectedTileId: marked,
        isUncertain: uncertainIds.contains,
        onTapTile: (id) {
          Navigator.pop(dialogContext);
          _spotlightTile(id);
        },
      ),
    );
  }

  /// Puts the challenge back as it was published.
  void _onResetArena() {
    context
        .read<GameProvider>()
        .beginArena(widget.arenaChallenge!.initialState);
    setState(() => _dragging = null);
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

  RenderFreeBoard? get _boardRender =>
      _boardKey.currentContext?.findRenderObject() as RenderFreeBoard?;

  /// The spot on the table where [drag], let go at [pointer] (global), puts
  /// down a set: its tiles lie where they were let go.
  Offset? _tableSpot(TileDrag drag, Offset pointer) {
    final board = _boardRender;
    if (board == null || !board.attached) return null;
    return board.globalToLocal(pointer) - TableSet.grabPoint(drag);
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
    _keepTable(
      put: destination.at != null,
      touched: setId != null || destination.kind != TileDestKind.rack,
    );
    if (drag.fromDeck) {
      final tile = drag.tiles.single;
      game.addTile(Tile(color: tile.color, value: tile.value), destination);
    } else if (drag.wholeSet && destination.kind == TileDestKind.newSet) {
      final at = destination.at;
      at == null
          ? game.moveSet(
              setId!, destination.index ?? game.gameState.board.length)
          : game.placeSet(setId!, at);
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

  /// Once the player arranges the table, every set stays where it lies: when
  /// one is [put] down somewhere, and on a table with fixed bounds whenever
  /// one is [touched] at all, so joining two sets does not shuffle the rest.
  void _keepTable({required bool put, required bool touched}) {
    final board = _boardRender;
    if (board == null || !(put || (touched && board.bounded))) return;
    context.read<GameProvider>().pinSets(board.spots);
  }

  /// What is dropped on the deck leaves the game.
  void _onReturned(TileDrag drag) {
    final game = context.read<GameProvider>();
    _keepTable(put: false, touched: drag.fromSetId != null);
    final before = game.revision;
    final String what;
    if (drag.wholeSet) {
      final size = game.gameState.board
          .firstWhere((s) => s.id == drag.fromSetId,
              orElse: () => TileSet(type: 'INVALID', tiles: []))
          .tiles
          .length;
      game.removeSetFromBoard(drag.fromSetId!);
      what = 'set of ${_countTiles(size)}';
    } else {
      game.deleteTiles(
        [for (final tile in drag.tiles) tile.id],
        setId: drag.fromSetId,
      );
      what = drag.tiles.length == 1
          ? _tileName(drag.tiles.single)
          : _countTiles(drag.tiles.length);
    }
    _dropDone();
    if (game.revision != before) _showRemoved(what);
  }

  void _dropDone() => setState(() => _dragging = null);

  bool _onDragNotification(TileDragNotification notification) {
    setState(() => _dragging = notification.drag);
    return true;
  }

  void _onSortRack() {
    context.read<GameProvider>().sortRack(byValue: _sortByValueNext);
    setState(() => _sortByValueNext = !_sortByValueNext);
  }

  /// How editing works, for whoever asks (the help button).
  String get _howTo => groupingOff
      ? 'Raw detections, not grouped into sets. Hover a tile to change it.'
      : widget.arenaChallenge?.firstMeld ?? false
          ? 'First meld: leave the sets on the table, and lay new sets worth '
              '30 points or more from your rack. Drag tiles onto the table to '
              'start a set.'
          : widget.isArena
              ? 'Place as many rack tiles as you can. Drag tiles anywhere on '
                  'the table, and sets by their label. Tiles that started on '
                  'the table must stay on it.'
              : 'Drag tiles onto the table to start a set, onto a set to add '
                  'them, or onto the pool to remove them. Drag a set by the '
                  'strip above it to move it, or onto another set to join them. Hold it '
                  'near the top or bottom of the table to scroll to a set '
                  'further away. To split a set, hold Split under it, slide '
                  'it to where the set should be cut and let go. Use a '
                  "tile's pencil to change it.";

  /// The same on a phone, where a tap does it all.
  String get _howToOnPhone => [
        if (widget.arenaChallenge?.firstMeld ?? false)
          'First meld: leave the sets on the table, and lay new sets worth 30 '
              'points or more from your rack.'
        else if (widget.isArena)
          'Place as many rack tiles as you can. Tiles that started on the '
              'table must stay on it.',
        'Tap a set to open it. Then tap a pair of scissors to cut it there, '
            'or Move set and the place it goes to: another set, to join '
            'them, or the bare table.',
        'Tap a tile of the open set, or of the rack, and then the place it '
            'goes to: a set, the bare table for a new set, or the rack.',
        if (!widget.isArena)
          'While a tile waits for its place you can also change or remove it. '
              'Add tiles brings in new ones.',
        'Or hold a tile, or the label of an open set, and drag it. Near the '
            'top or bottom the table scrolls along.',
      ].join('\n\n');

  Future<void> _showHowTo(String text) => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: TableColors.cream,
          scrollable: true,
          title: const Text('Arranging the table'),
          content: Text(
            text,
            style: const TextStyle(color: _ink, height: 1.4),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Got it'),
            ),
          ],
        ),
      );

  String get _title => !widget.isArena
      ? 'Correct Tiles'
      : widget.challengeNumber == null
          ? 'Challenge'
          : 'Challenge #${widget.challengeNumber}';

  bool get groupingOff =>
      VisionParser.disableSpatialGrouping &&
      context.read<GameProvider>().visionOutput != null;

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

  void _endReview() => setState(() => _reviewing = false);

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
      _deleteTile(tile, setId: setId);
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
        final groupingOff = this.groupingOff;
        final dump = gameProvider.lastRoboflowDump;
        final hasTiles = !gameState.isBoardEmpty || !gameState.isRackEmpty;
        final canGo = !groupingOff && hasTiles && !_isBusy;
        final showSubmit = !groupingOff || widget.isArena;
        final uncertain = gameProvider.uncertainTiles;
        final conflicts = gameProvider.tileCountConflicts;
        final reviewTarget = _reviewing ? _reviewTarget(gameProvider) : null;
        // The tile that stands out: the one under review, else the one whose
        // box was tapped in a photo.
        final marked = reviewTarget?.$1.id ?? _spotlight;
        final width = MediaQuery.sizeOf(context).width;
        final narrow = width < 600;
        final wide = width >= _wideFrom;
        final phone =
            usesPhoneLayout(MediaQuery.sizeOf(context)) && !groupingOff;
        final go = FloatingActionButton.extended(
          key: const ValueKey('go'),
          backgroundColor: canGo ? TableColors.wood : TableColors.woodDisabled,
          foregroundColor: Colors.white,
          onPressed: canGo ? _onGo : null,
          icon: Icon(widget.isArena ? Icons.check : Icons.play_arrow),
          label: Text(widget.isArena ? 'Submit' : 'Solve'),
        );

        void showPhotos() => _showPhotos(
              dump!,
              marked: marked,
              uncertainIds: {for (final entry in uncertain) entry.$1.id},
            );
        final undo =
            _isBusy || !gameProvider.canUndo ? null : gameProvider.undo;

        return Theme(
          data: wide ? _wideTheme(width) : tableTheme,
          child: NotificationListener<TileDragNotification>(
            onNotification: _onDragNotification,
            child: Stack(
              children: [
                if (phone)
                  _phone(
                    gameProvider,
                    marked: marked,
                    reviewTarget: reviewTarget,
                    onUndo: undo,
                    onGo: canGo ? _onGo : null,
                    onPhotos: dump == null ? null : showPhotos,
                  )
                else
                  Scaffold(
                    extendBodyBehindAppBar: true,
                    backgroundColor: const Color(0xFFE6D8BC),
                    appBar: AppBar(
                      backgroundColor: Colors.transparent,
                      surfaceTintColor: Colors.transparent,
                      elevation: 0,
                      scrolledUnderElevation: 0,
                      foregroundColor: _ink,
                      title: Row(
                        children: [
                          Flexible(
                            child: Text(
                              _title,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          // In the bar, so they come and go without moving the
                          // table.
                          if (wide && conflicts.isNotEmpty)
                            Flexible(
                              flex: 3,
                              child: _ConflictLine(
                                UserMessages.tooManyCopies(conflicts),
                                inBar: true,
                              ),
                            ),
                          if (wide && !_reviewing && uncertain.isNotEmpty) ...[
                            const SizedBox(width: 16),
                            Flexible(child: _reviewButton(uncertain.length)),
                          ],
                        ],
                      ),
                      actions: [
                        IconButton(
                          key: const ValueKey('undo'),
                          tooltip: 'Undo',
                          icon: const Icon(Icons.undo),
                          onPressed: undo,
                        ),
                        if (!widget.isArena)
                          _FirstMeldBox(
                            value: gameProvider.firstMeld,
                            onChanged: _isBusy
                                ? null
                                : (on) => gameProvider.firstMeld = on,
                          ),
                        IconButton(
                          key: const ValueKey('how-to'),
                          tooltip: _howTo,
                          icon: const Icon(Icons.help_outline),
                          onPressed: () => _showHowTo(_howTo),
                        ),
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
                            tooltip: 'View photos',
                            icon: const Icon(Icons.photo_outlined),
                            onPressed: showPhotos,
                          ),
                        // A phone has room for the icon alone.
                        if (!widget.isArena && narrow)
                          IconButton(
                            key: const ValueKey('end-game'),
                            tooltip: 'End game',
                            onPressed: _isBusy ? null : _onEndGame,
                            icon: const Icon(Icons.stop_circle_outlined),
                          )
                        else if (!widget.isArena)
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
                      // Below the transparent app bar, which the wall runs
                      // behind.
                      builder: (context) {
                        final top = MediaQuery.paddingOf(context).top;
                        final table = _table(gameProvider, marked, wide: wide);
                        final rack = _rack(gameProvider, marked);
                        final shelfFits = width >= PoolShelf.inlineWidth;
                        final shelfOpen = _deckOpen && !widget.isArena;
                        final card = wide && _reviewing && _dragging == null
                            // The band keeps its height, so a large text size
                            // makes the card smaller, not cut off.
                            ? FittedBox(
                                fit: BoxFit.scaleDown,
                                child: SizedBox(
                                  width: math.min(760, width - 32),
                                  child: _reviewCard(gameProvider, reviewTarget,
                                      bare: true),
                                ),
                              )
                            : null;
                        return Stack(
                          children: [
                            Positioned.fill(
                              child: CustomPaint(
                                painter: TabletopPainter(
                                  horizon: top + 24,
                                  // Clear of what stands in the middle.
                                  gap: card != null
                                      ? 740
                                      : shelfOpen && shelfFits
                                          ? PoolShelf.inlineWidth
                                          : wide && widget.isArena
                                              ? 620
                                              : 160,
                                ),
                              ),
                            ),
                            Positioned.fill(
                              top: top,
                              child: Column(
                                children: [
                                  if (widget.isArena && !wide)
                                    SizedBox(
                                      height: 44,
                                      child: Center(child: _goals(gameState)),
                                    )
                                  else
                                    SizedBox(
                                      key: const ValueKey('horizon'),
                                      height: _horizonHeight,
                                      child: Center(
                                        child: card ??
                                            (widget.isArena
                                                ? _goals(gameState)
                                                : shelfOpen && shelfFits
                                                    ? _shelf(gameState)
                                                    : _pool()),
                                      ),
                                    ),
                                  if (groupingOff) _ungroupedNote(),
                                  if (!wide) ...[
                                    if (conflicts.isNotEmpty)
                                      _ConflictLine(
                                        UserMessages.tooManyCopies(conflicts),
                                      ),
                                    if (!_reviewing && uncertain.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 16),
                                        child: Align(
                                          alignment: Alignment.centerRight,
                                          child: _reviewButton(uncertain.length),
                                        ),
                                      ),
                                    if (_reviewing)
                                      _reviewCard(gameProvider, reviewTarget),
                                  ],
                                  Expanded(
                                    child: Stack(
                                      children: [
                                        Positioned.fill(child: table),
                                        if (shelfOpen && !shelfFits)
                                          _shelfOverTable(gameState),
                                      ],
                                    ),
                                  ),
                                  if (wide)
                                    Stack(
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: _besideRack),
                                          child: rack,
                                        ),
                                        if (showSubmit)
                                          Positioned(
                                            right: 24,
                                            bottom: 26,
                                            child: go,
                                          ),
                                      ],
                                    )
                                  else ...[
                                    rack,
                                    if (showSubmit) const SizedBox(height: 72),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    floatingActionButtonLocation:
                        FloatingActionButtonLocation.centerFloat,
                    floatingActionButton: showSubmit && !wide ? go : null,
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

  /// The whole screen on a phone: the same edits, laid out for a thumb.
  Widget _phone(
    GameProvider game, {
    required String? marked,
    required (Tile, String?)? reviewTarget,
    required VoidCallback? onUndo,
    required VoidCallback? onGo,
    required VoidCallback? onPhotos,
  }) {
    final arena = widget.isArena;
    final conflicts = game.tileCountConflicts;
    final uncertain = game.uncertainTiles.length;
    return PhoneCorrection(
      title: _title,
      state: game.gameState,
      canChange: !arena,
      menu: [
        if (!arena)
          PhoneMenuItem(
            key: const ValueKey('first-meld'),
            label: 'First meld (30+)',
            icon: Icons.looks_one_outlined,
            checked: game.firstMeld,
            onPressed:
                _isBusy ? null : () => game.firstMeld = !game.firstMeld,
          ),
        PhoneMenuItem(
          key: const ValueKey('how-to'),
          label: 'How to arrange the table',
          icon: Icons.help_outline,
          onPressed: () => _showHowTo(_howToOnPhone),
        ),
        if (arena)
          PhoneMenuItem(
            key: const ValueKey('reset-challenge'),
            label: 'Reset',
            icon: Icons.restart_alt,
            onPressed: _isBusy ? null : _onResetArena,
          )
        else
          PhoneMenuItem(
            key: const ValueKey('end-game'),
            label: 'End game',
            icon: Icons.stop_circle_outlined,
            onPressed: _isBusy ? null : _onEndGame,
          ),
      ],
      onUndo: onUndo,
      onPut: _put,
      onReturned: _onReturned,
      onSplit: game.splitSet,
      onAutoSplit: game.autoSplitSet,
      onSort: _onSortRack,
      onClearRack: arena ? null : _onClearRack,
      onChanged: (original, updated, setId) =>
          game.replaceTile(original, updated, setId: setId),
      onDeleted: (tile, setId) => _deleteTile(tile, setId: setId),
      goLabel: arena ? 'Submit' : 'Solve',
      goIcon: arena ? Icons.check : Icons.play_arrow,
      onGo: onGo,
      onPhotos: onPhotos,
      dragging: _dragging,
      markedId: marked,
      onTouched: _spotlight == null
          ? null
          : () => setState(() => _spotlight = null),
      isUncertain: game.isUncertain,
      isInConflict: game.isInConflict,
      uncertainCount: uncertain,
      onReview: _startReview,
      review: _reviewing
          ? PhoneReview(
              target: reviewTarget,
              remaining: uncertain,
              onConfirm: (tile) => game.confirmTile(tile.id),
              onSkip: () => setState(() => _reviewSkips++),
              onDone: _endReview,
            )
          : null,
      warning:
          conflicts.isEmpty ? null : UserMessages.tooManyCopies(conflicts),
      goal: arena ? _goals(game.gameState, short: true) : null,
      debugText: game.lastVisionDebug,
    );
  }

  /// Where the wide window has room for a message that hides nothing: over
  /// the middle of the rack's front lip.
  ThemeData _wideTheme(double width) {
    final side = (width - 380) / 2;
    return tableTheme.copyWith(
      snackBarTheme: tableTheme.snackBarTheme.copyWith(
        behavior: SnackBarBehavior.floating,
        insetPadding: EdgeInsets.fromLTRB(side, 0, side, 4),
      ),
    );
  }

  Widget _ungroupedNote() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Text(
          _howTo,
          style: TextStyle(color: _ink.withValues(alpha: 0.8), fontSize: 13),
        ),
      );

  Widget _reviewButton(int count) => OutlinedButton.icon(
        key: const ValueKey('review-uncertain'),
        onPressed: _startReview,
        icon: const Icon(Icons.help_outline, color: kUncertainTileColor),
        label: Text(
          'Review $count uncertain tile${count == 1 ? '' : 's'}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      );

  Widget _reviewCard(
    GameProvider game,
    (Tile, String?)? target, {
    bool bare = false,
  }) =>
      _ReviewCard(
        target: target,
        remaining: game.uncertainTiles.length,
        bare: bare,
        onConfirm: (tile) => game.confirmTile(tile.id),
        onEdit: _editReviewed,
        onSkip: () => setState(() => _reviewSkips++),
        onDone: _endReview,
      );

  /// Something that can go back to the pool is being dragged.
  bool get _draggingInPlay => _dragging != null && !_dragging!.fromDeck;

  Widget _pool() => DeckButton(
        key: const Key('deck'),
        open: _deckOpen,
        onTap: () => setState(() => _deckOpen = !_deckOpen),
        onTileReturned: _onReturned,
        offerRemoval: _draggingInPlay,
      );

  Widget _shelf(GameState state) => PoolShelf(
        color: _deckColor,
        onColor: (color) => setState(() => _deckColor = color),
        inPlay: _inPlay(state),
        onClose: () => setState(() => _deckOpen = false),
        onTileReturned: _onReturned,
        offerRemoval: _draggingInPlay,
      );

  /// The shelf over the top of the table, whose bounds stay as they are.
  /// While anything is dragged it is out of the way.
  Widget _shelfOverTable(GameState state) {
    final away = _dragging != null;
    return IgnorePointer(
      ignoring: away,
      child: Opacity(
        opacity: away ? 0 : 1,
        child: Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 16),
            child: _shelf(state),
          ),
        ),
      ),
    );
  }

  Widget _rack(GameProvider game, String? marked) {
    final rack = game.gameState.rack;
    return RackWidget(
      tiles: rack,
      selectedTileId: marked,
      isUncertain: game.isUncertain,
      isInConflict: game.isInConflict,
      // A challenge's tiles cannot be changed, removed or cleared.
      onTileEdited: widget.isArena
          ? null
          : (original, updated) => game.replaceTile(original, updated),
      onTileDeleted: widget.isArena ? null : (tile) => _deleteTile(tile),
      onClear: widget.isArena ? null : _onClearRack,
      onSort: _onSortRack,
      sortByValueNext: _sortByValueNext,
      onTileDropped: (drag) => _put(drag, TileDestination.rack),
      onTwoShelves: (top) {
        // The rack as it was drawn, not one changed since.
        if (mounted && identical(rack, game.gameState.rack)) {
          game.shelveRack(top);
        }
      },
    );
  }

  /// The table: a drop on the bare part puts a set down right there.
  Widget _table(GameProvider game, String? marked, {required bool wide}) {
    final dump = game.lastRoboflowDump;
    final debugText = game.lastVisionDebug;
    final uncertain = game.uncertainTiles;
    final padding = wide
        ? const EdgeInsets.fromLTRB(16, 4, 16, 4)
        : const EdgeInsets.fromLTRB(16, 8, 16, 16);
    return DragTarget<TileDrag>(
      onWillAcceptWithDetails: (_) => !groupingOff,
      onAcceptWithDetails: (details) {
        final at = _tableSpot(details.data, details.offset);
        _put(
          details.data,
          at == null ? TileDestination.newSet : TileDestination.newSetHere(at),
        );
      },
      builder: (context, _, __) => LayoutBuilder(
        builder: (context, viewport) {
          final room = Size(
            viewport.maxWidth - padding.horizontal,
            viewport.maxHeight - padding.vertical,
          );
          final scale = wide ? tableScale(room) : null;
          return DragScroll(
            controller: _boardScroll,
            dragging: _dragging != null,
            child: ListView(
              controller: _boardScroll,
              padding: padding,
              children: [
                if (debugText != null)
                  Text(
                    debugText,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                if (VisionConfig.debugDump && dump != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () => _exportRoboflowDump(dump),
                      icon: const Icon(Icons.download),
                      label: const Text('Download JPEG + JSON'),
                    ),
                  ),
                // Without grouping the photos are the reference, so they stay
                // in the list; otherwise they open on top.
                if (dump != null && groupingOff) ...[
                  const SizedBox(height: 12),
                  for (final (label, jpeg, detections) in [
                    ('Table photo', dump.tableJpeg, dump.tableDetections),
                    ('Rack photo', dump.rackJpeg, dump.rackDetections),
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
                        selectedTileId: marked,
                        isUncertain: (id) =>
                            uncertain.any((entry) => entry.$1.id == id),
                        onTapTile: _spotlightTile,
                      ),
                      const SizedBox(height: 12),
                    ],
                ],
                if (groupingOff)
                  _ungroupedTileWrap(
                    tiles: [
                      for (final set in game.gameState.board)
                        for (final tile in set.tiles) (tile, set.id),
                    ],
                  )
                else
                  // Drawn at one size on a wide window; on a narrow one it
                  // shrinks to stay above the rack.
                  FitBoard(
                    key: const Key('fit_board'),
                    maxHeight: room.height,
                    // On a phone small enough for the longest run to be whole.
                    minScale: math.min(
                      0.6,
                      room.width / TableSet.sizeFor(13).width,
                    ),
                    fixedScale: scale,
                    child: _board(
                      game,
                      marked,
                      minHeight: room.height / (scale ?? 1),
                      bounded: wide,
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// The sets lying on the table, each where it was put down.
  Widget _board(GameProvider game, String? marked,
      {required double minHeight, required bool bounded}) {
    final board = game.gameState.board;
    return Stack(
      children: [
        FreeBoard(
          key: _boardKey,
          minHeight: minHeight,
          bounded: bounded,
          split: game.pendingSplit,
          onSplitPlaced: game.placeSplit,
          children: [
            for (final set in board)
              BoardSpot(
                key: ValueKey(set.id),
                id: set.id,
                at: game.setPosition(set.id),
                child: TableSet(
                  tileSet: set,
                  selectedTileIds: {
                    for (final tile in set.tiles)
                      if (tile.id == marked) tile.id,
                  },
                  isUncertain: game.isUncertain,
                  isInConflict: game.isInConflict,
                  onTileEdited: widget.isArena
                      ? null
                      : (original, updated) =>
                          game.replaceTile(original, updated, setId: set.id),
                  onTileDeleted: widget.isArena
                      ? null
                      : (tile) => _deleteTile(tile, setId: set.id),
                  onAutoSplit: set.isInvalid &&
                          (SetValidator.splitIntoValidSets(set.tiles)?.length ??
                                  0) >
                              1
                      ? () => game.autoSplitSet(set.id)
                      : null,
                  onSplit: (at) => game.splitSet(set.id, at),
                  onRemoveSet:
                      set.isEmpty ? () => game.removeEmptySet(set.id) : null,
                  onDropped: (drag, at) =>
                      _put(drag, TileDestination.insertIntoSet(set.id, at)),
                ),
              ),
          ],
        ),
        if (board.isEmpty)
          const Positioned.fill(
            child: IgnorePointer(
              child: Center(
                child: Text(
                  'Drag tiles here to lay a set on the table',
                  key: ValueKey('empty-table'),
                  style: TextStyle(color: TableColors.brown, fontSize: 15),
                ),
              ),
            ),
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
            uncertain: game.isUncertain(entry.$1),
            conflict: game.isInConflict(entry.$1),
            onEdit: (updated) =>
                game.replaceTile(entry.$1, updated, setId: entry.$2),
            onDelete: () => _deleteTile(entry.$1, setId: entry.$2),
          ),
      ],
    );
  }
}

/// The line in the top bar (above the table on a narrow screen) while the
/// position holds more of a tile than one Rummikub set has; the tiles
/// themselves are outlined.
class _ConflictLine extends StatelessWidget {
  const _ConflictLine(this.message, {this.inBar = false});

  final String message;

  /// In the top bar: one line, the whole of it on hover.
  final bool inBar;

  @override
  Widget build(BuildContext context) {
    final line = Container(
      key: const ValueKey('tile-count-warning'),
      constraints: const BoxConstraints(maxWidth: 760),
      margin: EdgeInsets.fromLTRB(16, 0, inBar ? 0 : 16, inBar ? 0 : 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: TableColors.cream,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: kConflictTileColor, width: 1.5),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: kConflictTileColor, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              maxLines: inBar ? 1 : null,
              overflow: inBar ? TextOverflow.ellipsis : null,
              style: TextStyle(
                color: TableColors.ink,
                fontSize: inBar ? 13 : null,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
    return inBar ? Tooltip(message: message, child: line) : line;
  }
}

/// The game's state, at the top of the table: whether the player still has
/// to open (the 30-point first meld), as a checkbox.
class _FirstMeldBox extends StatelessWidget {
  const _FirstMeldBox({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final changed = onChanged;
    return Tooltip(
      message: 'Check until you have opened: Solve then lays only new sets '
          'from your rack, worth 30 points or more.',
      child: InkWell(
        key: const ValueKey('first-meld'),
        borderRadius: BorderRadius.circular(20),
        onTap: changed == null ? null : () => changed(!value),
        child: Padding(
          padding: const EdgeInsets.only(right: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Checkbox(
                value: value,
                visualDensity: VisualDensity.compact,
                activeColor: TableColors.wood,
                side: const BorderSide(color: TableColors.ink, width: 1.5),
                onChanged:
                    changed == null ? null : (on) => changed(on ?? false),
              ),
              const Text(
                'First meld',
                style: TextStyle(
                  color: TableColors.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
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
    this.bare = false,
  });

  /// On the horizon, which has room of its own around it.
  final bool bare;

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
      margin:
          bare ? EdgeInsets.zero : const EdgeInsets.fromLTRB(16, 8, 16, 0),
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
    this.maxHeight = 360,
  });

  final Uint8List jpeg;
  final List<TileDetection> detections;

  /// The tallest the photo is drawn; it is also never taller than the room
  /// it is given, so it is always seen whole.
  final double maxHeight;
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
          height: math.min(220.0, widget.maxHeight),
          width: double.infinity,
          fit: BoxFit.contain,
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxHeight = constraints.hasBoundedHeight
            ? math.min(widget.maxHeight, constraints.maxHeight)
            : widget.maxHeight;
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

/// The recognition photos, table and rack, over the correction screen. Each
/// photo is fitted whole into its pane; pinch or scroll zooms in on it.
class _PhotosDialog extends StatelessWidget {
  const _PhotosDialog({
    required this.dump,
    this.selectedTileId,
    this.isUncertain,
    this.onTapTile,
  });

  final RoboflowDebugDump dump;
  final String? selectedTileId;
  final bool Function(String tileId)? isUncertain;
  final ValueChanged<String>? onTapTile;

  static const _ink = TableColors.ink;

  /// Side by side from this width, one above the other below it.
  static const _sideBySideWidth = 700.0;

  @override
  Widget build(BuildContext context) {
    final photos = [
      ('Table photo', dump.tableJpeg, dump.tableDetections),
      ('Rack photo', dump.rackJpeg, dump.rackDetections),
    ].where((photo) => photo.$3.isNotEmpty).toList();
    return Dialog(
      key: const ValueKey('photos-dialog'),
      backgroundColor: TableColors.cream,
      insetPadding: const EdgeInsets.all(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    photos.isEmpty
                        ? 'No tiles were found in the photos.'
                        : 'Tap a box to find its tile. Pinch or scroll '
                            'to zoom.',
                    style: TextStyle(
                      color: _ink.withValues(alpha: 0.8),
                      fontSize: 13,
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('close-photos'),
                  tooltip: 'Close',
                  color: _ink,
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final sideBySide =
                      constraints.maxWidth >= _sideBySideWidth;
                  final panes = [
                    for (final (index, (label, jpeg, detections))
                        in photos.indexed) ...[
                      if (index > 0)
                        SizedBox(
                          width: sideBySide ? 16 : 0,
                          height: sideBySide ? 0 : 16,
                        ),
                      Expanded(child: _pane(context, label, jpeg, detections)),
                    ],
                  ];
                  return sideBySide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: panes,
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: panes,
                        );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pane(
    BuildContext context,
    String label,
    Uint8List jpeg,
    List<TileDetection> detections,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: Theme.of(context)
              .textTheme
              .titleSmall
              ?.copyWith(color: _ink),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => ClipRect(
              child: InteractiveViewer(
                maxScale: 6,
                child: SizedBox(
                  width: constraints.maxWidth,
                  height: constraints.maxHeight,
                  child: Center(
                    child: _RawDetectionMap(
                      key: ValueKey('photo-$label'),
                      jpeg: jpeg,
                      detections: detections,
                      selectedTileId: selectedTileId,
                      isUncertain: isUncertain,
                      onTapTile: onTapTile,
                      maxHeight: constraints.maxHeight,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

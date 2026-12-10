import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';
import '../config/vision_config.dart';
import '../logic/set_validator.dart';
import '../models/models.dart';
import '../models/tile_sorting.dart';
import '../services/api_service.dart';
import '../services/firebase_service.dart';
import '../services/roboflow_debug_dump.dart';

/// Provider for managing the game state throughout the app.
class GameProvider extends ChangeNotifier {
  GameProvider({ApiService? api}) : _api = api ?? ApiService();

  final ApiService _api;

  GameState _gameState = GameState.empty();
  GameState? _visionOutput;
  int _endedGames = 0;
  int _nextTurns = 0;
  bool _firstMeld = true;

  /// Low-confidence tiles the user confirmed or edited.
  final _reviewedTileIds = <String>{};

  /// Where the player put sets down on the table (top-left, in board
  /// coordinates), by set id. Layout only, like [Tile.rackRow]: sets without
  /// one are laid out by the board.
  final _setPositions = <String, Offset>{};

  /// Correction metrics for `vision_corrections`: time on the correction
  /// screen and edits by kind, since the last recognition.
  final _correctionTimer = Stopwatch();
  final _edits = <String, int>{};

  String? lastVisionDebug;
  RoboflowDebugDump? lastRoboflowDump;

  GameState get gameState => _gameState;

  /// Where set [setId] was put down; null if the board lays it out.
  Offset? setPosition(String setId) => _setPositions[setId];

  /// Keeps every set where it lies now ([spots], by set id), so the table
  /// stays as it is once the player starts arranging it.
  void pinSets(Map<String, Offset> spots) {
    final ids = {for (final set in _gameState.board) set.id};
    var changed = false;
    for (final MapEntry(key: id, value: at) in spots.entries) {
      if (ids.contains(id) && _setPositions[id] != at) {
        _setPositions[id] = at;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// Puts set [setId] down at [at] on the table.
  void placeSet(String setId, Offset at) {
    if (!_gameState.board.any((s) => s.id == setId)) return;
    if (_setPositions[setId] == at) return;
    _count('move_set');
    _setPositions[setId] = at;
    notifyListeners();
  }

  /// Orders the rack by color then value ([byValue] false: runs side by side)
  /// or by value then color (true: groups side by side), jokers last, and
  /// shares it between the two shelves, breaking between colors (or values)
  /// as close to the middle as there is room for.
  void sortRack({required bool byValue}) {
    final sorted = byValue
        ? sortTilesByValue(_gameState.rack)
        : sortTiles(_gameState.rack);
    if (sorted.isEmpty) return;
    final cut = rackShelfCut(sorted, byValue: byValue);
    _count('sort_rack');
    _gameState = _gameState.copyWith(rack: [
      for (final (i, tile) in sorted.indexed)
        tile.copyWith(rackRow: i < cut ? 0 : 1),
    ]);
    notifyListeners();
  }

  ApiService get api => _api;

  /// Counts finished games, so a screen showing a game's leftovers (photos)
  /// can tell it has to start fresh.
  int get endedGames => _endedGames;

  /// How many times the player went from a Solve result to the next turn.
  /// The Play screen clears its photos when this changes.
  int get nextTurns => _nextTurns;

  /// The player has not opened yet: Solve applies the 30-point rule. On when
  /// a game starts, since nobody may use the table before opening; stays on
  /// from turn to turn until a first meld is found or the player turns it off
  /// (they had opened before using the app).
  bool get firstMeld => _firstMeld;

  set firstMeld(bool value) {
    if (value == _firstMeld) return;
    _firstMeld = value;
    notifyListeners();
  }

  /// Snapshot from camera/gallery recognition, used for `vision_corrections`.
  GameState? get visionOutput => _visionOutput;

  /// True for a recognized tile whose confidence is below
  /// [VisionConfig.lowConfidence] and that the user has not confirmed or
  /// edited yet.
  bool isUncertain(Tile tile) {
    final confidence = tile.confidence;
    return confidence != null &&
        confidence < VisionConfig.lowConfidence &&
        !_reviewedTileIds.contains(tile.id);
  }

  /// Uncertain tiles with their set (null for the rack): board in board
  /// order, then the rack.
  List<(Tile, String?)> get uncertainTiles => [
        for (final set in _gameState.board)
          for (final tile in set.tiles)
            if (isUncertain(tile)) (tile, set.id),
        for (final tile in _gameState.rack)
          if (isUncertain(tile)) (tile, null),
      ];

  /// The user checked [tileId] and it is right as recognized.
  void confirmTile(String tileId) {
    if (!_reviewedTileIds.add(tileId)) return;
    _count('confirm');
    notifyListeners();
  }

  /// Called when the correction screen opens; keeps running across visits
  /// until the next recognition.
  void startCorrectionTimer() => _correctionTimer.start();

  Map<String, int> get correctionEdits => Map.unmodifiable(_edits);

  /// Metrics of the current correction against [visionOutput]: how long it
  /// took, the edits made, and how many tiles differ from the recognition
  /// (changed, deleted or added).
  CorrectionStats correctionStats(GameState corrected) {
    final detected = _tilesById(_visionOutput ?? GameState.empty());
    final now = _tilesById(corrected);
    var changed = 0;
    for (final MapEntry(key: id, value: tile) in detected.entries) {
      final after = now[id];
      if (after == null ||
          after.color != tile.color ||
          after.value != tile.value) {
        changed++;
      }
    }
    changed += now.keys.where((id) => !detected.containsKey(id)).length;
    return CorrectionStats(
      durationMs: _correctionTimer.elapsedMilliseconds,
      edits: Map.of(_edits),
      tilesDetected: detected.length,
      tilesChanged: changed,
    );
  }

  static Map<String, Tile> _tilesById(GameState state) => {
        for (final set in state.board)
          for (final tile in set.tiles) tile.id: tile,
        for (final tile in state.rack) tile.id: tile,
      };

  void _resetCorrection() {
    _reviewedTileIds.clear();
    _edits.clear();
    _correctionTimer
      ..stop()
      ..reset();
  }

  void _count(String kind) => _edits[kind] = (_edits[kind] ?? 0) + 1;

  void _commit(GameState next) {
    // The rack keeps the order the tiles were detected, added or moved in,
    // and each tile its shelf: from the photo, else where it was before.
    final rows = {
      for (final tile in _gameState.rack)
        if (tile.rackRow != null) tile.id: tile.rackRow!,
    };
    _gameState = SetValidator.classifyGameState(
      next.copyWith(rack: withRackRows(next.rack, previous: rows)),
    );
    final ids = {for (final set in _gameState.board) set.id};
    _setPositions.removeWhere((id, _) => !ids.contains(id));
    notifyListeners();
  }

  /// Ends the game: the app goes back to a blank state, ready for a fresh
  /// recognition.
  void endGame() {
    _endedGames++;
    clearState();
  }

  /// The move is played and a new turn starts: the game goes on, so the
  /// position and [firstMeld] are kept until the next photos are recognized.
  void startNextTurn() {
    _nextTurns++;
    notifyListeners();
  }

  void updateBoard(List<TileSet> newBoard) {
    _commit(_gameState.copyWith(board: newBoard));
  }

  void updateRack(List<Tile> newRack) {
    _count('clear_rack');
    _commit(_gameState.copyWith(rack: newRack));
  }

  void clearState() {
    _resetCorrection();
    _setPositions.clear();
    _firstMeld = true;
    _visionOutput = null;
    lastVisionDebug = null;
    lastRoboflowDump = null;
    _gameState = GameState.empty();
    notifyListeners();
  }

  void updateGameState(
    GameState newState, {
    bool fromVision = false,
    String? visionDebug,
    RoboflowDebugDump? roboflowDump,
  }) {
    if (fromVision) {
      _resetCorrection();
      _setPositions.clear();
      _visionOutput = SetValidator.classifyGameState(newState);
      lastVisionDebug = visionDebug;
      lastRoboflowDump = roboflowDump;
    }
    _commit(newState);
  }

  /// Typing in a position: the game goes on, so [firstMeld] is kept.
  void beginManualEntry() {
    _resetCorrection();
    _setPositions.clear();
    _visionOutput = null;
    lastVisionDebug = null;
    lastRoboflowDump = null;
    _commit(GameState.empty());
  }

  void beginArena(GameState initialState) {
    _resetCorrection();
    _setPositions.clear();
    _visionOutput = null;
    lastVisionDebug = null;
    lastRoboflowDump = null;
    _commit(initialState);
  }

  void clearVisionOutput() {
    _resetCorrection();
    _visionOutput = null;
  }

  void addTileToRack(Tile tile) {
    _count('add');
    _commit(_gameState.addTileToRack(tile));
  }

  void removeTileFromRack(String tileId) {
    _count('delete');
    _commit(_gameState.removeTileFromRack(tileId));
  }

  void addSetToBoard(TileSet set) {
    _count('add_set');
    _commit(_gameState.addSetToBoard(set));
  }

  void removeSetFromBoard(String setId) {
    _count('delete_set');
    _commit(_gameState.removeSetFromBoard(setId));
  }

  /// Takes empty sets (ones that hold no tile) off the board.
  /// Not an edit: they never held a tile.
  void dropEmptySets() {
    final board = _gameState.board;
    if (!board.any((set) => set.isEmpty)) return;
    _commit(_gameState.copyWith(board: [
      for (final set in board)
        if (set.tiles.isNotEmpty) set,
    ]));
  }

  /// Takes the empty set [setId] off the board; the other sets keep their
  /// order. Not an edit, like [dropEmptySets]. A set that holds tiles stays.
  void removeEmptySet(String setId) {
    final board = _gameState.board;
    if (!board.any((set) => set.id == setId && set.isEmpty)) return;
    _commit(_gameState.removeSetFromBoard(setId));
  }

  /// Replaces set [setId]; the correction screen uses it to add tiles.
  void updateSetOnBoard(String setId, TileSet updatedSet) {
    _count('add');
    _commit(_gameState.updateSetOnBoard(
      setId,
      updatedSet.copyWith(tiles: sortSetTiles(updatedSet.tiles)),
    ));
  }

  /// Replaces set [setId] with [replacement], in place on the board.
  void _spliceSet(String setId, List<TileSet> replacement) {
    final board = _gameState.board;
    final at = board.indexWhere((s) => s.id == setId);
    if (at < 0) return;
    _commit(_gameState.copyWith(board: [
      ...board.sublist(0, at),
      ...replacement,
      ...board.sublist(at + 1),
    ]));
  }

  /// Joins set [fromSetId] into [intoSetId], whose slot and id it keeps. The
  /// tiles go in at [index] and are sorted, unless one side is empty: that has
  /// nothing to merge and so keeps the other side's order.
  void mergeSets(String fromSetId, String intoSetId, {int? index}) {
    final board = _gameState.board;
    final from = board.indexWhere((s) => s.id == fromSetId);
    final into = board.indexWhere((s) => s.id == intoSetId);
    if (from < 0 || into < 0 || from == into) return;
    _count('merge');
    final target = board[into];
    final moved = board[from].tiles;
    final tiles = [...target.tiles];
    tiles.insertAll((index ?? tiles.length).clamp(0, tiles.length), moved);
    final oneSideEmpty = target.isEmpty || moved.isEmpty;
    _commit(_gameState.copyWith(board: [
      for (final set in board)
        if (set.id == intoSetId)
          target.copyWith(tiles: oneSideEmpty ? tiles : sortSetTiles(tiles))
        else if (set.id != fromSetId)
          set,
    ]));
  }

  /// Puts set [setId] down before the set now at board index [index].
  void moveSet(String setId, int index) {
    final board = [..._gameState.board];
    final at = board.indexWhere((s) => s.id == setId);
    if (at < 0) return;
    final set = board.removeAt(at);
    final to = (index > at ? index - 1 : index).clamp(0, board.length);
    if (to == at) return;
    _count('move_set');
    _commit(_gameState.copyWith(board: board..insert(to, set)));
  }

  /// Cuts set [setId] before tile [index]; the tail becomes the next set.
  void splitSet(String setId, int index) {
    final set = _gameState.board.firstWhere((s) => s.id == setId);
    if (index <= 0 || index >= set.tiles.length) return;
    _count('split');
    final tail = TileSet(type: 'INVALID', tiles: set.tiles.sublist(index));
    _placeNear(tail.id, setId);
    _spliceSet(setId, [
      set.copyWith(tiles: set.tiles.sublist(0, index)),
      tail,
    ]);
  }

  /// Replaces [setId] with the valid sets it cuts into; false if none exist.
  bool autoSplitSet(String setId) {
    final set = _gameState.board.firstWhere((s) => s.id == setId);
    final pieces = SetValidator.splitIntoValidSets(set.tiles);
    if (pieces == null || pieces.length < 2) return false;
    _count('auto_split');
    final rest = [
      for (final piece in pieces.skip(1))
        TileSet(type: 'INVALID', tiles: piece),
    ];
    for (final piece in rest) {
      _placeNear(piece.id, setId);
    }
    _spliceSet(setId, [set.copyWith(tiles: pieces.first), ...rest]);
    return true;
  }

  /// A set cut off [originId] lies next to it, if that one was put down
  /// somewhere: the board pushes it to the nearest free spot.
  void _placeNear(String newId, String originId) {
    final at = _setPositions[originId];
    if (at != null) _setPositions[newId] = at;
  }

  /// Replaces [original] with [updated] on the rack or in [setId]. An edited
  /// tile counts as reviewed; picking the same tile again just confirms it.
  void replaceTile(Tile original, Tile updated, {String? setId}) {
    if (updated.color == original.color && updated.value == original.value) {
      if (isUncertain(original)) confirmTile(original.id);
      return;
    }
    _count('edit');
    _reviewedTileIds.add(updated.id);
    if (setId == null) {
      final newRack = _gameState.rack
          .map((tile) => tile.id == original.id ? updated : tile)
          .toList();
      _commit(_gameState.copyWith(rack: newRack));
      return;
    }
    final set = _gameState.board.firstWhere((s) => s.id == setId);
    final newTiles = set.tiles
        .map((tile) => tile.id == original.id ? updated : tile)
        .toList();
    _commit(_gameState.updateSetOnBoard(
      setId,
      set.copyWith(tiles: sortSetTiles(newTiles)),
    ));
  }

  void deleteTile(Tile tile, {String? setId}) =>
      deleteTiles([tile.id], setId: setId);

  /// Removes tiles from the rack or from [setId]; a set left empty goes too.
  void deleteTiles(List<String> tileIds, {String? setId}) {
    final taken = _takeTiles(tileIds, setId);
    if (taken == null) return;
    _count('delete');
    _commit(GameState(
      board: [
        for (final set in taken.board)
          set.id == setId ? set.copyWith(tiles: sortSetTiles(set.tiles)) : set,
      ],
      rack: taken.rack,
    ));
  }

  /// Moves [tileId] from rack (`fromSetId == null`) or a set onto [destination].
  void moveTile({
    required String tileId,
    String? fromSetId,
    required TileDestination destination,
  }) =>
      moveTiles(
        tileIds: [tileId],
        fromSetId: fromSetId,
        destination: destination,
      );

  /// Moves tiles that lie together (a tile, or the tail pulled off a set) from
  /// the rack or a set onto [destination], keeping their order.
  void moveTiles({
    required List<String> tileIds,
    String? fromSetId,
    required TileDestination destination,
  }) {
    final taken = _takeTiles(tileIds, fromSetId);
    if (taken == null) return;
    final toSetId = destination.setId;
    if (fromSetId != null && toSetId == fromSetId) {
      // Sorting puts a tile back where it was; only a set with a joker keeps
      // the order it is given.
      final source = _gameState.board.firstWhere((s) => s.id == fromSetId);
      if (!source.tiles.any((t) => t.color == 'JOKER')) return;
      final index = destination.index ?? 0;
      final before =
          source.tiles.take(index).where((t) => tileIds.contains(t.id)).length;
      final tiles = [
        for (final tile in source.tiles)
          if (!tileIds.contains(tile.id)) tile,
      ];
      tiles.insertAll((index - before).clamp(0, tiles.length), taken.tiles);
      if (listEquals(
        [for (final t in tiles) t.id],
        [for (final t in source.tiles) t.id],
      )) {
        return;
      }
      _count('move');
      _commit(_gameState.updateSetOnBoard(
        fromSetId,
        source.copyWith(tiles: tiles),
      ));
      return;
    }

    var board = taken.board;
    var rack = taken.rack;
    switch (destination.kind) {
      case TileDestKind.rack:
        _count('move');
        rack = [...rack, ...taken.tiles];
      case TileDestKind.newSet:
        final at = destination.index ?? _gameState.board.length;
        // All of a set's tiles: the set itself is put down there.
        if (board.length < _gameState.board.length) {
          final spot = destination.at;
          return spot == null
              ? moveSet(fromSetId!, at)
              : placeSet(fromSetId!, spot);
        }
        _count(tileIds.length > 1 ? 'split' : 'move');
        final created = TileSet(type: 'INVALID', tiles: taken.tiles);
        if (destination.at case final spot?) _setPositions[created.id] = spot;
        board = [...board]..insert(at.clamp(0, board.length), created);
      case TileDestKind.insertIntoSet:
        _count('move');
        board = _insertIntoSet(
          board: board,
          setId: toSetId!,
          tiles: taken.tiles,
          index: destination.index ?? 0,
        );
    }

    _commit(GameState(board: board, rack: rack));
  }

  /// Puts a new [tile] (from the deck) straight onto [destination].
  void addTile(Tile tile, TileDestination destination) {
    _count('add');
    switch (destination.kind) {
      case TileDestKind.rack:
        _commit(_gameState.addTileToRack(tile));
      case TileDestKind.newSet:
        final board = [..._gameState.board];
        final created = TileSet(type: 'INVALID', tiles: [tile]);
        if (destination.at case final spot?) _setPositions[created.id] = spot;
        board.insert(
          (destination.index ?? board.length).clamp(0, board.length),
          created,
        );
        _commit(_gameState.copyWith(board: board));
      case TileDestKind.insertIntoSet:
        _commit(_gameState.copyWith(
          board: _insertIntoSet(
            board: _gameState.board,
            setId: destination.setId!,
            tiles: [tile],
            index: destination.index ?? 0,
          ),
        ));
    }
  }

  /// The state without [tileIds], and the tiles themselves; null if none of
  /// them are there. A set left empty is dropped.
  _TakenTiles? _takeTiles(List<String> tileIds, String? fromSetId) {
    final ids = tileIds.toSet();
    final taken = <Tile>[];
    List<Tile> without(List<Tile> tiles) {
      final rest = <Tile>[];
      for (final tile in tiles) {
        (ids.contains(tile.id) ? taken : rest).add(tile);
      }
      return rest;
    }

    var board = _gameState.board;
    var rack = _gameState.rack;
    if (fromSetId == null) {
      rack = without(rack);
    } else {
      board = [
        for (final set in board)
          if (set.id != fromSetId)
            set
          else if (without(set.tiles) case final rest when rest.isNotEmpty)
            set.copyWith(tiles: rest),
      ];
    }
    if (taken.isEmpty) return null;
    return _TakenTiles(tiles: taken, board: board, rack: rack);
  }

  static List<TileSet> _insertIntoSet({
    required List<TileSet> board,
    required String setId,
    required List<Tile> tiles,
    required int index,
  }) {
    var found = false;
    final next = board.map((set) {
      if (set.id != setId) return set;
      found = true;
      final joined = [...set.tiles];
      joined.insertAll(index.clamp(0, joined.length), tiles);
      // Like every other edit: a tile dropped at the end of a run still lands
      // in order. Sets with a joker keep the position the tile was given.
      return set.copyWith(tiles: sortSetTiles(joined));
    }).toList();
    if (found) return next;
    return [...board, TileSet(id: setId, type: 'INVALID', tiles: tiles)];
  }
}

class TileDestination {
  const TileDestination._(this.kind, this.setId, [this.index, this.at]);

  final TileDestKind kind;
  final String? setId;

  /// In the set, or for a new set on the board (null: at the end).
  final int? index;

  /// For a new set: the spot on the table it is put down at (top-left, in
  /// board coordinates).
  final Offset? at;

  static const rack = TileDestination._(TileDestKind.rack, null);
  static const newSet = TileDestination._(TileDestKind.newSet, null);
  static TileDestination newSetAt(int index) =>
      TileDestination._(TileDestKind.newSet, null, index);

  /// A new set lying at [at] on the table.
  static TileDestination newSetHere(Offset at) =>
      TileDestination._(TileDestKind.newSet, null, null, at);
  static TileDestination insertIntoSet(String setId, int index) =>
      TileDestination._(TileDestKind.insertIntoSet, setId, index);
}

enum TileDestKind { rack, newSet, insertIntoSet }

class _TakenTiles {
  _TakenTiles({required this.tiles, required this.board, required this.rack});

  final List<Tile> tiles;
  final List<TileSet> board;
  final List<Tile> rack;
}

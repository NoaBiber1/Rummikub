import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../logic/set_validator.dart';
import '../models/models.dart';
import '../providers/game_provider.dart';
import '../services/hint_store.dart';
import 'drag_scroll.dart';
import 'phone_set.dart';
import 'phone_trays.dart';
import 'rummikub_tiles.dart';
import 'tabletop.dart';
import 'tile_note.dart';
import 'tile_widget.dart';

/// Whether a window of [size] gets the correction screen's phone layout
/// ([PhoneCorrection]): a phone held upright, or on its side.
bool usesPhoneLayout(Size size) =>
    size.width < 600 || (size.height < 480 && size.width < 1000);

/// One line of the phone's menu.
class PhoneMenuItem {
  const PhoneMenuItem({
    required this.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.checked,
  });

  final Key key;
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  /// For a setting that is on or off.
  final bool? checked;
}

/// What the player tapped and is about to put somewhere.
sealed class _Held {
  const _Held();
}

/// A tile in play, from [setId] or the rack.
class _HeldTile extends _Held {
  const _HeldTile(this.id, this.setId);
  final String id;
  final String? setId;
}

/// A new tile, picked from the sheet.
class _HeldNew extends _Held {
  const _HeldNew(this.tile);
  final Tile tile;
}

/// A whole set.
class _HeldSet extends _Held {
  const _HeldSet(this.id);
  final String id;
}

/// The correction screen on a phone: the table over most of the screen, with
/// tiles as large as a finger, and as little as possible around it.
///
/// Sets lie in reading order, not where they were put down: there is no room
/// for a table to arrange. The one the player is busy with grows, over the
/// others, which stay where they are ([PhoneSet]). The rack is a low strip that
/// opens on a tap ([PhoneRackStrip], [PhoneRack]); new tiles come from a sheet
/// at the bottom ([PhoneTilePicker]), which changes nothing about what the
/// other taps do while it is open.
///
/// Taps do one of two things. Tiles are corrected set by set: the first tap
/// marks a set, the next one a tile of it, to change or remove, and the set
/// stays marked meanwhile; no tap moves a tile of the table. A challenge is
/// solved by moving tiles about ([canChange] is off): the first tap marks a
/// tile, the next one puts it on any other set, valid or not, or on the empty
/// place for a new one ([PhoneNewPlace]); a second tap on the tile marks its
/// set. Either way a tile of the rack, or a new one, goes where the next tap
/// is, and every other tap only marks something or lets go of it: a tap that
/// was not meant to changes nothing on the table.
///
/// Dragging puts anything anywhere, and is the way back to the rack. It works
/// as on a wide window, with a long press on a touch screen; while something is
/// dragged, the bottom bar is the place to drop it to remove it.
///
/// Edits go through the same callbacks as on a wide window; what is tapped,
/// held and open lives here.
class PhoneCorrection extends StatefulWidget {
  const PhoneCorrection({
    super.key,
    required this.title,
    required this.state,
    required this.menu,
    required this.onUndo,
    required this.onPut,
    required this.onReturned,
    required this.onSplit,
    required this.onAutoSplit,
    required this.onSort,
    required this.goLabel,
    required this.goIcon,
    required this.onGo,
    required this.dragging,
    this.canChange = true,
    this.onTouched,
    this.markedId,
    this.isUncertain,
    this.isInConflict,
    this.onChanged,
    this.onDeleted,
    this.onClearRack,
    this.onPhotos,
    this.onTooMany,
    this.goal,
    this.debugText,
  });

  final String title;
  final GameState state;
  final List<PhoneMenuItem> menu;
  final VoidCallback? onUndo;

  /// Puts what is dragged, or was tapped, on a destination.
  final void Function(TileDrag drag, TileDestination destination) onPut;

  /// Takes what is dragged, or was tapped, out of play.
  final ValueChanged<TileDrag> onReturned;

  /// A tile or the table was tapped, for what should end with that.
  final VoidCallback? onTouched;
  final void Function(String setId, int at) onSplit;
  final ValueChanged<String> onAutoSplit;
  final VoidCallback onSort;

  final String goLabel;
  final IconData goIcon;
  final VoidCallback? onGo;

  /// Being dragged right now, from anywhere on the screen.
  final TileDrag? dragging;

  /// Off in a challenge, whose tiles cannot be added, changed or removed, only
  /// moved.
  final bool canChange;

  /// The tile that stands out: its box was tapped in a photo. It is brought
  /// into view.
  final String? markedId;
  final bool Function(Tile tile)? isUncertain;
  final bool Function(Tile tile)? isInConflict;
  final void Function(Tile original, Tile updated, String? setId)? onChanged;

  /// [quiet] when the player goes on with the same set: a message would lie
  /// over its next tile, and Undo is in the bar at the top.
  final void Function(Tile tile, String? setId, {bool quiet})? onDeleted;
  final VoidCallback? onClearRack;
  final VoidCallback? onPhotos;

  /// A tile there are too many of was tapped.
  final ValueChanged<String>? onTooMany;

  /// A challenge's goal, in one line.
  final Widget? goal;
  final String? debugText;

  @override
  State<PhoneCorrection> createState() => _PhoneCorrectionState();
}

class _PhoneCorrectionState extends State<PhoneCorrection> {
  static const _barHeight = 44.0;

  /// Kept clear on both sides of a phone on its side, for the notch: a web
  /// page is not told where it is.
  static const _notch = 44.0;

  final _scroll = ScrollController();
  final _setKeys = <String, GlobalKey>{};

  /// The set that was tapped, or whose tile is held.
  String? _openSetId;

  /// The tile of the open set that was tapped to open it. It stays under the
  /// finger while the set grows.
  int _openedAt = 0;

  /// Where the sets lie, and what is seen of them, as they were last built.
  Map<String, ({Rect slot, Rect shown})> _places = const {};

  /// How often the table scrolled by itself.
  int _scrolled = 0;
  _Held? _held;

  /// Split was pressed: the next tap on the open set cuts it.
  bool _splitting = false;

  /// Unite was pressed: the open set joins the set that is tapped next.
  bool _uniting = false;
  bool _rackOpen = false;

  /// The sheet of new tiles is open. What is picked goes straight into the
  /// marked set, else it is held. With a tile in play marked, a tap there only
  /// takes off the marks, except on the button that removes a table tile.
  bool _adding = false;

  /// The tile that the same sheet is open to change, and its set. It comes
  /// first: [_adding] waits until it is done.
  (Tile, String?)? _pickFor;
  String _pickColor = 'RED';

  /// The tile that was put down last, which stands out until the next tap: a
  /// set sorts its tiles, so it need not lie where the tap was.
  String? _landedId;

  /// The tile a question is open about.
  String? _askedId;

  /// Said once, until the player taps a set for the first time.
  static const _hint = 'tap-a-set';

  @override
  void initState() {
    super.initState();
    if (widget.markedId != null) _bringIntoView();
  }

  @override
  void didUpdateWidget(PhoneCorrection old) {
    super.didUpdateWidget(old);
    final marked = widget.markedId;
    if (marked != null && marked != old.markedId) _bringIntoView();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  List<TileSet> get _board => widget.state.board;

  TileSet? _set(String? id) => _board.where((set) => set.id == id).firstOrNull;

  TileSet? get _openSet => _set(_openSetId);

  /// A challenge is solved, and nothing corrected.
  bool get _solving => !widget.canChange;

  /// The open set, while it waits for the place of its cut. Undo may have
  /// taken it, or its tiles, away.
  TileSet? get _cutSet {
    final set = _splitting ? _openSet : null;
    return set == null || set.tiles.length < 2 ? null : set;
  }

  /// The open set, while it waits for the set it joins.
  TileSet? get _uniteSet => _uniting && _board.length > 1 ? _openSet : null;

  /// What is held, as a drag; null when nothing is, or when it is gone.
  TileDrag? get _heldDrag {
    switch (_held) {
      case null:
        return null;
      case _HeldNew(:final tile):
        return TileDrag(tile, fromDeck: true);
      case _HeldSet(:final id):
        final set = _set(id);
        return set == null ? null : TileDrag.set(set);
      case _HeldTile(:final id, :final setId):
        final tiles = setId == null ? widget.state.rack : _set(setId)?.tiles;
        final tile = tiles?.where((tile) => tile.id == id).firstOrNull;
        return tile == null ? null : TileDrag(tile, fromSetId: setId);
    }
  }

  /// Takes the mark off everything. The sheet stays as it is.
  void _letGo() {
    _splitting = false;
    _uniting = false;
    _held = null;
    _openSetId = null;
    _landedId = null;
  }

  /// Lets go of [taken], which leaves the table. When it is a tile of the
  /// marked set, what is left of the set stays marked, for the next one.
  void _letGoOf(TileDrag taken) {
    final set = _openSet;
    if (set == null ||
        taken.wholeSet ||
        taken.fromSetId != set.id ||
        set.tiles.length <= taken.tiles.length) {
      _letGo();
      return;
    }
    _splitting = false;
    _uniting = false;
    _held = null;
  }

  /// Marks set [id], and nothing in it; nothing at all when it is null, or no
  /// more than a tile.
  void _markSet(String? id) {
    _letGo();
    if ((_set(id)?.tiles.length ?? 0) > 1) _openSetId = id;
  }

  /// Takes the mark off the held tile. Its set stays marked, unless there is
  /// no more to the set.
  void _releaseTile() {
    _held = null;
    if ((_openSet?.tiles.length ?? 0) <= 1) _letGo();
  }

  void _bringIntoView() {
    final id = widget.markedId;
    final set = _board
        .where((set) => set.tiles.any((tile) => tile.id == id))
        .firstOrNull;
    if (set == null && widget.state.rack.any((tile) => tile.id == id)) {
      _rackOpen = true;
      return;
    }
    if (set != null) _showSet(set.id);
  }

  /// Scrolls just far enough to show the whole set.
  void _showSet(String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final slot = _setKeys[id]?.currentContext?.findRenderObject();
      final place = _places[id];
      if (!mounted || slot == null || place == null || !_scroll.hasClients) {
        return;
      }
      const margin = 10.0;
      // Over the empty place that a marked tile brings.
      final foot = _placeRoom;
      final rect = place.shown.shift(-place.slot.topLeft);
      final viewport = RenderAbstractViewport.of(slot);
      final atTop =
          viewport.getOffsetToReveal(slot, 0, rect: rect).offset - margin;
      final atBottom =
          viewport.getOffsetToReveal(slot, 1, rect: rect).offset + foot;
      final position = _scroll.position;
      // One that does not fit shows from its top.
      final to = math
          .min(atTop, math.max(atBottom, position.pixels))
          .clamp(position.minScrollExtent, position.maxScrollExtent);
      if (to == position.pixels) return;
      setState(() => _scrolled++);
      _scroll.animateTo(
        to,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  /// Puts what is held on [destination].
  void _putHeld(TileDestination destination) {
    final drag = _heldDrag;
    if (drag == null) return;
    final known = {
      for (final set in _board)
        for (final tile in set.tiles)
          if (tile.id != drag.single?.id) tile.id,
    };
    widget.onPut(drag, destination);
    setState(_letGo);
    // A new set lies at the end, maybe out of view, and a new tile got its id
    // only now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || drag.wholeSet) return;
      for (final set in _board) {
        for (final tile in set.tiles) {
          if (known.contains(tile.id)) continue;
          setState(() => _landedId = tile.id);
          _showSet(set.id);
          return;
        }
      }
    });
  }

  /// Moves the held set one place in the order of the sets. It stays held, to
  /// move it further.
  void _moveHeld(TileDrag drag, {required bool forward}) {
    final id = drag.fromSetId!;
    final at = _board.indexWhere((set) => set.id == id);
    // A set goes in front of the one now at the index.
    widget.onPut(drag, TileDestination.newSetAt(forward ? at + 2 : at - 1));
    _showSet(id);
  }

  // What a tap does with something marked. A tile of the rack or a new one goes
  // to the set that is tapped, or to the empty place. So does one of the table,
  // to any other set, while a challenge is solved; nothing tells whether it
  // fits there: players try things out. Where tiles are corrected, a tap on
  // another set marks that one instead. A set goes nowhere by a tap. A tap on
  // the bare table or the rack only takes the mark off. All of it is the same
  // with the sheet of new tiles open.
  void _onSetTap(TileSet set, PhoneSetSpot spot) {
    widget.onTouched?.call();
    // A tile is being changed: the table is only looked at.
    if (_pickFor != null) return;
    final tile = set.tiles.elementAtOrNull(spot.tile);
    if (_uniteSet case final uniting?) {
      if (uniting.id == set.id) {
        setState(() => _uniting = false);
      } else {
        _unite(uniting, set);
      }
      return;
    }
    final held = _heldDrag;
    final heldTile = held?.single;
    if (heldTile != null) {
      if (held!.fromSetId == null || _solving && held.fromSetId != set.id) {
        _putHeld(TileDestination.insertIntoSet(set.id, spot.insertAt));
        return;
      }
      if (heldTile.id == tile?.id) {
        setState(_releaseTile);
        return;
      }
    } else if (held?.fromSetId == set.id) {
      setState(_letGo);
      return;
    } else if (_cutSet?.id == set.id) {
      widget.onSplit(set.id, spot.insertAt.clamp(1, set.tiles.length - 1));
      setState(_letGo);
      return;
    }
    if (_ask(tile, set.id)) return;
    _sayTooMany(tile);
    // A set of one tile is that tile: one tap marks it. In a challenge that
    // goes for every tile: it is about them, and not about sets.
    final wasOpen = _openSetId == set.id;
    final marksTile =
        tile != null && (_solving || wasOpen || set.tiles.length == 1);
    HintStore.markSeen(_hint);
    setState(() {
      _letGo();
      _openSetId = set.id;
      if (!wasOpen) _openedAt = spot.tile;
      if (marksTile) _held = _HeldTile(tile.id, set.id);
    });
    if (!wasOpen) _showSet(set.id);
  }

  /// The table's foot that the empty place takes.
  double get _placeRoom => PhoneNewPlace.roomFor(upright: _upright);

  /// The tiles of [from] go in after those of [into], and are sorted there.
  void _unite(TileSet from, TileSet into) {
    widget.onPut(
      TileDrag.set(from),
      TileDestination.insertIntoSet(into.id, into.tiles.length),
    );
    setState(_letGo);
    _showSet(into.id);
  }

  void _onRackTile(Tile tile) {
    widget.onTouched?.call();
    final held = _heldDrag;
    if (held != null && held.single?.id == tile.id) {
      setState(() => _held = null);
      return;
    }
    if (_ask(tile, null)) return;
    _sayTooMany(tile);
    setState(() {
      _letGo();
      _held = _HeldTile(tile.id, null);
    });
  }

  /// A tile recognition was unsure of: a tap asks about it at once, before
  /// anything else can be done with it. False for every other tile.
  bool _ask(Tile? tile, String? setId) {
    if (tile == null || !widget.canChange) return false;
    if (!(widget.isUncertain?.call(tile) ?? false)) return false;
    final at = findTile(context, tile.id);
    if (at == null) return false;
    unawaited(_askAt(at, tile, setId));
    return true;
  }

  /// Yes settles the tile as it is, No opens the sheet to change it.
  Future<void> _askAt(BuildContext at, Tile tile, String? setId) async {
    final open = setId == _openSetId ? setId : null;
    setState(() {
      _letGo();
      _askedId = tile.id;
    });
    final right = await askAboutTile(
      at,
      tile,
      tooMany: widget.isInConflict?.call(tile) ?? false,
    );
    if (!mounted) return;
    setState(() {
      _askedId = null;
      _markSet(open);
    });
    if (right == true) widget.onChanged?.call(tile, tile.copyWith(), setId);
    if (right == false) {
      _openChange(tile, setId);
      // Not under the sheet.
      if (setId != null) _showSet(setId);
    }
  }

  void _sayTooMany(Tile? tile) {
    if (tile != null && (widget.isInConflict?.call(tile) ?? false)) {
      widget.onTooMany?.call(tile.id);
    }
  }

  bool get _upright => MediaQuery.sizeOf(context).width < 600;

  /// A phone on its side has no height for both the rack and the sheet.
  bool get _rackShown => _rackOpen && (_upright || !_adding);

  /// Opens or closes the rack. Like every tap on it, it takes off the marks.
  void _onRackTap() {
    widget.onTouched?.call();
    setState(() {
      _letGo();
      _rackOpen = !_rackShown;
      if (_rackOpen && !_upright) _closeSheet();
    });
  }

  /// The open rack was tapped beside its tiles.
  void _onBareRack() {
    widget.onTouched?.call();
    setState(_letGo);
  }

  /// The bare table lets go of what is marked. With nothing marked, a tap just
  /// beside a set was meant for it.
  void _onTableTap(Offset pointer) {
    if (_openSet == null && _heldDrag == null && _pickFor == null) {
      for (final set in _board) {
        final slot = _setKeys[set.id]?.currentContext?.findRenderObject();
        if (slot is! RenderBox || !slot.attached) continue;
        final local = slot.globalToLocal(pointer);
        if (!(Offset.zero & slot.size)
            .inflate(PhoneSet.spacing / 2)
            .contains(local)) {
          continue;
        }
        _onSetTap(
          set,
          PhoneSet.spotAt(local, set.tiles.length, _tableWidth),
        );
        return;
      }
    }
    widget.onTouched?.call();
    setState(_letGo);
  }

  /// The set stays marked, for its next tile.
  void _openChange(Tile tile, String? setId) => setState(() {
    if (_openSetId != setId) _openedAt = 0;
    _markSet(setId);
    _pickFor = (tile, setId);
    _pickColor = tile.color;
  });

  /// Opens or closes the sheet of new tiles. What is marked stays marked.
  void _toggleAdding() {
    if (_adding) {
      setState(_closeSheet);
      return;
    }
    final open = _openSet;
    final color = open?.tiles
        .where((tile) => !SetValidator.isJoker(tile))
        .firstOrNull
        ?.color;
    setState(() {
      _pickColor = color ?? _pickColor;
      _adding = true;
      if (!_upright) {
        if (_heldDrag?.fromRack ?? false) _held = null;
        _rackOpen = false;
      }
    });
    // Not under the sheet.
    if (open != null) _showSet(open.id);
  }

  void _closeSheet() {
    _adding = false;
    if (_held is _HeldNew) _held = null;
  }

  void _onPicked(String color, int value) {
    if (_pickFor case (final tile, final setId)) {
      // Undo may have taken the tile away meanwhile.
      final tiles = setId == null ? widget.state.rack : _set(setId)?.tiles;
      if (tiles?.any((other) => other.id == tile.id) ?? false) {
        widget.onChanged?.call(
          tile,
          tile.copyWith(color: color, value: value),
          setId,
        );
      }
      _endChange();
      return;
    }
    if (_letGoBySheet()) return;
    // Something else is being done with the set: that is called off first, and
    // the next tap adds to it.
    if (_cutSet != null ||
        _uniteSet != null ||
        (_heldDrag?.wholeSet ?? false)) {
      setState(() {
        _splitting = false;
        _uniting = false;
        _held = null;
      });
      return;
    }
    final tile = Tile(color: color, value: value);
    if (_openSet case final set?) {
      widget.onPut(
        TileDrag(tile, fromDeck: true),
        TileDestination.insertIntoSet(set.id, set.tiles.length),
      );
      _showSet(set.id);
      return;
    }
    setState(() {
      final again = _pickedTile?.color == color && _pickedTile?.value == value;
      _held = again ? null : _HeldNew(tile);
    });
  }

  void _remove(Tile tile, TileDrag held) {
    setState(() => _letGoOf(held));
    // The set is still marked when the player may go on with it.
    widget.onDeleted?.call(tile, held.fromSetId, quiet: _openSetId != null);
  }

  /// With a tile in play marked, a tap on the sheet only takes off the marks,
  /// its set's too. False when none is.
  bool _letGoBySheet() {
    if (_held is! _HeldTile || _heldDrag == null) return false;
    setState(_letGo);
    return true;
  }

  /// The new tile that waits for its place.
  Tile? get _pickedTile => switch (_held) {
    _HeldNew(:final tile) => tile,
    _ => null,
  };

  void _onRemovePicked() {
    final (tile, setId) = _pickFor!;
    final left = (_openSet?.tiles.length ?? 0) - 1;
    setState(() {
      _pickFor = null;
      if (left < 1) _letGo();
    });
    widget.onDeleted?.call(tile, setId, quiet: _openSetId != null);
  }

  /// The sheet that changes a tile closes. Its set is still marked.
  void _endChange() {
    setState(() => _pickFor = null);
    if (_openSetId case final id?) _showSet(id);
  }

  /// Where in the order of the sets something dropped at [pointer] goes: in
  /// front of the first set that lies after it.
  int _orderAt(Offset pointer) {
    for (final (i, set) in _board.indexed) {
      final box = _setKeys[set.id]?.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (pointer.dy < rect.top ||
          (pointer.dy < rect.bottom && pointer.dx < rect.center.dx)) {
        return i;
      }
    }
    return _board.length;
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final upright = size.width < 600;
    final insets = MediaQuery.paddingOf(context);
    final side = upright ? 0.0 : _notch;
    final sides = EdgeInsets.only(
      left: math.max(side, insets.left),
      right: math.max(side, insets.right),
    );
    _setKeys.removeWhere((id, _) => _set(id) == null);
    final held = _heldDrag;
    final placeHeight = PhoneNewPlace.heightFor(upright: upright);

    return Scaffold(
      backgroundColor: TableColors.tableNear,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(_barHeight),
        child: _topBar(sides, held, upright: upright),
      ),
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFE6D8B9), TableColors.tableNear],
          ),
        ),
        child: Column(
          children: [
            if (widget.goal case final goal? when upright)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                child: FittedBox(fit: BoxFit.scaleDown, child: goal),
              ),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(child: _table(sides, held)),
                  if (_showsHint(held)) _FirstHint(solving: _solving),
                  if (_showsPlace(held))
                    Positioned(
                      left: sides.left + 8,
                      right: sides.right + 8,
                      bottom: (_placeRoom - placeHeight) / 2,
                      child: PhoneNewPlace(
                        height: placeHeight,
                        onTap: () => _putHeld(TileDestination.newSet),
                      ),
                    ),
                  // The table moved under the finger: the second tap of a
                  // double one would hit something else.
                  if (_scrolled > 0)
                    Positioned.fill(
                      child: PhoneSettle(
                        key: ValueKey('scrolled-$_scrolled'),
                        child: const SizedBox.shrink(),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: Material(
        color: TableColors.panel,
        child: Padding(
          padding: EdgeInsets.only(bottom: insets.bottom),
          child: _bottom(size, sides, held, upright: upright),
        ),
      ),
    );
  }

  /// The empty place is there while a tile is marked that can go to it: not one
  /// of the table that is being corrected, and a set of one tile has nothing to
  /// gain. A drag needs all of the table.
  bool _showsPlace(TileDrag? held) =>
      held != null &&
      !held.wholeSet &&
      widget.dragging == null &&
      (held.fromSetId == null ||
          _solving && (_openSet?.tiles.length ?? 0) > 1);

  bool _showsHint(TileDrag? held) =>
      _board.isNotEmpty &&
      held == null &&
      !_adding &&
      _pickFor == null &&
      !HintStore.seen(_hint);

  // ---- the bar at the top

  Widget _topBar(EdgeInsets sides, TileDrag? held, {required bool upright}) {
    final String title;
    VoidCallback? cancel;
    if (_pickFor != null) {
      title = widget.title;
    } else if (held != null) {
      title = held.wholeSet
          ? 'Move the set'
          : held.fromSetId == null || _solving
          ? 'Tap where ${tileName(held.single!)} goes'
          : '${tileName(held.single!)} selected';
      // Back to what was marked before it.
      cancel = () => setState(
        held.wholeSet
            ? () => _held = null
            : _solving
            ? _letGo
            : _releaseTile,
      );
    } else if (_cutSet != null) {
      title = 'Tap where to cut';
      cancel = () => setState(() => _splitting = false);
    } else if (_uniteSet != null) {
      title = 'Tap a set to unite';
      cancel = () => setState(() => _uniting = false);
    } else if (_openSet != null) {
      title = _adding ? 'Add to this set' : 'Set selected';
      cancel = () => setState(_letGo);
    } else if (_adding) {
      title = 'Pick a tile to add';
    } else {
      title = widget.title;
    }
    final canPop = Navigator.canPop(context);
    return Material(
      color: TableColors.panel,
      shape: const Border(bottom: BorderSide(color: TableColors.line)),
      child: SafeArea(
        bottom: false,
        left: false,
        right: false,
        child: SizedBox(
          height: _barHeight,
          child: Padding(
            padding: sides,
            child: Row(
              children: [
                if (cancel != null)
                  IconButton(
                    key: const ValueKey('phone-cancel'),
                    tooltip: 'Cancel',
                    icon: const Icon(Icons.close),
                    onPressed: cancel,
                  )
                else if (canPop)
                  IconButton(
                    tooltip: 'Back',
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () => Navigator.maybePop(context),
                  )
                else
                  const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    title,
                    key: const ValueKey('phone-title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: TableColors.ink,
                    ),
                  ),
                ),
                // On its side a phone has width to spare, and no height.
                if (!upright)
                  if (widget.goal case final goal?)
                    Expanded(
                      flex: 2,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: goal,
                      ),
                    ),
                if (widget.onPhotos != null)
                  IconButton(
                    key: const ValueKey('toggle-photos'),
                    tooltip: 'View photos',
                    icon: const Icon(Icons.photo_outlined),
                    onPressed: widget.onPhotos,
                  ),
                IconButton(
                  key: const ValueKey('undo'),
                  tooltip: 'Undo',
                  icon: const Icon(Icons.undo),
                  onPressed: widget.onUndo,
                ),
                _menu(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _menu() => PopupMenuButton<PhoneMenuItem>(
    key: const ValueKey('phone-menu'),
    tooltip: 'More',
    color: TableColors.cream,
    onSelected: (item) => item.onPressed?.call(),
    itemBuilder: (context) => [
      for (final item in widget.menu)
        PopupMenuItem(
          key: item.key,
          value: item,
          enabled: item.onPressed != null,
          child: Row(
            children: [
              Icon(switch (item.checked) {
                true => Icons.check_box,
                false => Icons.check_box_outline_blank,
                null => item.icon,
              }, color: TableColors.wood),
              const SizedBox(width: 12),
              Flexible(child: Text(item.label)),
            ],
          ),
        ),
    ],
  );

  // ---- the table

  /// The width that the sets have.
  double _tableWidth = 0;

  Widget _table(EdgeInsets sides, TileDrag? held) {
    final padding = EdgeInsets.fromLTRB(
      sides.left + 8,
      10,
      sides.right + 8,
      // The last set can be scrolled out from under the empty place.
      _placeRoom,
    );
    return DragTarget<TileDrag>(
      onAcceptWithDetails: (details) {
        widget.onPut(
          details.data,
          TileDestination.newSetAt(_orderAt(details.offset)),
        );
        setState(_letGo);
      },
      builder: (context, _, __) => GestureDetector(
        key: const ValueKey('phone-table'),
        behavior: HitTestBehavior.opaque,
        onTapUp: (details) => _onTableTap(details.globalPosition),
        child: LayoutBuilder(
          builder: (context, view) {
            final width = _tableWidth = view.maxWidth - padding.horizontal;
            return DragScroll(
              controller: _scroll,
              dragging: widget.dragging != null,
              child: SingleChildScrollView(
                key: const ValueKey('phone-scroll'),
                controller: _scroll,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minWidth: view.maxWidth,
                    minHeight: view.maxHeight,
                  ),
                  child: _board.isEmpty
                      ? Padding(padding: padding, child: _empty())
                      : _sets(padding, width, held),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _empty() => Center(
    child: Text(
      widget.canChange
          ? 'Tap Add tiles to lay the first set'
          : 'Tap a rack tile, then the table, to start a set',
      key: const ValueKey('empty-table'),
      style: const TextStyle(color: TableColors.brown, fontSize: 15),
    ),
  );

  /// The set that is grown: the marked one, but not while the player looks for
  /// another one, to join it or to move past it.
  TileSet? _grownSet(TileDrag? held) =>
      _uniteSet != null || (held?.wholeSet ?? false) ? null : _openSet;

  /// How wide its tiles are.
  double? _grownTo;

  /// Lays the sets out in centered lines, like words, and the grown one over
  /// its own place.
  double _place(EdgeInsets padding, double width, TileSet? grown, bool handle) {
    final sizes = [
      for (final set in _board) PhoneSet.sizeOf(set.tiles.length, width),
    ];
    final places = <String, ({Rect slot, Rect shown})>{};
    var top = padding.top;
    for (var from = 0; from < sizes.length;) {
      var to = from + 1;
      var line = sizes[from].width;
      while (to < sizes.length &&
          line + PhoneSet.spacing + sizes[to].width <= width) {
        line += PhoneSet.spacing + sizes[to].width;
        to++;
      }
      var left = padding.left + (width - line) / 2;
      var height = 0.0;
      for (var i = from; i < to; i++) {
        final slot = Offset(left, top) & sizes[i];
        places[_board[i].id] = (slot: slot, shown: slot);
        left += sizes[i].width + PhoneSet.spacing;
        height = math.max(height, sizes[i].height);
      }
      top += height + PhoneSet.spacing;
      from = to;
    }
    if (grown != null) {
      final slot = places[grown.id]!.slot;
      final larger = _grow(
        grown,
        places,
        width,
        handle ? _handleOf(slot, padding) : null,
        padding,
      );
      places[grown.id] = (slot: slot, shown: larger.shown);
      _grownTo = larger.tileWidth;
    }
    _places = places;
    return top - PhoneSet.spacing + padding.bottom;
  }

  /// Over the tiles, where there is a set's line above to lie on: the sets that
  /// come next stay free.
  VerticalDirection _handleOf(Rect slot, EdgeInsets padding) =>
      slot.top > padding.top ? VerticalDirection.up : VerticalDirection.down;

  /// How much a tile grows, at most and at least.
  static const _growth = (most: 16, least: 4);

  /// What is left to tap of a set that a grown one lies over.
  static const _leftOver = 24.0;

  /// The grown set lies about the middle of its place, so far to a side that
  /// the tile that was tapped is still under the finger, and on the table. It
  /// grows as far as that goes and as the sets beside it stay in reach.
  ({Rect shown, double tileWidth}) _grow(
    TileSet set,
    Map<String, ({Rect slot, Rect shown})> places,
    double width,
    VerticalDirection? handle,
    EdgeInsets padding,
  ) {
    final slot = places[set.id]!.slot;
    final beside = [
      for (final place in places.values)
        if (place.slot.top == slot.top && place.slot != slot) place.slot,
    ];
    final tiles = set.tiles.length;
    final at = math.max(0, math.min(_openedAt, tiles - 1));
    final small = PhoneSet.tileRect(at, tiles, width).shift(slot.topLeft);
    final edges = (left: padding.left - 4, right: padding.left + width + 4);
    for (var more = _growth.most; ; more--) {
      final tileWidth = small.width + more;
      final large = PhoneSet.tileRect(
        at,
        tiles,
        width,
        grownTo: tileWidth,
        handle: handle,
      );
      final size = PhoneSet.sizeOf(
        tiles,
        width,
        grownTo: tileWidth,
        handle: handle != null,
      );
      final body = PhoneSet.sizeOf(tiles, width, grownTo: tileWidth);
      final over = handle == VerticalDirection.up
          ? size.height - body.height
          : 0.0;
      final left = (slot.center.dx - size.width / 2)
          .clamp(small.right - large.right, small.left - large.left)
          .clamp(
            edges.left,
            math.max(edges.left, edges.right - size.width),
          )
          .toDouble();
      final top = (slot.center.dy - body.height / 2 - over).clamp(
        small.bottom - large.bottom,
        small.top - large.top,
      );
      final shown = Offset(left, math.max(4.0, top.toDouble())) & size;
      final fits =
          shown.right <= edges.right &&
          large.shift(shown.topLeft).deflate(2).contains(small.center) &&
          beside.every(
            (other) => other.left < slot.left
                ? shown.left - other.left >= _leftOver
                : other.right - shown.right >= _leftOver,
          );
      if (fits || more <= _growth.least) {
        return (shown: shown, tileWidth: tileWidth);
      }
    }
  }

  Widget _sets(EdgeInsets padding, double width, TileDrag? held) {
    final grown = _grownSet(held);
    // Held to drag the set, so only while the set itself is marked.
    final handle = held == null && _pickFor == null && _cutSet == null;
    final height = _place(padding, width, grown, handle);
    // The sets make room for a drag: a drop goes where they lie.
    final dragging = widget.dragging;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.debugText case final text?)
          Text(text, style: Theme.of(context).textTheme.bodySmall),
        SizedBox(
          height: height,
          child: Stack(
            children: [
              for (final set in _board)
                Positioned.fromRect(
                  key: ValueKey('place-${set.id}'),
                  rect: _places[set.id]!.slot,
                  child: KeyedSubtree(
                    key: _setKeys.putIfAbsent(set.id, GlobalKey.new),
                    child: set.id != grown?.id
                        ? _setView(set, width, held)
                        : dragging != null
                        ? _setView(set, width, held, dragged: dragging.single)
                        : const SizedBox.expand(),
                  ),
                ),
              if (grown != null)
                Positioned.fromRect(
                  key: ValueKey('grown-${grown.id}'),
                  rect: _places[grown.id]!.shown,
                  // What is dragged comes from here, so it stays.
                  child: IgnorePointer(
                    ignoring: dragging != null,
                    child: Opacity(
                      opacity: dragging != null ? 0 : 1,
                      child: _setView(
                        grown,
                        width,
                        held,
                        grownTo: _grownTo,
                        handle: handle
                            ? _handleOf(_places[grown.id]!.slot, padding)
                            : null,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _setView(
    TileSet set,
    double width,
    TileDrag? held, {
    double? grownTo,
    VerticalDirection? handle,
    Tile? dragged,
  }) => PhoneSet(
    key: ValueKey(set.id),
    tileSet: set,
    maxWidth: width,
    // A set of one tile is only that tile, once it is marked.
    open:
        set.id == _openSetId &&
        !(set.tiles.length == 1 && held?.single != null),
    grownTo: grownTo,
    handle: handle,
    dragged: dragged,
    cutting: set.id == _cutSet?.id,
    uniting: _uniteSet != null,
    target:
        held != null &&
        !held.wholeSet &&
        (held.fromSetId == null || _solving && held.fromSetId != set.id),
    landedId: _landedId,
    selectedIds: {
      if (widget.markedId case final id?) id,
      if (_askedId case final id?) id,
      if (_pickFor case (final tile, _)) tile.id,
      if (held?.single case final tile? when !held!.fromDeck) tile.id,
      if (held != null && held.wholeSet && held.fromSetId == set.id)
        for (final tile in set.tiles) tile.id,
    },
    isUncertain: widget.isUncertain,
    isInConflict: widget.isInConflict,
    onTap: (spot) => _onSetTap(set, spot),
    onDropped: (drag, at) {
      widget.onPut(drag, TileDestination.insertIntoSet(set.id, at));
      setState(_letGo);
    },
  );

  // ---- what stands at the bottom

  Widget _bottom(
    Size size,
    EdgeInsets sides,
    TileDrag? held, {
    required bool upright,
  }) {
    final dragging = widget.dragging;
    final changing = _pickFor?.$1;
    final marked = held?.fromSetId == null ? null : held?.single;
    final sheet = PhoneTilePicker(
      color: _pickColor,
      picked: _pickedTile,
      changing: changing,
      marked: marked,
      onRemove: changing != null
          ? _onRemovePicked
          : () => _remove(marked!, held!),
      inPlay: _inPlay(),
      oneRow: !upright,
      sides: sides,
      onColor: (color) => setState(() {
        _pickColor = color;
        if (_held is _HeldTile) _letGo();
        if (_held is _HeldNew) _held = null;
      }),
      onPicked: _onPicked,
      onBare: _letGoBySheet,
      onClose: changing != null
          ? _endChange
          : () => setState(_closeSheet),
    );
    if (changing != null) return sheet;

    final rackOpen = _rackShown;
    final Widget actions;
    final String kind;
    if (dragging != null && !dragging.fromDeck && widget.canChange) {
      kind = 'remove';
      actions = PhoneRemoveZone(
        onDropped: (drag) {
          setState(() => _letGoOf(drag));
          widget.onReturned(drag);
        },
      );
    } else if (held != null && (held.wholeSet || widget.canChange)) {
      kind = 'held';
      actions = _heldActions(held);
    } else if (held == null && _openSet != null) {
      final set = _openSet!;
      kind = 'set';
      actions = _setActions(set);
    } else {
      kind = 'main';
      actions = _mainActions(upright: upright);
    }
    final bar = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: SizedBox(
        height: PhoneAction.height,
        // Solve stands where Remove was a moment ago. Nobody taps while
        // something is dragged.
        child: kind == 'remove'
            ? actions
            : PhoneSettle(key: ValueKey(kind), child: actions),
      ),
    );
    void dropOnRack(TileDrag drag) {
      setState(() => _letGoOf(drag));
      widget.onPut(drag, TileDestination.rack);
    }

    final strip = PhoneRackStrip(
      tiles: widget.state.rack,
      isUncertain: widget.isUncertain,
      isInConflict: widget.isInConflict,
      onTap: _onRackTap,
      onDropped: dropOnRack,
    );
    final rack = PhoneRack(
      tiles: widget.state.rack,
      // With the sheet open too, about two shelves.
      maxHeight: upright
          ? size.height * 0.4 - (_adding ? 130 : 44)
          : size.height - 236,
      markedId: _askedId ?? widget.markedId,
      heldId: held != null && held.fromRack ? held.single?.id : null,
      isUncertain: widget.isUncertain,
      isInConflict: widget.isInConflict,
      onTile: _onRackTile,
      onBare: _onBareRack,
      onClose: _onRackTap,
      onSort: widget.onSort,
      onClear: widget.onClearRack,
      onDropped: dropOnRack,
      withFront: upright,
    );
    if (upright) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ColoredBox(
            color: TableColors.tableNear,
            child: Padding(
              padding: EdgeInsets.fromLTRB(4, 0, 4, rackOpen ? 0 : 4),
              child: rackOpen ? rack : strip,
            ),
          ),
          if (_adding) sheet,
          bar,
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (rackOpen)
          ColoredBox(
            color: TableColors.tableNear,
            child: Padding(padding: sides, child: rack),
          ),
        if (_adding) sheet,
        Padding(
          padding: sides,
          child: Row(
            children: [
              Expanded(
                child: rackOpen
                    ? PhoneRackFront(
                        height: PhoneRackStrip.height,
                        count: widget.state.rack.length,
                        onClose: _onRackTap,
                        onSort: widget.onSort,
                        onClear: widget.onClearRack,
                      )
                    : strip,
              ),
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: bar,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Map<(String, int), int> _inPlay() {
    final counts = <(String, int), int>{};
    for (final tile in [
      for (final set in _board) ...set.tiles,
      ...widget.state.rack,
    ]) {
      final key = (tile.color, tile.value);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    return counts;
  }

  Widget _mainActions({required bool upright}) => Row(
    children: [
      if (widget.canChange) ...[
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('deck'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(PhoneAction.height),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              shape: PhoneAction.shape,
              backgroundColor: _adding ? TableColors.tan : null,
            ),
            onPressed: _toggleAdding,
            icon: Icon(_adding ? Icons.keyboard_arrow_down : Icons.add),
            label: const Text('Add tiles', maxLines: 1),
          ),
        ),
        const SizedBox(width: 10),
      ],
      Expanded(
        child: FilledButton.icon(
          key: const ValueKey('go'),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(PhoneAction.height),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            shape: PhoneAction.shape,
          ),
          onPressed: widget.onGo,
          icon: Icon(widget.goIcon),
          label: Text(widget.goLabel, maxLines: 1),
        ),
      ),
    ],
  );

  /// The same button whatever is marked. It shows that the sheet is open, and
  /// then closes it.
  Widget _addAction() => PhoneAction(
    key: const ValueKey('phone-add'),
    icon: _adding ? Icons.keyboard_arrow_down : Icons.add,
    label: 'Add tiles',
    lit: _adding,
    onPressed: _toggleAdding,
  );

  /// For a tile or a set that waits for its place. Where a tile can go is
  /// marked on the table.
  Widget _heldActions(TileDrag held) {
    if (held.wholeSet) return _heldSetActions(held);
    final tile = held.single!;
    final onTable = held.fromSetId != null;
    return Row(
      children: [
        if (held.fromDeck)
          PhoneAction(
            key: const ValueKey('phone-to-rack'),
            icon: Icons.view_stream_outlined,
            label: 'To rack',
            onPressed: () => _putHeld(TileDestination.rack),
          )
        else ...[
          PhoneAction(
            key: const ValueKey('phone-change'),
            icon: Icons.edit_outlined,
            label: 'Change',
            onPressed: () => _openChange(tile, held.fromSetId),
          ),
          // The open sheet has a larger button to remove a tile of the table.
          if (!onTable || !_adding)
            PhoneAction(
              key: const ValueKey('phone-remove'),
              icon: Icons.delete_outline,
              label: 'Remove',
              onPressed: () => _remove(tile, held),
            ),
        ],
        if (!onTable) _addAction(),
      ],
    );
  }

  /// A set moves one place at a time, and stays marked.
  Widget _heldSetActions(TileDrag held) {
    final first = _board.firstOrNull?.id == held.fromSetId;
    final last = _board.lastOrNull?.id == held.fromSetId;
    return Row(
      children: [
        PhoneAction(
          key: const ValueKey('phone-backward'),
          icon: Icons.arrow_back,
          label: 'Backward',
          onPressed: first ? null : () => _moveHeld(held, forward: false),
        ),
        PhoneAction(
          key: const ValueKey('phone-forward'),
          icon: Icons.arrow_forward,
          label: 'Forward',
          onPressed: last ? null : () => _moveHeld(held, forward: true),
        ),
        PhoneAction(
          key: const ValueKey('phone-to-rack'),
          icon: Icons.view_stream_outlined,
          label: 'To rack',
          onPressed: () => _putHeld(TileDestination.rack),
        ),
        if (widget.canChange) _addAction(),
      ],
    );
  }

  /// For the set that was tapped.
  Widget _setActions(TileSet set) {
    if (_cutSet != null) {
      return Row(
        children: [
          PhoneAction(
            key: const ValueKey('phone-cancel-split'),
            icon: Icons.close,
            label: 'Cancel',
            onPressed: () => setState(() => _splitting = false),
          ),
        ],
      );
    }
    if (_uniteSet != null) {
      return Row(
        children: [
          PhoneAction(
            key: const ValueKey('phone-cancel-unite'),
            icon: Icons.close,
            label: 'Cancel',
            onPressed: () => setState(() => _uniting = false),
          ),
        ],
      );
    }
    final splits =
        set.isInvalid &&
        (SetValidator.splitIntoValidSets(set.tiles)?.length ?? 0) > 1;
    return Row(
      children: [
        PhoneAction(
          key: const ValueKey('phone-move-set'),
          icon: Icons.open_with,
          label: 'Move set',
          onPressed: () => setState(() => _held = _HeldSet(set.id)),
        ),
        PhoneAction(
          key: const ValueKey('phone-split'),
          icon: Icons.content_cut,
          label: 'Split',
          onPressed: set.tiles.length < 2
              ? null
              : () => setState(() => _splitting = true),
        ),
        PhoneAction(
          key: const ValueKey('phone-unite'),
          icon: Icons.join_full,
          label: 'Unite',
          onPressed: _board.length < 2
              ? null
              : () => setState(() => _uniting = true),
        ),
        if (splits)
          PhoneAction(
            key: const ValueKey('phone-auto-split'),
            icon: Icons.auto_fix_high,
            label: 'Auto-split',
            onPressed: () {
              widget.onAutoSplit(set.id);
              setState(_letGo);
            },
          ),
        if (widget.canChange)
          PhoneAction(
            key: const ValueKey('phone-remove'),
            icon: Icons.delete_outline,
            label: 'Remove set',
            onPressed: () {
              widget.onReturned(TileDrag.set(set));
              setState(_letGo);
            },
          ),
        if (widget.canChange) _addAction(),
      ],
    );
  }
}

/// The one thing to know the first time, over the foot of the table. Taps go
/// through it.
class _FirstHint extends StatelessWidget {
  const _FirstHint({required this.solving});

  final bool solving;

  @override
  Widget build(BuildContext context) => Positioned(
    left: 16,
    right: 16,
    bottom: 10,
    child: IgnorePointer(
      child: Center(
        child: DecoratedBox(
          key: const ValueKey('phone-hint'),
          decoration: const BoxDecoration(
            color: TableColors.ink,
            borderRadius: BorderRadius.all(Radius.circular(20)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              solving
                  ? 'Tap a tile, then where it goes'
                  : 'Tap a set to work on it',
              textAlign: TextAlign.center,
              style: const TextStyle(color: TableColors.cream, fontSize: 14),
            ),
          ),
        ),
      ),
    ),
  );
}

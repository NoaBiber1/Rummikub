import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../logic/plural.dart';
import '../logic/set_validator.dart';
import '../models/models.dart';
import '../providers/game_provider.dart';
import '../services/hint_store.dart';
import 'drag_scroll.dart';
import 'phone_set.dart';
import 'phone_trays.dart';
import 'rummikub_tiles.dart';
import 'tabletop.dart';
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

/// The uncertain tiles, one at a time (see [PhoneCorrection.review]).
class PhoneReview {
  const PhoneReview({
    required this.target,
    required this.remaining,
    required this.onConfirm,
    required this.onSkip,
    required this.onDone,
  });

  /// The tile in question and its set (null: the rack); null when none is
  /// left.
  final (Tile, String?)? target;
  final int remaining;
  final ValueChanged<Tile> onConfirm;
  final VoidCallback onSkip;
  final VoidCallback onDone;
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

/// A whole set.
class _HeldSet extends _Held {
  const _HeldSet(this.id);
  final String id;
}

/// The correction screen on a phone: the table over most of the screen, with
/// tiles as large as a finger, and as little as possible around it.
///
/// Sets lie in reading order, not where they were put down: there is no room
/// for a table to arrange. A set shows its label and what can be done
/// with it (move, split, remove) once it is tapped ([PhoneSet]). The rack is a low strip that
/// opens on a tap ([PhoneRackStrip], [PhoneRack]); new tiles come from a sheet
/// at the bottom ([PhoneTilePicker]).
///
/// Everything can be done by tapping: a tile, then the place it goes to (a
/// set, the bare table, the rack). Dragging works as on a wide window, with a
/// long press on a touch screen; while something is dragged, the bottom bar is
/// the place to drop it to remove it.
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
    this.uncertainCount = 0,
    this.onReview,
    this.review,
    this.warning,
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

  /// Off in a challenge, whose tiles cannot be added, changed or removed.
  final bool canChange;

  /// The tile that stands out: under review, or tapped in a photo. It is
  /// brought into view.
  final String? markedId;
  final bool Function(Tile tile)? isUncertain;
  final bool Function(Tile tile)? isInConflict;
  final void Function(Tile original, Tile updated, String? setId)? onChanged;
  final void Function(Tile tile, String? setId)? onDeleted;
  final VoidCallback? onClearRack;
  final VoidCallback? onPhotos;

  final int uncertainCount;
  final VoidCallback? onReview;

  /// Set while the uncertain tiles are gone through.
  final PhoneReview? review;

  /// Tiles there are too many of, in words.
  final String? warning;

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

  /// The set that was tapped.
  String? _openSetId;
  _Held? _held;

  /// Split was pressed: the next tap on the open set cuts it.
  bool _splitting = false;
  bool _rackOpen = false;

  /// The sheet of new tiles is open; [_pickFor] is the tile it changes, else
  /// it adds.
  bool _picking = false;
  (Tile, String?)? _pickFor;
  String _pickColor = 'RED';

  /// The new tile that waits for its place.
  Tile? _picked;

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
    if (widget.review != null && old.review == null) _letGo();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  List<TileSet> get _board => widget.state.board;

  TileSet? _set(String? id) => _board.where((set) => set.id == id).firstOrNull;

  TileSet? get _openSet => _set(_openSetId);

  /// The open set, while it waits for the place of its cut. Undo may have
  /// taken it, or its tiles, away.
  TileSet? get _cutSet {
    final set = _splitting ? _openSet : null;
    return set == null || set.tiles.length < 2 ? null : set;
  }

  /// What is held, as a drag; null when nothing is, or when it is gone.
  TileDrag? get _heldDrag {
    if (_picking) {
      final picked = _picked;
      return picked == null || _pickFor != null
          ? null
          : TileDrag(picked, fromDeck: true);
    }
    switch (_held) {
      case null:
        return null;
      case _HeldSet(:final id):
        final set = _set(id);
        return set == null ? null : TileDrag.set(set);
      case _HeldTile(:final id, :final setId):
        final tiles = setId == null ? widget.state.rack : _set(setId)?.tiles;
        final tile = tiles?.where((tile) => tile.id == id).firstOrNull;
        return tile == null ? null : TileDrag(tile, fromSetId: setId);
    }
  }

  void _letGo() {
    _splitting = false;
    _held = null;
    _openSetId = null;
    _picking = false;
    _pickFor = null;
    _picked = null;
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
    if (set == null) return;
    // The review is done with the rack.
    if (widget.review != null) _rackOpen = false;
    _showSet(set.id);
  }

  /// Scrolls just far enough to show the whole set.
  void _showSet(String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final set = _setKeys[id]?.currentContext?.findRenderObject();
      if (!mounted || set == null || !_scroll.hasClients) return;
      const margin = 10.0;
      final viewport = RenderAbstractViewport.of(set);
      final atTop = viewport.getOffsetToReveal(set, 0).offset - margin;
      final atBottom = viewport.getOffsetToReveal(set, 1).offset + margin;
      final position = _scroll.position;
      // One that does not fit shows from its top.
      final to = math
          .min(atTop, math.max(atBottom, position.pixels))
          .clamp(position.minScrollExtent, position.maxScrollExtent);
      if (to == position.pixels) return;
      _scroll.animateTo(
        to,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  /// Puts what is held on [destination]. A new tile stays off: the sheet is
  /// ready for the next.
  void _putHeld(TileDestination destination) {
    final drag = _heldDrag;
    if (drag == null) return;
    final known = {for (final set in _board) set.id};
    widget.onPut(drag, destination);
    setState(() {
      _held = null;
      _openSetId = null;
      _picked = null;
    });
    if (destination.kind != TileDestKind.newSet) return;
    // A new set lies at the end, maybe out of view.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final added =
          _board.where((set) => !known.contains(set.id)).firstOrNull ??
          (drag.wholeSet ? _set(drag.fromSetId) : null);
      if (added != null) _showSet(added.id);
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

  void _onSetTap(TileSet set, PhoneSetSpot spot) {
    widget.onTouched?.call();
    final held = _heldDrag;
    if (held != null) {
      if (held.wholeSet && held.fromSetId == set.id) {
        setState(_letGo);
        return;
      }
      if (held.single?.id == set.tiles.elementAtOrNull(spot.tile)?.id) {
        setState(() => _held = null);
        return;
      }
      _putHeld(TileDestination.insertIntoSet(set.id, spot.insertAt));
      return;
    }
    if (_picking) {
      // No tile was picked yet: the table is only looked at.
      return;
    }
    if (_cutSet?.id == set.id) {
      widget.onSplit(set.id, spot.insertAt.clamp(1, set.tiles.length - 1));
      setState(_letGo);
      return;
    }
    final tile = set.tiles.elementAtOrNull(spot.tile);
    if (_openSetId == set.id && tile != null) {
      setState(() => _held = _HeldTile(tile.id, set.id));
      return;
    }
    _endReview();
    HintStore.markSeen(_hint);
    setState(() {
      _openSetId = set.id;
      _held = null;
      _splitting = false;
    });
    _showSet(set.id);
  }

  void _onRackTile(Tile tile) {
    widget.onTouched?.call();
    final held = _heldDrag;
    if (held != null && held.single?.id == tile.id) {
      setState(() => _held = null);
      return;
    }
    if (held != null && !held.fromRack) {
      _putHeld(TileDestination.rack);
      return;
    }
    if (_picking) return;
    _endReview();
    setState(() {
      _letGo();
      _held = _HeldTile(tile.id, null);
    });
  }

  void _onRackTap() {
    final held = _heldDrag;
    if (held != null && !held.fromRack) {
      _putHeld(TileDestination.rack);
      return;
    }
    setState(() {
      _rackOpen = !_rackOpen;
      if (!_rackOpen) _held = null;
    });
  }

  void _onTableTap() {
    widget.onTouched?.call();
    if (_heldDrag != null) {
      _putHeld(TileDestination.newSet);
    } else if (_openSetId != null) {
      setState(_letGo);
    }
  }

  void _endReview() => widget.review?.onDone();

  void _openPicker({(Tile, String?)? change}) => setState(() {
    final review = widget.review != null;
    if (!review) _letGo();
    _picking = true;
    _picked = null;
    _pickFor = change;
    if (change case (final tile, _)) _pickColor = tile.color;
  });

  void _closePicker() => setState(() {
    _picking = false;
    _pickFor = null;
    _picked = null;
  });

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
      _closePicker();
      return;
    }
    setState(() {
      final again = _picked?.color == color && _picked?.value == value;
      _picked = again ? null : Tile(color: color, value: value);
    });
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
            if (widget.warning case final warning? when upright)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                child: _warning(warning),
              ),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(child: _table(sides, held)),
                  if (_showsHint(held)) const _FirstHint(),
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

  bool _showsHint(TileDrag? held) =>
      _board.isNotEmpty &&
      held == null &&
      !_picking &&
      widget.review == null &&
      !HintStore.seen(_hint);

  // ---- the bar at the top

  Widget _topBar(EdgeInsets sides, TileDrag? held, {required bool upright}) {
    final review = widget.review;
    final String title;
    VoidCallback? cancel;
    if (held != null && !_picking) {
      title = held.wholeSet
          ? 'Tap where the set goes'
          : 'Tap where ${PhoneTilePicker.nameOf(held.single!)} goes';
      cancel = () => setState(() => _held = null);
    } else if (_cutSet != null) {
      title = 'Tap where to cut';
      cancel = () => setState(() => _splitting = false);
    } else if (review != null) {
      title = review.target == null
          ? 'All tiles checked'
          : '${review.remaining} to check';
      cancel = review.onDone;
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
                  if (widget.warning case final warning?)
                    Flexible(flex: 4, child: _warning(warning, lines: 1)),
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
                if (cancel == null && widget.uncertainCount > 0)
                  _ReviewPill(
                    count: widget.uncertainCount,
                    onPressed: widget.onReview,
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

  Widget _warning(String warning, {int lines = 2}) => Container(
    key: const ValueKey('tile-count-warning'),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: TableColors.cream,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: kConflictTileColor, width: 1.5),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.error_outline, color: kConflictTileColor, size: 18),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            warning,
            maxLines: lines,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: TableColors.ink,
              fontSize: 12.5,
              height: 1.25,
            ),
          ),
        ),
      ],
    ),
  );

  // ---- the table

  Widget _table(EdgeInsets sides, TileDrag? held) {
    final padding = EdgeInsets.fromLTRB(
      sides.left + 8,
      10,
      sides.right + 8,
      12,
    );
    return DragTarget<TileDrag>(
      onAcceptWithDetails: (details) {
        widget.onPut(
          details.data,
          TileDestination.newSetAt(_orderAt(details.offset)),
        );
        setState(_letGoOfTable);
      },
      builder: (context, _, __) => GestureDetector(
        key: const ValueKey('phone-table'),
        behavior: HitTestBehavior.opaque,
        onTap: _onTableTap,
        child: LayoutBuilder(
          builder: (context, view) {
            final width = view.maxWidth - padding.horizontal;
            return DragScroll(
              controller: _scroll,
              dragging: widget.dragging != null,
              child: SingleChildScrollView(
                key: const ValueKey('phone-scroll'),
                controller: _scroll,
                padding: padding,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minWidth: width,
                    minHeight: math.max(0, view.maxHeight - padding.vertical),
                  ),
                  child: _board.isEmpty ? _empty() : _sets(width, held),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// A drop on the table ends what was tapped before it.
  void _letGoOfTable() {
    _held = null;
    _openSetId = null;
    _splitting = false;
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

  Widget _sets(double width, TileDrag? held) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.debugText case final text?)
        Text(text, style: Theme.of(context).textTheme.bodySmall),
      Wrap(
        spacing: PhoneSet.spacing,
        runSpacing: PhoneSet.spacing,
        alignment: WrapAlignment.center,
        children: [
          for (final set in _board)
            KeyedSubtree(
              key: _setKeys.putIfAbsent(set.id, GlobalKey.new),
              child: PhoneSet(
                key: ValueKey(set.id),
                tileSet: set,
                maxWidth: width,
                open: set.id == _openSetId,
                cutting: set.id == _cutSet?.id,
                target: held != null && held.fromSetId != set.id,
                selectedIds: {
                  if (widget.markedId case final id?) id,
                  if (held?.single case final tile? when !held!.fromDeck)
                    tile.id,
                  if (held != null && held.wholeSet && held.fromSetId == set.id)
                    for (final tile in set.tiles) tile.id,
                },
                isUncertain: widget.isUncertain,
                isInConflict: widget.isInConflict,
                onTap: (spot) => _onSetTap(set, spot),
                onDropped: (drag, at) {
                  widget.onPut(drag, TileDestination.insertIntoSet(set.id, at));
                  setState(_letGoOfTable);
                },
              ),
            ),
        ],
      ),
    ],
  );

  // ---- what stands at the bottom

  Widget _bottom(
    Size size,
    EdgeInsets sides,
    TileDrag? held, {
    required bool upright,
  }) {
    final dragging = widget.dragging;
    if (_picking) {
      return PhoneTilePicker(
        color: _pickColor,
        picked: _picked,
        changing: _pickFor?.$1,
        inPlay: _inPlay(),
        oneRow: !upright,
        sides: sides,
        onColor: (color) => setState(() {
          _pickColor = color;
          _picked = null;
        }),
        onPicked: _onPicked,
        onNewSet: held == null ? null : () => _putHeld(TileDestination.newSet),
        onRack: held == null ? null : () => _putHeld(TileDestination.rack),
        onClose: _closePicker,
      );
    }

    final toRack = held != null && !held.fromRack;
    final rackOpen = _rackOpen;
    final Widget actions;
    if (dragging != null && !dragging.fromDeck && widget.canChange) {
      actions = PhoneRemoveZone(
        onDropped: (drag) {
          widget.onReturned(drag);
          setState(_letGo);
        },
      );
    } else if (held != null) {
      actions = _heldActions(held);
    } else if (widget.review case final review?) {
      actions = _reviewActions(review);
    } else if (_openSet case final set?) {
      actions = _setActions(set);
    } else {
      actions = _mainActions(upright: upright);
    }
    final bar = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: SizedBox(height: PhoneAction.height, child: actions),
    );
    void dropOnRack(TileDrag drag) {
      widget.onPut(drag, TileDestination.rack);
      setState(_letGoOfTable);
    }

    final strip = PhoneRackStrip(
      tiles: widget.state.rack,
      target: toRack,
      onTap: _onRackTap,
      onDropped: dropOnRack,
    );
    final rack = PhoneRack(
      tiles: widget.state.rack,
      maxHeight: upright ? size.height * 0.4 - 44 : size.height - 236,
      markedId: widget.markedId,
      heldId: held != null && held.fromRack ? held.single?.id : null,
      target: toRack,
      isUncertain: widget.isUncertain,
      isInConflict: widget.isInConflict,
      onTile: _onRackTile,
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
            ),
            onPressed: _openPicker,
            icon: const Icon(Icons.add),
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

  /// For a tile or a set that waits for its place.
  Widget _heldActions(TileDrag held) {
    if (held.wholeSet) return _heldSetActions(held);
    final tile = held.single;
    return Row(
      children: [
        PhoneAction(
          key: const ValueKey('phone-new-set'),
          icon: Icons.add_box_outlined,
          label: 'New set',
          onPressed: () => _putHeld(TileDestination.newSet),
        ),
        if (!held.fromRack)
          PhoneAction(
            key: const ValueKey('phone-to-rack'),
            icon: Icons.view_stream_outlined,
            label: 'To rack',
            onPressed: () => _putHeld(TileDestination.rack),
          ),
        if (widget.canChange) ...[
          if (tile != null)
            PhoneAction(
              key: const ValueKey('phone-change'),
              icon: Icons.edit_outlined,
              label: 'Change',
              onPressed: () => _openPicker(change: (tile, held.fromSetId)),
            ),
          PhoneAction(
            key: const ValueKey('phone-remove'),
            icon: Icons.delete_outline,
            label: 'Remove',
            onPressed: () {
              if (tile == null) {
                widget.onReturned(held);
              } else {
                widget.onDeleted?.call(tile, held.fromSetId);
              }
              setState(_letGo);
            },
          ),
        ],
      ],
    );
  }

  /// A set also moves one place at a time, and is let go when it is there.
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
        PhoneAction(
          key: const ValueKey('phone-done'),
          icon: Icons.check,
          label: 'Done',
          filled: true,
          onPressed: () => setState(_letGo),
        ),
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
        PhoneAction(
          key: const ValueKey('phone-done'),
          icon: Icons.check,
          label: 'Done',
          filled: true,
          onPressed: () => setState(_letGo),
        ),
      ],
    );
  }

  Widget _reviewActions(PhoneReview review) {
    final target = review.target;
    if (target == null) {
      return Row(
        key: const ValueKey('review-card'),
        children: [
          PhoneAction(
            key: const ValueKey('review-done'),
            icon: Icons.check,
            label: 'Close',
            filled: true,
            onPressed: review.onDone,
          ),
        ],
      );
    }
    final (tile, _) = target;
    return Row(
      key: const ValueKey('review-card'),
      children: [
        SizedBox(
          height: PhoneAction.height,
          child: FittedBox(
            child: TileView(tile: tile, look: TileLook.flat, uncertain: true),
          ),
        ),
        const SizedBox(width: 6),
        PhoneAction(
          key: const ValueKey('review-confirm'),
          icon: Icons.check,
          label: 'Looks right',
          filled: true,
          flex: 3,
          onPressed: () => review.onConfirm(tile),
        ),
        if (widget.canChange)
          PhoneAction(
            key: const ValueKey('review-edit'),
            icon: Icons.edit_outlined,
            label: 'Change',
            flex: 2,
            onPressed: () => _openPicker(change: target),
          ),
        if (review.remaining > 1)
          PhoneAction(
            key: const ValueKey('review-skip'),
            icon: Icons.skip_next_outlined,
            label: 'Skip',
            flex: 2,
            onPressed: review.onSkip,
          ),
      ],
    );
  }
}

/// The one thing to know the first time, over the foot of the table. Taps go
/// through it.
class _FirstHint extends StatelessWidget {
  const _FirstHint();

  @override
  Widget build(BuildContext context) => const Positioned(
    left: 16,
    right: 16,
    bottom: 10,
    child: IgnorePointer(
      child: Center(
        child: DecoratedBox(
          key: ValueKey('phone-hint'),
          decoration: BoxDecoration(
            color: TableColors.ink,
            borderRadius: BorderRadius.all(Radius.circular(20)),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              'Tap a set to move or split it',
              textAlign: TextAlign.center,
              style: TextStyle(color: TableColors.cream, fontSize: 14),
            ),
          ),
        ),
      ),
    ),
  );
}

/// How many tiles recognition was unsure of; opens the review.
class _ReviewPill extends StatelessWidget {
  const _ReviewPill({required this.count, required this.onPressed});

  final int count;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Check ${countOf(count, 'uncertain tile')}',
    child: TextButton.icon(
      key: const ValueKey('review-uncertain'),
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 6),
      ),
      onPressed: onPressed,
      icon: const Icon(Icons.help, color: kUncertainTileColor, size: 20),
      label: Text('Check $count', maxLines: 1),
    ),
  );
}

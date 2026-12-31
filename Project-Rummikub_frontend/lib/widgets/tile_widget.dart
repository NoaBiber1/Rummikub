import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import 'rummikub_tiles.dart';
import 'tabletop.dart';
import 'tile_note.dart';
import 'tile_picker.dart';

/// Between two tiles of a set lying on the table.
const kTileGap = 3.0;

/// What is being dragged or held in hand, and where it was picked up: one
/// tile or a whole set.
class TileDrag {
  TileDrag(Tile tile, {this.fromSetId, this.fromDeck = false})
      : tiles = [tile],
        wholeSet = false;

  /// A set held by its label; it may be empty.
  TileDrag.set(TileSet set)
      : tiles = set.tiles,
        fromSetId = set.id,
        fromDeck = false,
        wholeSet = true;

  final List<Tile> tiles;

  /// The set the tiles lie in; null for the rack and the deck.
  final String? fromSetId;

  /// A new tile from the deck, not in play yet.
  final bool fromDeck;

  final bool wholeSet;

  /// Where on its source the drag was picked up, in the source's own size, and
  /// how large that is drawn on the screen (a scaled-down board).
  Offset? grab;
  double scale = 1;

  /// The only tile, when one tile (not a set) is held.
  Tile? get single => wholeSet || tiles.length != 1 ? null : tiles.single;

  bool get fromRack => fromSetId == null && !fromDeck;
}

/// Sent up the tree when a drag starts ([drag] set) and when it ends (null).
class TileDragNotification extends Notification {
  const TileDragNotification(this.drag);

  final TileDrag? drag;
}

/// [child] as a drag source for [data]. The dragged tiles are drawn as large
/// as they lie on the table (the board may be scaled down), and drop targets
/// read the pointer from the drop offset. A single tile hangs on the pointer
/// by its center; a set ([tilesAt] given) stays under the spot it was picked
/// up by, so it lands where it is seen. Touch screens start the drag with a
/// long press, so the scrolling board under a tile still scrolls; [immediate]
/// skips that where nothing scrolls.
class TileDraggable extends StatelessWidget {
  const TileDraggable({
    super.key,
    required this.data,
    required this.look,
    required this.child,
    this.tilesAt,
    this.immediate = false,
    this.dimSource = true,
    this.onActiveChanged,
  });

  final TileDrag data;
  final TileLook look;
  final Widget child;

  /// For a set held by the strip above its tiles: from [child]'s top-left
  /// corner to the first tile's.
  final Offset? tilesAt;
  final bool immediate;

  /// Dim [child] while its tiles are dragged; off for a handle, whose tiles
  /// are elsewhere.
  final bool dimSource;

  /// The drag started (true) or ended (false).
  final ValueChanged<bool>? onActiveChanged;

  /// The pointer is the drag's own point; notes where on [child] it is and
  /// how large [child] is drawn.
  Offset _pickUp(Draggable<Object> _, BuildContext context, Offset pointer) {
    final box = context.findRenderObject()! as RenderBox;
    data
      ..grab = box.globalToLocal(pointer)
      ..scale = (box.localToGlobal(const Offset(1, 0)) -
              box.localToGlobal(Offset.zero))
          .dx;
    return Offset.zero;
  }

  Widget _feedback() {
    if (data.tiles.isEmpty) {
      return DecoratedBox(
        decoration: tableSheet(),
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Text(
            'Empty set',
            style: TextStyle(color: TableColors.ink, fontSize: 14),
          ),
        ),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final tile in data.tiles)
          Padding(
            padding: EdgeInsets.only(right: tilesAt == null ? 0 : kTileGap),
            child: TileView(tile: tile, look: look, selected: true),
          ),
      ],
    );
  }

  /// [_feedback] as it hangs on the pointer, once [_pickUp] has run.
  Widget _hanging() {
    final tilesAt = this.tilesAt;
    if (tilesAt == null) {
      return FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: Transform.scale(scale: 1.12 * data.scale, child: _feedback()),
      );
    }
    return Transform.translate(
      offset: (tilesAt - (data.grab ?? tilesAt)) * data.scale,
      child: Transform.scale(
        scale: data.scale,
        alignment: Alignment.topLeft,
        child: _feedback(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final feedback = Material(
      type: MaterialType.transparency,
      child: Builder(builder: (_) => _hanging()),
    );
    void active(bool value) {
      onActiveChanged?.call(value);
      if (context.mounted) {
        TileDragNotification(value ? data : null).dispatch(context);
      }
    }

    final whenDragging =
        dimSource ? Opacity(opacity: 0.3, child: child) : child;
    if (isTouchPlatform && !immediate) {
      return LongPressDraggable<TileDrag>(
        data: data,
        delay: const Duration(milliseconds: 200),
        dragAnchorStrategy: _pickUp,
        feedback: feedback,
        childWhenDragging: whenDragging,
        onDragStarted: () => active(true),
        onDragEnd: (_) => active(false),
        child: child,
      );
    }
    return Draggable<TileDrag>(
      data: data,
      dragAnchorStrategy: _pickUp,
      feedback: feedback,
      childWhenDragging: whenDragging,
      onDragStarted: () => active(true),
      onDragEnd: (_) => active(false),
      child: child,
    );
  }
}

/// Whether this platform is driven by touch: no hover, and drags start with a
/// long press.
bool get isTouchPlatform => switch (defaultTargetPlatform) {
      TargetPlatform.android ||
      TargetPlatform.iOS ||
      TargetPlatform.fuchsia =>
        true,
      _ => false,
    };

/// A [TileView] that rises a little while hovered or selected, and then shows
/// a pencil in its corner: the pencil spreads out every tile there is
/// ([showTilePicker]), to swap this one for the right one.
///
/// A tap does nothing else, as at a real table. A touch screen has no hover,
/// so there a tap shows the pencil (on one tile at a time) instead. Only
/// marked tiles answer a tap: one recognition was [uncertain] of asks whether
/// it is right ([askAboutTile]), one there are too many of says so
/// ([showTooManyNote]).
///
/// Picking a tile reports it through [onEdit]; Remove there calls [onDelete].
/// With [dragData] the tile can also be dragged (see [TileDraggable]).
class TileWidget extends StatefulWidget {
  const TileWidget({
    super.key,
    required this.tile,
    required this.look,
    this.selected = false,
    this.uncertain = false,
    this.conflict = false,
    this.onEdit,
    this.onDelete,
    this.dragData,
  });

  final Tile tile;
  final TileLook look;
  final bool selected;
  final bool uncertain;

  /// One of the tiles there are too many of (see [TileView.conflict]).
  final bool conflict;
  final ValueChanged<Tile>? onEdit;
  final VoidCallback? onDelete;
  final TileDrag? dragData;

  @override
  State<TileWidget> createState() => _TileWidgetState();
}

class _TileWidgetState extends State<TileWidget> {
  /// The tile whose pencil a tap showed on a touch screen.
  static final _pencilShown = ValueNotifier<State<TileWidget>?>(null);

  bool _hovered = false;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _pencilShown.addListener(_onPencilShown);
  }

  @override
  void dispose() {
    _pencilShown.removeListener(_onPencilShown);
    if (_pencilShown.value == this) _pencilShown.value = null;
    super.dispose();
  }

  void _onPencilShown() {
    if (mounted) setState(() {});
  }

  void _togglePencil() =>
      _pencilShown.value = _pencilShown.value == this ? null : this;

  Future<void> _edit() async {
    if (_pencilShown.value == this) _pencilShown.value = null;
    final result = await showTilePicker(
      context,
      widget.tile,
      canRemove: widget.onDelete != null,
    );
    if (result == null) return;
    if (result.delete) {
      widget.onDelete?.call();
    } else {
      widget.onEdit?.call(
        widget.tile.copyWith(color: result.color, value: result.value),
      );
    }
  }

  /// Recognition was unsure: Yes settles the tile as it is, No opens the
  /// picker.
  Future<void> _ask() async {
    setState(() => _asking = true);
    final right = await askAboutTile(
      context,
      widget.tile,
      tooMany: widget.conflict,
    );
    if (!mounted) return;
    setState(() => _asking = false);
    if (right == true) widget.onEdit?.call(widget.tile.copyWith());
    if (right == false) await _edit();
  }

  VoidCallback? _onTap(bool canEdit) {
    if (canEdit && widget.uncertain) return _ask;
    final pencil = canEdit && isTouchPlatform ? _togglePencil : null;
    if (!widget.conflict) return pencil;
    return () {
      pencil?.call();
      showTooManyNote(context);
    };
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.dragData;
    final canEdit = widget.onEdit != null;
    final raised =
        _hovered || widget.selected || (canEdit && _pencilShown.value == this);
    final tile = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Transform.translate(
        offset: Offset(0, raised ? -3 : 0),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            TileView(
              tile: widget.tile,
              selected: widget.selected || _asking,
              uncertain: widget.uncertain,
              conflict: widget.conflict,
              onTap: _onTap(canEdit),
              look: widget.look,
            ),
            if (raised && canEdit)
              // Above the number, and clear of the seam along the right edge.
              Positioned(top: -3, right: 7, child: _Pencil(onPressed: _edit)),
          ],
        ),
      ),
    );
    if (data == null) return tile;
    return TileDraggable(data: data, look: widget.look, child: tile);
  }
}

class _Pencil extends StatelessWidget {
  const _Pencil({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Change this tile',
      child: Material(
        color: TableColors.cream,
        shape: const CircleBorder(
          side: BorderSide(color: TableColors.fieldBorder),
        ),
        child: InkWell(
          key: const Key('tile_edit'),
          customBorder: const CircleBorder(),
          hoverColor: TableColors.tan,
          onTap: onPressed,
          child: const Padding(
            padding: EdgeInsets.all(3),
            child: Icon(Icons.edit, size: 14, color: TableColors.wood),
          ),
        ),
      ),
    );
  }
}

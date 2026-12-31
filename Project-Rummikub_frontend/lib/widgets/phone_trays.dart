import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/models.dart';
import 'phone_set.dart';
import 'rack_widget.dart';
import 'rummikub_tiles.dart';
import 'tabletop.dart';
import 'tile_widget.dart';

/// A button of the phone's bottom bar: an icon over its name.
class PhoneAction extends StatelessWidget {
  const PhoneAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.flex = 1,
    this.lit = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final int flex;

  /// What it opens is open.
  final bool lit;

  static const height = 48.0;
  static final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
  );

  @override
  Widget build(BuildContext context) {
    final style = ButtonStyle(
      shape: WidgetStatePropertyAll(shape),
      backgroundColor: lit
          ? const WidgetStatePropertyAll(TableColors.tan)
          : null,
      padding: const WidgetStatePropertyAll(EdgeInsets.zero),
      minimumSize: const WidgetStatePropertyAll(Size.fromHeight(height)),
    );
    final child = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 21),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            maxLines: 1,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
    return Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: OutlinedButton(
          style: style,
          onPressed: onPressed,
          child: child,
        ),
      ),
    );
  }
}

/// In place of the bottom bar while something in play is dragged.
class PhoneRemoveZone extends StatelessWidget {
  const PhoneRemoveZone({super.key, required this.onDropped});

  final ValueChanged<TileDrag> onDropped;

  @override
  Widget build(BuildContext context) => DragTarget<TileDrag>(
    key: const Key('phone_remove_zone'),
    onAcceptWithDetails: (details) => onDropped(details.data),
    builder: (context, over, _) {
      final lit = over.isNotEmpty;
      final ink = lit ? Colors.white : kConflictTileColor;
      return Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: lit ? kConflictTileColor : TableColors.cream,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: kConflictTileColor, width: 1.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.delete_outline, color: ink),
            const SizedBox(width: 8),
            Text(
              lit ? 'Let go to remove' : 'Drop here to remove',
              style: TextStyle(color: ink, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      );
    },
  );
}

/// The + on the rack, there while a tile of the table is marked or the sheet of
/// new tiles is open: it puts one tile on the rack, the marked one, the new one
/// that waits, or the next one. It takes the place of a few
/// tiles at the right end, open or closed, and no tap that is meant for them.
class PhoneRackAdd extends StatelessWidget {
  const PhoneRackAdd({
    super.key,
    required this.lit,
    required this.inviting,
    required this.onPressed,
  });

  /// The next tile that is picked goes to the rack.
  final bool lit;

  /// A tile is marked that can go here.
  final bool inviting;
  final VoidCallback onPressed;

  static const width = 56.0;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: lit,
    label: 'Add to the rack',
    child: GestureDetector(
      key: const ValueKey('rack-add'),
      behavior: HitTestBehavior.opaque,
      onTap: onPressed,
      child: SizedBox(
        width: width,
        child: Center(
          child: Container(
            width: 48,
            height: 36,
            decoration: BoxDecoration(
              color: lit ? TableColors.hot : TableColors.cream,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: lit || inviting ? TableColors.hot : TableColors.dash,
                width: inviting ? 3 : 1,
              ),
            ),
            child: const Icon(Icons.add, size: 26, color: TableColors.ink),
          ),
        ),
      ),
    ),
  );
}

/// The closed rack: one low strip of small tiles, as many as fit, and how
/// many more there are. A tap opens it. With [add], the + on it, these are the
/// last tiles, where new ones come; also as long as the last one stands out.
class PhoneRackStrip extends StatelessWidget {
  const PhoneRackStrip({
    super.key,
    required this.tiles,
    required this.onTap,
    required this.onDropped,
    this.add,
    this.target = false,
    this.landedId,
    this.isUncertain,
    this.isInConflict,
  });

  final List<Tile> tiles;
  final PhoneRackAdd? add;

  /// The next new tile goes here: it is framed as a marked set is.
  final bool target;

  /// The tile that was put here last.
  final String? landedId;
  final bool Function(Tile tile)? isUncertain;
  final bool Function(Tile tile)? isInConflict;
  final VoidCallback onTap;
  final ValueChanged<TileDrag> onDropped;

  static const height = 52.0;
  static const _tile = 21.0;
  static const _gap = 1.5;
  static const _label = 46.0;
  static const _more = 40.0;

  @override
  Widget build(BuildContext context) => DragTarget<TileDrag>(
    onWillAcceptWithDetails: (details) => !details.data.fromRack,
    onAcceptWithDetails: (details) => onDropped(details.data),
    builder: (context, over, _) => GestureDetector(
      key: const ValueKey('rack-strip'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: height,
        foregroundDecoration: over.isNotEmpty || target
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: TableColors.hot, width: 3),
              )
            : null,
        child: WoodLip(child: LayoutBuilder(builder: _content)),
      ),
    ),
  );

  Widget _content(BuildContext context, BoxConstraints constraints) {
    const ink = TextStyle(
      color: kRackInk,
      fontWeight: FontWeight.w700,
      fontSize: 11.5,
    );
    final add = this.add;
    final room =
        constraints.maxWidth - _label - (add == null ? 8 : PhoneRackAdd.width);
    var shown = math.min(tiles.length, room ~/ (_tile + _gap));
    if (shown < tiles.length) {
      shown = math.max(0, (room - _more) ~/ (_tile + _gap));
    }
    final more = shown < tiles.length
        ? SizedBox(
            width: _more,
            child: Center(
              child: Text(
                '+${tiles.length - shown}',
                key: const ValueKey('rack-more'),
                style: ink.copyWith(fontSize: 14),
              ),
            ),
          )
        : null;
    final fromEnd =
        add != null || tiles.skip(shown).any((tile) => tile.id == landedId);
    return Row(
      children: [
        const SizedBox(
          width: _label,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              children: [
                Icon(Icons.keyboard_arrow_up, color: kRackInk, size: 20),
                Text('Rack', style: ink),
              ],
            ),
          ),
        ),
        if (tiles.isEmpty) const Text('Empty', style: ink),
        if (fromEnd && more != null) more,
        for (final tile
            in fromEnd
                ? tiles.skip(tiles.length - shown)
                : tiles.take(shown))
          Padding(
            padding: const EdgeInsets.only(right: _gap),
            child: SizedBox(
              width: _tile,
              child: FittedBox(
                child: TileView(
                  tile: tile,
                  look: TileLook.flat,
                  highlighted: tile.id == landedId,
                  uncertain: isUncertain?.call(tile) ?? false,
                  conflict: isInConflict?.call(tile) ?? false,
                ),
              ),
            ),
          ),
        if (!fromEnd && more != null) more,
        if (add != null) ...[const Spacer(), add],
      ],
    );
  }
}

/// The open rack: its tiles standing on as many shelves as it takes, in rack
/// order. Past [maxHeight] the shelves scroll; the front lip, with the count,
/// Sort and Clear, stays.
class PhoneRack extends StatefulWidget {
  const PhoneRack({
    super.key,
    required this.tiles,
    required this.maxHeight,
    required this.onTile,
    required this.onBare,
    required this.onClose,
    required this.onSort,
    required this.onDropped,
    this.onClear,
    this.add,
    this.target = false,
    this.landedId,
    this.markedId,
    this.heldId,
    this.isUncertain,
    this.isInConflict,
    this.withFront = true,
  });

  final List<Tile> tiles;

  /// Of the shelves; the front lip comes on top of it.
  final double maxHeight;
  final ValueChanged<Tile> onTile;

  /// The wood beside the tiles was tapped.
  final VoidCallback onBare;
  final VoidCallback onClose;
  final VoidCallback onSort;
  final VoidCallback? onClear;
  final ValueChanged<TileDrag> onDropped;

  /// The + on its front lip.
  final PhoneRackAdd? add;

  /// The next new tile goes here: it is framed as a marked set is.
  final bool target;

  /// The tile that was put here last. It is brought into view.
  final String? landedId;

  /// Stands out, and is brought into view.
  final String? markedId;
  final String? heldId;
  final bool Function(Tile tile)? isUncertain;
  final bool Function(Tile tile)? isInConflict;

  /// Off where the front lip ([PhoneRackFront]) stands somewhere else.
  final bool withFront;

  static const _side = 8.0;
  static const _gap = 3.0;
  static const _lip = 7.0;

  @override
  State<PhoneRack> createState() => _PhoneRackState();
}

class _PhoneRackState extends State<PhoneRack> {
  final _markedKey = GlobalKey();

  String? get _shownId => widget.markedId ?? widget.landedId;

  @override
  void initState() {
    super.initState();
    _showMarked();
  }

  @override
  void didUpdateWidget(PhoneRack old) {
    super.didUpdateWidget(old);
    if (_shownId != (old.markedId ?? old.landedId)) _showMarked();
  }

  void _showMarked() {
    if (_shownId == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _markedKey.currentContext;
      if (!mounted || context == null) return;
      Scrollable.ensureVisible(context, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) => DragTarget<TileDrag>(
    onWillAcceptWithDetails: (details) => !details.data.fromRack,
    onAcceptWithDetails: (details) => widget.onDropped(details.data),
    builder: (context, over, _) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onBare,
      child: CustomPaint(
        key: const Key('rack_tiles'),
        painter: WoodRackPainter(glow: over.isNotEmpty),
        foregroundPainter: widget.target ? const _FramePainter() : null,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Smaller tiles for a rack fuller than a real one gets.
            final want = widget.tiles.length > 21 ? 40.0 : 46.0;
            final room = constraints.maxWidth - 2 * PhoneRack._side;
            final per = math.max(1, (room / (want + PhoneRack._gap)).round());
            final width = room / per - PhoneRack._gap;
            final tile = math.min(width, want + 6);
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 9),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: math.max(60, widget.maxHeight - 9),
                  ),
                  child: SingleChildScrollView(child: _shelves(per, tile)),
                ),
                if (widget.withFront)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: PhoneRackFront(
                      count: widget.tiles.length,
                      onClose: widget.onClose,
                      onSort: widget.onSort,
                      onClear: widget.onClear,
                      add: widget.add,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    ),
  );

  Widget _shelves(int per, double width) {
    final size = TileView.sizeOf(TileLook.upright);
    // Their feet are behind the lip.
    final seen = width * (size.height - TileView.uprightFoot - 1) / size.width;
    final tiles = widget.tiles;
    final rows = math.max(1, (tiles.length / per).ceil());
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: PhoneRack._side),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var row = 0; row < rows; row++) ...[
            SizedBox(
              height: seen,
              child: ClipRect(
                child: OverflowBox(
                  maxHeight: double.infinity,
                  alignment: Alignment.topLeft,
                  child: Row(
                    children: [
                      for (final tile in tiles.skip(row * per).take(per))
                        Padding(
                          key: tile.id == _shownId ? _markedKey : null,
                          padding: const EdgeInsets.only(right: PhoneRack._gap),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => widget.onTile(tile),
                            child: PhoneTile(
                              key: ValueKey('tile-${tile.id}'),
                              tile: tile,
                              width: width,
                              look: TileLook.upright,
                              data: TileDrag(tile),
                              selected:
                                  tile.id == widget.markedId ||
                                  tile.id == widget.heldId,
                              highlighted: tile.id == widget.landedId,
                              uncertain:
                                  widget.isUncertain?.call(tile) ?? false,
                              conflict:
                                  widget.isInConflict?.call(tile) ?? false,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (row < rows - 1)
              const SizedBox(
                height: PhoneRack._lip,
                child: WoodLip(child: SizedBox.expand()),
              ),
          ],
        ],
      ),
    );
  }
}

/// The frame of a marked set, around the open rack.
class _FramePainter extends CustomPainter {
  const _FramePainter();

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRRect(
    RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(1.5),
      const Radius.circular(10),
    ),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = TableColors.hot,
  );

  @override
  bool shouldRepaint(_FramePainter old) => false;
}

/// The open rack's front lip: how many tiles stand there (a tap closes the
/// rack), Sort and Clear, and the + while it is there.
class PhoneRackFront extends StatelessWidget {
  const PhoneRackFront({
    super.key,
    required this.count,
    required this.onClose,
    required this.onSort,
    this.onClear,
    this.add,
    this.height = 44,
  });

  final int count;
  final VoidCallback onClose;
  final VoidCallback onSort;
  final VoidCallback? onClear;
  final PhoneRackAdd? add;
  final double height;

  @override
  Widget build(BuildContext context) {
    const ink = TextStyle(
      color: kRackInk,
      fontWeight: FontWeight.w700,
      fontSize: 14,
    );
    final style = TextButton.styleFrom(
      foregroundColor: kRackInk,
      disabledForegroundColor: kRackInk.withValues(alpha: 0.35),
      minimumSize: const Size(44, 44),
      padding: const EdgeInsets.symmetric(horizontal: 10),
    );
    return WoodLip(
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      key: const ValueKey('rack-close'),
                      onTap: onClose,
                      child: SizedBox(
                        height: height,
                        child: Row(
                          children: [
                            const SizedBox(width: 10),
                            const Icon(Icons.keyboard_arrow_down, color: kRackInk),
                            const SizedBox(width: 4),
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text('Rack  $count', style: ink),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: TextButton.icon(
                        key: const Key('rack_sort'),
                        style: style,
                        onPressed: count < 2 ? null : onSort,
                        icon: const Icon(Icons.sort, size: 20),
                        label: const Text('Sort'),
                      ),
                    ),
                  ),
                  if (onClear != null)
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: TextButton.icon(
                          key: const Key('rack_clear'),
                          style: style,
                          onPressed: count == 0 ? null : onClear,
                          icon: const Icon(Icons.delete_sweep, size: 20),
                          label: const Text('Clear'),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (add case final add?) SizedBox(height: height, child: add),
          ],
        ),
      ),
    );
  }
}

/// New tiles, from the bottom of the screen: a color, then a number. It stays
/// open for the next tile, over the bar whose Add tiles closes it. With
/// [changing] it swaps that tile for the one that is tapped, and has Remove
/// for a tile that is not there at all. With a tile of the table [marked], a
/// large button to remove it stands where the colors were, so that the numbers
/// keep their place.
class PhoneTilePicker extends StatelessWidget {
  const PhoneTilePicker({
    super.key,
    required this.color,
    required this.picked,
    required this.inPlay,
    required this.oneRow,
    required this.sides,
    required this.onColor,
    required this.onPicked,
    required this.onRemove,
    required this.onBare,
    required this.onEndChange,
    this.changing,
    this.marked,
  });

  final String color;
  final Tile? picked;
  final Tile? changing;

  final Tile? marked;

  /// Takes [changing], or [marked], out of the game.
  final VoidCallback onRemove;

  /// Copies of each (color, value) on the table and the rack.
  final Map<(String, int), int> inPlay;

  /// All thirteen numbers side by side, on a phone on its side.
  final bool oneRow;
  final EdgeInsets sides;
  final ValueChanged<String> onColor;
  final void Function(String color, int value) onPicked;

  /// The sheet was tapped beside its tiles and buttons.
  final VoidCallback onBare;

  /// Leaves [changing] as it is. There is no bar under the sheet then, so it
  /// has a button of its own for it.
  final VoidCallback onEndChange;

  static const _colors = ['RED', 'BLUE', 'BLACK', 'YELLOW', 'JOKER'];

  // A Rummikub set has two copies of each tile, and two jokers.
  static const _copies = 2;

  /// A phone on its side has less height for it.
  double get _dotSize => oneRow ? 42 : 46;

  @override
  Widget build(BuildContext context) {
    final changing = this.changing;
    final dots = Row(
      children: [
        for (final color in _colors) Expanded(child: _dot(color)),
      ],
    );
    final marked = changing == null ? this.marked : null;
    final gap = oneRow ? 2.0 : 6.0;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onBare,
      child: Container(
        key: const Key('deck_tray'),
        padding: EdgeInsets.fromLTRB(sides.left + 8, gap, sides.right + 8, gap),
        decoration: const BoxDecoration(
          color: TableColors.cream,
          border: Border(
            top: BorderSide(color: TableColors.fieldBorder),
            bottom: BorderSide(color: TableColors.line),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (changing != null && !oneRow) ...[
              _question(changing),
              SizedBox(height: gap),
            ],
            SizedBox(
              height: _dotSize,
              child: Row(
                children: [
                  if (marked != null)
                    Expanded(child: _removeButton(marked))
                  else if (oneRow && changing != null) ...[
                    SizedBox(width: 270, child: dots),
                    Expanded(child: _question(changing)),
                  ] else
                    Expanded(child: dots),
                ],
              ),
            ),
            SizedBox(height: gap),
            if (oneRow)
              _numbers(1, 13)
            else ...[
              _numbers(1, 7),
              _numbers(8, 13),
            ],
          ],
        ),
      ),
    );
  }

  Widget _removeButton(Tile marked) => FilledButton.icon(
    key: const ValueKey('sheet-remove'),
    style: FilledButton.styleFrom(
      backgroundColor: kConflictTileColor,
      foregroundColor: Colors.white,
      minimumSize: Size.fromHeight(_dotSize),
      shape: PhoneAction.shape,
    ),
    onPressed: onRemove,
    icon: const Icon(Icons.delete_outline),
    label: Text('Remove ${tileName(marked)}', maxLines: 1),
  );

  Widget _question(Tile changing) => SizedBox(
    height: _dotSize,
    child: Row(
      children: [
        Expanded(
          child: Text(
            'Change ${tileName(changing)} to:',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: TableColors.ink,
            ),
          ),
        ),
        IconButton(
          key: const ValueKey('tile-remove'),
          tooltip: 'Remove this tile',
          icon: const Icon(Icons.delete_outline),
          onPressed: onRemove,
        ),
        IconButton(
          key: const Key('deck_close'),
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: onEndChange,
        ),
      ],
    ),
  );

  Widget _dot(String color) {
    final on = color == this.color;
    return Tooltip(
      message: color == 'JOKER'
          ? 'Jokers'
          : '${color[0]}${color.substring(1).toLowerCase()} tiles',
      child: GestureDetector(
        key: Key('deck_color_$color'),
        behavior: HitTestBehavior.opaque,
        onTap: () => onColor(color),
        child: Center(
          child: Container(
            width: _dotSize,
            height: _dotSize,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: TableColors.cream,
              border: Border.all(
                color: on ? TableColors.hot : TableColors.fieldBorder,
                width: on ? 3 : 1,
              ),
            ),
            child: color == 'JOKER'
                ? Icon(Icons.sentiment_satisfied_alt, color: inkForTile(color))
                : CircleAvatar(radius: 12, backgroundColor: inkForTile(color)),
          ),
        ),
      ),
    );
  }

  Widget _numbers(int from, int to) {
    if (color == 'JOKER') {
      // One tile, in a sheet that keeps its height.
      return from > 1
          ? const Opacity(opacity: 0, child: IgnorePointer(child: _Spacer()))
          : Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [_tile(0)],
            );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [for (var value = from; value <= to; value++) _tile(value)],
    );
  }

  Widget _tile(int value) {
    final tile = Tile(id: 'new-$color-$value', color: color, value: value);
    final used = (inPlay[(color, value)] ?? 0) >= _copies;
    final on = picked?.color == color && picked?.value == value;
    // What is dragged out is a tile of its own.
    final data = TileDrag(Tile(color: color, value: value), fromDeck: true);
    return Flexible(
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: GestureDetector(
          key: Key('deck_tile_${color}_$value'),
          behavior: HitTestBehavior.opaque,
          onTap: () => onPicked(color, value),
          child: Opacity(
            opacity: used && !on ? 0.35 : 1,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: oneRow ? 42 : 48),
              child: AspectRatio(
                aspectRatio: 46 / 58,
                child: FittedBox(
                  child: changing != null
                      ? TileView(
                          tile: tile,
                          look: TileLook.flat,
                          selected:
                              changing!.color == color &&
                              changing!.value == value,
                        )
                      : TileDraggable(
                          data: data,
                          look: TileLook.flat,
                          child: TileView(
                            tile: tile,
                            look: TileLook.flat,
                            selected: on,
                          ),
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

/// As high as a row of tiles in the sheet.
class _Spacer extends StatelessWidget {
  const _Spacer();

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      for (var i = 0; i < 7; i++)
        const Flexible(
          child: Padding(
            padding: EdgeInsets.all(2),
            child: SizedBox(
              width: 48,
              child: AspectRatio(aspectRatio: 46 / 58),
            ),
          ),
        ),
    ],
  );
}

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
    this.filled = false,
    this.flex = 1,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool filled;
  final int flex;

  static const height = 48.0;
  static final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
  );

  @override
  Widget build(BuildContext context) {
    final style = ButtonStyle(
      shape: WidgetStatePropertyAll(shape),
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
        child: filled
            ? FilledButton(style: style, onPressed: onPressed, child: child)
            : OutlinedButton(style: style, onPressed: onPressed, child: child),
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

/// The closed rack: one low strip of small tiles, as many as fit, and how
/// many more there are. A tap opens it.
class PhoneRackStrip extends StatelessWidget {
  const PhoneRackStrip({
    super.key,
    required this.tiles,
    required this.onTap,
    required this.onDropped,
    this.target = false,
    this.isUncertain,
  });

  final List<Tile> tiles;
  final bool Function(Tile tile)? isUncertain;
  final VoidCallback onTap;
  final ValueChanged<TileDrag> onDropped;

  /// What is held can be put here.
  final bool target;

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
        foregroundDecoration: target || over.isNotEmpty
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
    final room = constraints.maxWidth - _label - 8;
    var shown = math.min(tiles.length, room ~/ (_tile + _gap));
    if (shown < tiles.length) {
      shown = math.max(0, (room - _more) ~/ (_tile + _gap));
    }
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
        for (final tile in tiles.take(shown))
          Padding(
            padding: const EdgeInsets.only(right: _gap),
            child: SizedBox(
              width: _tile,
              child: FittedBox(
                child: TileView(
                  tile: tile,
                  look: TileLook.flat,
                  uncertain: isUncertain?.call(tile) ?? false,
                ),
              ),
            ),
          ),
        if (shown < tiles.length)
          SizedBox(
            width: _more,
            child: Center(
              child: Text(
                '+${tiles.length - shown}',
                key: const ValueKey('rack-more'),
                style: ink.copyWith(fontSize: 14),
              ),
            ),
          ),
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
    required this.onClose,
    required this.onSort,
    required this.onDropped,
    this.onClear,
    this.markedId,
    this.heldId,
    this.target = false,
    this.isUncertain,
    this.isInConflict,
    this.withFront = true,
  });

  final List<Tile> tiles;

  /// Of the shelves; the front lip comes on top of it.
  final double maxHeight;
  final ValueChanged<Tile> onTile;
  final VoidCallback onClose;
  final VoidCallback onSort;
  final VoidCallback? onClear;
  final ValueChanged<TileDrag> onDropped;

  /// Stands out, and is brought into view.
  final String? markedId;
  final String? heldId;
  final bool target;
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

  @override
  void initState() {
    super.initState();
    _showMarked();
  }

  @override
  void didUpdateWidget(PhoneRack old) {
    super.didUpdateWidget(old);
    if (widget.markedId != old.markedId) _showMarked();
  }

  void _showMarked() {
    if (widget.markedId == null) return;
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
    builder: (context, over, _) => CustomPaint(
      key: const Key('rack_tiles'),
      painter: WoodRackPainter(glow: widget.target || over.isNotEmpty),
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
                  ),
                ),
            ],
          );
        },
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
                          key: tile.id == widget.markedId ? _markedKey : null,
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

/// The open rack's front lip: how many tiles stand there (a tap closes the
/// rack), Sort and Clear.
class PhoneRackFront extends StatelessWidget {
  const PhoneRackFront({
    super.key,
    required this.count,
    required this.onClose,
    required this.onSort,
    this.onClear,
    this.height = 44,
  });

  final int count;
  final VoidCallback onClose;
  final VoidCallback onSort;
  final VoidCallback? onClear;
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
    );
  }
}

/// New tiles, from the bottom of the screen: a color, a number, and then the
/// place on the table, or one of the buttons. It stays open for the next tile.
/// With [changing] it swaps that tile for the one that is tapped; with
/// [onCorrect] it first asks whether that tile is right as it is.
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
    required this.onNewSet,
    required this.onRack,
    required this.onClose,
    this.changing,
    this.onCorrect,
    this.onRemove,
  });

  final String color;
  final Tile? picked;
  final Tile? changing;

  /// Recognition was unsure of [changing]: Yes, and Remove for a tile that is
  /// not there at all.
  final VoidCallback? onCorrect;
  final VoidCallback? onRemove;

  /// Copies of each (color, value) on the table and the rack.
  final Map<(String, int), int> inPlay;

  /// All thirteen numbers side by side, on a phone on its side.
  final bool oneRow;
  final EdgeInsets sides;
  final ValueChanged<String> onColor;
  final void Function(String color, int value) onPicked;
  final VoidCallback? onNewSet;
  final VoidCallback? onRack;
  final VoidCallback onClose;

  static const _colors = ['RED', 'BLUE', 'BLACK', 'YELLOW', 'JOKER'];

  // A Rummikub set has two copies of each tile, and two jokers.
  static const _copies = 2;

  @override
  Widget build(BuildContext context) {
    final dots = Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [for (final color in _colors) _dot(color)],
    );
    return Container(
      key: const Key('deck_tray'),
      padding: EdgeInsets.fromLTRB(sides.left + 8, 6, sides.right + 8, 8),
      decoration: const BoxDecoration(
        color: TableColors.cream,
        border: Border(top: BorderSide(color: TableColors.fieldBorder)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: oneRow
            ? [
                Row(
                  children: [
                    SizedBox(width: 270, child: dots),
                    const SizedBox(width: 12),
                    Expanded(child: _where()),
                  ],
                ),
                const SizedBox(height: 6),
                _numbers(1, 13),
              ]
            : [
                _where(),
                const SizedBox(height: 6),
                dots,
                const SizedBox(height: 6),
                _numbers(1, 7),
                _numbers(8, 13),
              ],
      ),
    );
  }

  Widget _where() {
    final picked = this.picked;
    final changing = this.changing;
    final text = changing != null
        ? onCorrect != null
              ? askAboutTile(changing)
              : 'Change ${tileName(changing)} to:'
        : picked == null
        ? 'Pick a tile to add'
        : '${tileName(picked)}: tap a set, or';
    Widget button(Key key, String label, VoidCallback? onPressed) => Padding(
      padding: const EdgeInsets.only(left: 6),
      child: OutlinedButton(
        key: key,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: PhoneAction.shape,
        ),
        onPressed: onPressed,
        child: Text(label, maxLines: 1),
      ),
    );
    return SizedBox(
      height: 46,
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: TableColors.ink,
              ),
            ),
          ),
          if (changing == null && picked != null) ...[
            button(const ValueKey('phone-new-set'), 'New set', onNewSet),
            button(const ValueKey('phone-to-rack'), 'Rack', onRack),
          ],
          if (onCorrect != null) ...[
            FilledButton.icon(
              key: const ValueKey('tile-correct'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(44, 44),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: PhoneAction.shape,
              ),
              onPressed: onCorrect,
              icon: const Icon(Icons.check, size: 20),
              label: const Text('Yes', maxLines: 1),
            ),
            IconButton(
              key: const ValueKey('tile-remove'),
              tooltip: 'Remove this tile',
              icon: const Icon(Icons.delete_outline),
              onPressed: onRemove,
            ),
          ],
          IconButton(
            key: const Key('deck_close'),
            tooltip: 'Close',
            icon: const Icon(Icons.close),
            onPressed: onClose,
          ),
        ],
      ),
    );
  }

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
        child: Container(
          width: 46,
          height: 46,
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
              constraints: const BoxConstraints(maxWidth: 48),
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

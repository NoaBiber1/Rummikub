import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import 'rummikub_tiles.dart';
import 'tabletop.dart';

/// What a tile with a `!` has to say for itself.
const _tooMany = 'Too many of this tile';

/// Asks beside [anchor]'s tile whether recognition read it right: true for
/// Yes, false for No, null when tapped away. With [tooMany] it also says that
/// there are too many of it.
Future<bool?> askAboutTile(
  BuildContext anchor,
  Tile tile, {
  bool tooMany = false,
}) {
  final near = _rectOf(anchor);
  return showGeneralDialog<bool>(
    context: anchor,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: const Color(0x1F3B2A14),
    transitionDuration: const Duration(milliseconds: 120),
    pageBuilder: (context, _, __) => Theme(
      data: tableTheme,
      child: CustomSingleChildLayout(
        delegate: BesideTile(near, MediaQuery.paddingOf(context)),
        child: _Question(tile: tile, tooMany: tooMany),
      ),
    ),
  );
}

OverlayEntry? _note;
Completer<void>? _noteGone;

/// Says beside [anchor]'s tile that there are too many of it. The note is in
/// nobody's way: it takes no taps, and the next one anywhere (or a scroll)
/// takes it away. Completes once it is gone.
Future<void> showTooManyNote(BuildContext anchor) {
  hideTileNote();
  final near = _rectOf(anchor);
  final padding = MediaQuery.paddingOf(anchor);
  final note = OverlayEntry(
    builder: (_) => Positioned.fill(
      child: IgnorePointer(
        child: CustomSingleChildLayout(
          delegate: BesideTile(near, padding, above: true),
          child: Theme(
            data: tableTheme,
            child: const Material(
              type: MaterialType.transparency,
              child: _Note(_tooMany),
            ),
          ),
        ),
      ),
    ),
  );
  Overlay.of(anchor, rootOverlay: true).insert(note);
  GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  _note = note;
  return (_noteGone = Completer<void>()).future;
}

void _onPointer(PointerEvent event) {
  if (event is PointerDownEvent ||
      event is PointerSignalEvent ||
      event is PointerPanZoomStartEvent) {
    hideTileNote();
  }
}

/// Takes away the note of [showTooManyNote], if there is one.
void hideTileNote() {
  final note = _note;
  if (note == null) return;
  _note = null;
  GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
  note
    ..remove()
    ..dispose();
  _noteGone?.complete();
  _noteGone = null;
}

/// Where the tile with [id] is drawn under [root]; null when it is not.
BuildContext? findTile(BuildContext root, String id) {
  final key = ValueKey('tile-$id');
  Element? found;
  void visit(Element element) {
    if (found != null) return;
    if (element.widget.key == key) {
      found = element;
    } else {
      element.visitChildren(visit);
    }
  }

  root.visitChildElements(visit);
  return found;
}

Rect _rectOf(BuildContext anchor) {
  final overlay = Navigator.of(anchor, rootNavigator: true)
      .overlay!
      .context
      .findRenderObject()!;
  final box = anchor.findRenderObject()! as RenderBox;
  return MatrixUtils.transformRect(
    box.getTransformTo(overlay),
    Offset.zero & box.size,
  );
}

/// Below the tile at [near], or above it when there is no room (the other way
/// round with [above]), inside the screen.
class BesideTile extends SingleChildLayoutDelegate {
  const BesideTile(this.near, this.padding, {this.above = false});

  final Rect near;
  final EdgeInsets padding;
  final bool above;

  static const _margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen().deflate(padding + const EdgeInsets.all(_margin));

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final minY = padding.top + _margin;
    final maxY = size.height - padding.bottom - _margin - childSize.height;
    final under = near.bottom + _margin;
    final over = near.top - _margin - childSize.height;
    final fitsUnder = under <= maxY;
    final fitsOver = over >= minY;
    final y = fitsOver && (above || !fitsUnder)
        ? over
        : fitsUnder
            ? under
            : maxY;
    final maxX = size.width - _margin - childSize.width;
    final x = near.center.dx - childSize.width / 2;
    return Offset(math.max(_margin, math.min(x, maxX)), y);
  }

  @override
  bool shouldRelayout(BesideTile old) =>
      old.near != near || old.padding != padding || old.above != above;
}

class _Question extends StatelessWidget {
  const _Question({required this.tile, required this.tooMany});

  final Tile tile;
  final bool tooMany;

  @override
  Widget build(BuildContext context) {
    const size = Size(88, 44);
    return Container(
      key: const Key('tile_question'),
      decoration: tableSheet(),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                tileQuestion(tile),
                style: const TextStyle(
                  color: TableColors.ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (tooMany) ...[
                const SizedBox(height: 2),
                const Text(
                  _tooMany,
                  style: TextStyle(color: kConflictTileColor, fontSize: 13),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton(
                    key: const Key('tile_no'),
                    style: OutlinedButton.styleFrom(fixedSize: size),
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('No'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    key: const Key('tile_yes'),
                    style: FilledButton.styleFrom(fixedSize: size),
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Yes'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Container(
          key: const Key('tile_note'),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: TableColors.cream,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: kConflictTileColor, width: 1.5),
            boxShadow: const [
              BoxShadow(
                color: Color(0x402B1D0B),
                blurRadius: 8,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: Text(
            text,
            style: const TextStyle(
              color: TableColors.ink,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
}

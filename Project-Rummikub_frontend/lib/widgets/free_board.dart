import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Space kept between sets that are laid out (or pushed aside) automatically.
const kBoardGap = 16.0;

/// Sets may touch this closely where the player put them down.
const _kTouchGap = 4.0;

/// Where each set lies on the table, given its [sizes] and the spot it was
/// put down at ([wanted], top-left in board coordinates; null for a set the
/// player never placed). The result is in the same order as [sizes].
///
/// Placed sets come first, in order: each lies where it was put, unless that
/// would overlap a set already lying there, and then it is pushed to the
/// nearest free spot, the way a set is nudged aside on a real table. The rest
/// fill the free spots in reading order, [gap] apart. When no set was placed,
/// each row is centered, like a freshly laid-out table.
List<Rect> placeSets({
  required List<Size> sizes,
  required List<Offset?> wanted,
  required double width,
  double gap = kBoardGap,
}) {
  assert(sizes.length == wanted.length);
  final placed = List<Rect?>.filled(sizes.length, null);
  final taken = <Rect>[];

  bool free(Rect rect, double spacing) {
    if (rect.left < -0.5 || rect.top < -0.5) return false;
    if (rect.right > width + 0.5 && rect.left > 0.5) return false;
    for (final other in taken) {
      if (rect.left < other.right + spacing &&
          other.left < rect.right + spacing &&
          rect.top < other.bottom + spacing &&
          other.top < rect.bottom + spacing) {
        return false;
      }
    }
    return true;
  }

  double clampX(double x, Size size) =>
      x.clamp(0.0, math.max(0.0, width - size.width));

  /// Spots next to the sets already lying there, plus [near] itself.
  Iterable<Offset> candidates(Size size, Offset? near) sync* {
    final xs = <double>{
      0,
      if (near != null) near.dx,
      for (final r in taken) ...[r.right + gap, r.left - gap - size.width],
    };
    final ys = <double>{
      0,
      if (near != null) near.dy,
      for (final r in taken) ...[r.bottom + gap, r.top - gap - size.height],
    };
    for (final y in ys) {
      if (y < 0) continue;
      for (final x in xs) {
        if (x < 0) continue;
        yield Offset(clampX(x, size), y);
      }
    }
  }

  final order = [
    for (var i = 0; i < sizes.length; i++)
      if (wanted[i] != null) i,
    for (var i = 0; i < sizes.length; i++)
      if (wanted[i] == null) i,
  ];
  for (final i in order) {
    final size = sizes[i];
    final want = wanted[i];
    Rect? spot;
    if (want != null) {
      final at = Offset(clampX(want.dx, size), math.max(0, want.dy));
      if (free(at & size, _kTouchGap)) {
        spot = at & size;
      } else {
        double distance(Offset o) => (o - at).distanceSquared;
        for (final o in candidates(size, at)) {
          if (!free(o & size, gap)) continue;
          if (spot == null || distance(o) < distance(spot.topLeft)) {
            spot = o & size;
          }
        }
      }
    } else {
      for (final o in candidates(size, null)) {
        if (!free(o & size, gap)) continue;
        if (spot == null ||
            o.dy < spot.top ||
            (o.dy == spot.top && o.dx < spot.left)) {
          spot = o & size;
        }
      }
    }
    // Below everything there is always room.
    spot ??= Offset(
          0,
          taken.fold(0.0, (bottom, r) => math.max(bottom, r.bottom + gap)),
        ) &
        size;
    placed[i] = spot;
    taken.add(spot);
  }

  final rects = [for (final rect in placed) rect!];
  if (wanted.every((at) => at == null)) return _centerRows(rects, width);
  return rects;
}

/// Shifts each row of an automatic layout to the middle of [width].
List<Rect> _centerRows(List<Rect> rects, double width) {
  final rowRight = <double, double>{};
  for (final rect in rects) {
    rowRight[rect.top] = math.max(rowRight[rect.top] ?? 0, rect.right);
  }
  return [
    for (final rect in rects)
      rect.shift(Offset(math.max(0, (width - rowRight[rect.top]!) / 2), 0)),
  ];
}

/// A set on the [FreeBoard], under its id, where it was put down ([at]).
class BoardSpot extends ParentDataWidget<FreeBoardParentData> {
  const BoardSpot({
    super.key,
    required this.id,
    required this.at,
    required super.child,
  });

  final String id;

  /// Top-left in board coordinates; null to let the board find a spot.
  final Offset? at;

  @override
  void applyParentData(RenderObject renderObject) {
    final data = renderObject.parentData! as FreeBoardParentData;
    if (data.id == id && data.at == at) return;
    data
      ..id = id
      ..at = at;
    renderObject.parent?.markNeedsLayout();
  }

  @override
  Type get debugTypicalAncestorWidgetClass => FreeBoard;
}

class FreeBoardParentData extends ContainerBoxParentData<RenderBox> {
  String? id;
  Offset? at;
}

/// The table top: sets lie wherever they were put down (see [placeSets]),
/// each child wrapped in a [BoardSpot]. It is as wide as it is allowed and
/// at least [minHeight] tall, so the whole table takes drops.
class FreeBoard extends MultiChildRenderObjectWidget {
  const FreeBoard({
    super.key,
    this.minHeight = 0,
    super.children,
  });

  final double minHeight;

  @override
  RenderFreeBoard createRenderObject(BuildContext context) =>
      RenderFreeBoard(minHeight: minHeight);

  @override
  void updateRenderObject(BuildContext context, RenderFreeBoard renderObject) {
    renderObject.minHeight = minHeight;
  }
}

class RenderFreeBoard extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, FreeBoardParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, FreeBoardParentData> {
  RenderFreeBoard({double minHeight = 0}) : _minHeight = minHeight;

  double get minHeight => _minHeight;
  double _minHeight;
  set minHeight(double value) {
    if (value == _minHeight) return;
    _minHeight = value;
    markNeedsLayout();
  }

  /// Where each set lies now, by set id, in board coordinates.
  Map<String, Offset> get spots => {
        for (var child = firstChild; child != null; child = childAfter(child))
          if ((child.parentData! as FreeBoardParentData).id case final id?)
            id: (child.parentData! as FreeBoardParentData).offset,
      };

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! FreeBoardParentData) {
      child.parentData = FreeBoardParentData();
    }
  }

  Size _layout(
    BoxConstraints constraints,
    Size Function(RenderBox child, BoxConstraints constraints) layoutChild, {
    bool position = false,
  }) {
    final width = constraints.maxWidth;
    final children = <RenderBox>[];
    final sizes = <Size>[];
    final wanted = <Offset?>[];
    for (var child = firstChild; child != null; child = childAfter(child)) {
      children.add(child);
      sizes.add(layoutChild(child, BoxConstraints(maxWidth: width)));
      wanted.add((child.parentData! as FreeBoardParentData).at);
    }
    final rects = placeSets(sizes: sizes, wanted: wanted, width: width);
    var bottom = 0.0;
    for (var i = 0; i < children.length; i++) {
      if (position) {
        (children[i].parentData! as FreeBoardParentData).offset =
            rects[i].topLeft;
      }
      bottom = math.max(bottom, rects[i].bottom + 8);
    }
    return constraints.constrain(Size(width, math.max(minHeight, bottom)));
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    if (!constraints.hasBoundedWidth) return constraints.smallest;
    return _layout(
      constraints,
      (child, inner) => child.getDryLayout(inner),
    );
  }

  @override
  void performLayout() {
    assert(constraints.hasBoundedWidth, 'FreeBoard needs a bounded width');
    size = _layout(
      constraints,
      (child, inner) {
        child.layout(inner, parentUsesSize: true);
        return child.size;
      },
      position: true,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}

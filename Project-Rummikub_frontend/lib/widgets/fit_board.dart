import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'free_board.dart';
import 'table_set.dart';

/// Sets of three that must fit on the table at once: a whole Rummikub set (106
/// tiles) laid out in the smallest sets there are, and a little to spare.
const _fullTable = 36;

/// The size to draw a table of [view] at: the largest (in steps of 5%, down to
/// [least]) at which a full one still fits. It depends on the window alone,
/// not on what lies on the table, so it never changes while editing.
double tableScale(Size view, {double least = 0.55}) {
  final set = TableSet.sizeFor(3) + const Offset(kBoardGap, kBoardGap);
  for (var step = 20; step > 0; step--) {
    final scale = step / 20;
    if (scale <= least) break;
    final rows = (view.height / scale + kBoardGap) ~/ set.height;
    // Rows hold sets of any length, so what counts is their length together.
    final length = rows * (view.width / scale + kBoardGap);
    if (length >= _fullTable * set.width) return scale;
  }
  return least;
}

/// Shrinks a wrapping board (a [Wrap] of sets) until it fits in [maxHeight],
/// so the sets above the rack stay in view instead of running under its edge.
///
/// The child is laid out across the full width divided by the scale, so a
/// smaller scale also fits more sets per row. It never goes below [minScale];
/// a board still too tall at that size is reported at its real height and the
/// surrounding scroll view takes over. Taps and drops follow the scale.
///
/// With a [fixedScale] it keeps that size whatever lies on it, so tiles never
/// grow or shrink while the table is edited (see [tableScale]).
class FitBoard extends SingleChildRenderObjectWidget {
  const FitBoard({
    super.key,
    required this.maxHeight,
    this.minScale = 0.6,
    this.fixedScale,
    super.child,
  });

  final double maxHeight;
  final double minScale;
  final double? fixedScale;

  @override
  RenderFitBoard createRenderObject(BuildContext context) => RenderFitBoard(
        maxHeight: maxHeight,
        minScale: minScale,
        fixedScale: fixedScale,
      );

  @override
  void updateRenderObject(BuildContext context, RenderFitBoard renderObject) {
    renderObject
      ..maxHeight = maxHeight
      ..minScale = minScale
      ..fixedScale = fixedScale;
  }
}

class RenderFitBoard extends RenderProxyBox {
  RenderFitBoard({
    required double maxHeight,
    required double minScale,
    double? fixedScale,
  })  : _maxHeight = maxHeight,
        _minScale = minScale,
        _fixedScale = fixedScale;

  static const _step = 0.05;

  double get maxHeight => _maxHeight;
  double _maxHeight;
  set maxHeight(double value) {
    if (value == _maxHeight) return;
    _maxHeight = value;
    markNeedsLayout();
  }

  double get minScale => _minScale;
  double _minScale;
  set minScale(double value) {
    if (value == _minScale) return;
    _minScale = value;
    markNeedsLayout();
  }

  double? get fixedScale => _fixedScale;
  double? _fixedScale;
  set fixedScale(double? value) {
    if (value == _fixedScale) return;
    _fixedScale = value;
    markNeedsLayout();
  }

  /// The scale the last layout settled on.
  double get scale => _scale;
  double _scale = 1;

  Matrix4 get _transform => Matrix4.diagonal3Values(_scale, _scale, 1);

  /// The largest scale (in [_step]s from 1) at which [layoutAt] fits, or
  /// [fixedScale].
  (double, Size) _fit(
      BoxConstraints constraints, Size Function(BoxConstraints) layoutAt) {
    final width = constraints.maxWidth;
    final fixed = fixedScale;
    var scale = fixed ?? 1.0;
    while (true) {
      final inner = width / scale;
      final childSize = layoutAt(BoxConstraints.tightFor(width: inner));
      final fits = !maxHeight.isFinite || childSize.height * scale <= maxHeight;
      if (fits || fixed != null || scale <= minScale) {
        return (
          scale,
          constraints.constrain(Size(width, childSize.height * scale)),
        );
      }
      scale = math.max(minScale, scale - _step);
    }
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final child = this.child;
    if (child == null || !constraints.hasBoundedWidth) {
      return super.computeDryLayout(constraints);
    }
    return _fit(constraints, child.getDryLayout).$2;
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null || !constraints.hasBoundedWidth) {
      _scale = 1;
      super.performLayout();
      return;
    }
    final (scale, fitted) = _fit(constraints, (inner) {
      child.layout(inner, parentUsesSize: true);
      return child.size;
    });
    _scale = scale;
    size = fitted;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    if (_scale == 1) {
      layer = null;
      context.paintChild(child, offset);
      return;
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      _transform,
      (context, offset) => context.paintChild(child, offset),
      oldLayer: layer is TransformLayer ? layer! as TransformLayer : null,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    return result.addWithPaintTransform(
      transform: _transform,
      position: position,
      hitTest: (result, position) => child.hitTest(result, position: position),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.multiply(_transform);
  }
}

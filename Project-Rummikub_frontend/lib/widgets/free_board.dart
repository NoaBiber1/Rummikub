import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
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
///
/// With a [height] the table ends there: sets are kept above it, and when the
/// free spots left between them are too small for one more, all are laid out
/// afresh, close together in the order they lie. Only a table too full even
/// for that runs past its end. A table nobody arranged yet is spread out over
/// all of it (see [_spread]), and sets laid out this way lie a little
/// unevenly, as on a real table (see [_loosen]).
List<Rect> placeSets({
  required List<Size> sizes,
  required List<Offset?> wanted,
  required double width,
  double? height,
  double gap = kBoardGap,
}) {
  assert(sizes.length == wanted.length);
  List<Rect>? place(List<Offset?> wanted, double? height, [List<int>? order]) =>
      _place(sizes, wanted, width, height, gap, order);

  if (height == null) return place(wanted, null)!;
  final none = List<Offset?>.filled(sizes.length, null);
  if (wanted.every((at) => at == null)) {
    final fresh = _spread(sizes, width, height, gap) ?? place(none, height);
    if (fresh != null) return _loosen(fresh, width, height);
  }
  final within = place(wanted, height);
  if (within != null) return within;
  final loose = place(wanted, null)!;
  // Row by row as they lie; else the widest first, which wastes the least.
  final reading = [for (var i = 0; i < sizes.length; i++) i]..sort((a, b) {
      final (ra, rb) = (loose[a], loose[b]);
      if ((ra.top - rb.top).abs() < sizes[a].height / 2) {
        return ra.left.compareTo(rb.left);
      }
      return ra.top.compareTo(rb.top);
    });
  final widest = [...reading]
    ..sort((a, b) => sizes[b].width.compareTo(sizes[a].width));
  final afresh =
      place(none, height, reading) ?? place(none, height, widest);
  return afresh == null ? loose : _loosen(afresh, width, height);
}

/// How much of the table's width a row takes before another row is started,
/// while there is height for one.
const _kRowFill = 0.62;

/// Sets of [sizes] in rows of about the same length, in reading order, spread
/// over the whole table: neither bunched at its top nor with a short row left
/// at the end. Null if they do not fit in rows above [height].
List<Rect>? _spread(
  List<Size> sizes,
  double width,
  double height,
  double gap,
) {
  List<Rect>? best;
  for (var count = 1; count <= sizes.length; count++) {
    final rows = _evenRows(sizes, count, gap);
    final lengths = [
      for (final row in rows)
        row.fold(-gap, (sum, i) => sum + sizes[i].width + gap),
    ];
    final heights = [
      for (final row in rows)
        row.fold(0.0, (tallest, i) => math.max(tallest, sizes[i].height)),
    ];
    final spare = height -
        heights.fold(0.0, (sum, h) => sum + h) -
        gap * (rows.length - 1);
    if (spare < 0) break;
    final longest = lengths.reduce(math.max);
    if (longest > width) continue;

    final rects = List<Rect>.filled(sizes.length, Rect.zero);
    // Rows apart first; what is left goes around them, more of it below, on
    // the side of the rack.
    final apart = math.min(56.0, spare / (rows.length + 1));
    var y = (spare - apart * (rows.length - 1)) * 0.4;
    for (final (r, row) in rows.indexed) {
      final wide = math.min(48.0, (width - lengths[r]) / (row.length + 1));
      var x = (width - lengths[r] - wide * (row.length - 1)) / 2;
      for (final i in row) {
        rects[i] = Offset(x, y) & sizes[i];
        x += sizes[i].width + gap + wide;
      }
      y += heights[r] + gap + apart;
    }
    best = rects;
    if (longest <= width * _kRowFill) break;
  }
  return best;
}

/// [sizes] cut, in order, into [count] rows whose longest is as short as it
/// can be. Indexes into [sizes], row by row.
List<List<int>> _evenRows(List<Size> sizes, int count, double gap) {
  final n = sizes.length;
  double length(int from, int to) {
    var sum = -gap;
    for (var i = from; i < to; i++) {
      sum += sizes[i].width + gap;
    }
    return sum;
  }

  // longest[r][to]: the first `to` sets in r rows; cut[r][to]: where the last
  // of those rows starts.
  final longest = [
    for (var r = 0; r <= count; r++)
      List<double>.filled(n + 1, double.infinity),
  ];
  final cut = [for (var r = 0; r <= count; r++) List<int>.filled(n + 1, 0)];
  longest[0][0] = 0;
  for (var r = 1; r <= count; r++) {
    for (var to = r; to <= n; to++) {
      for (var from = r - 1; from < to; from++) {
        final here = math.max(longest[r - 1][from], length(from, to));
        if (here < longest[r][to] - 0.01) {
          longest[r][to] = here;
          cut[r][to] = from;
        }
      }
    }
  }
  final rows = <List<int>>[];
  for (var r = count, to = n; r > 0; r--) {
    final from = cut[r][to];
    rows.insert(0, [for (var i = from; i < to; i++) i]);
    to = from;
  }
  return rows;
}

/// An automatic layout as a hand would lay it: no two sets quite in line. Two
/// neighbors move toward each other by less than the gap between them, so
/// none come to touch.
List<Rect> _loosen(List<Rect> rects, double width, double height) {
  if (rects.isEmpty) return rects;
  final bottom = rects.map((rect) => rect.bottom).reduce(math.max);
  final off = height - bottom > 10 ? 5 : 2;
  double wobble(int i, int by) => ((i * by) % 11 - 5) / 5 * off;
  return [
    for (final (i, rect) in rects.indexed)
      Offset(
            (rect.left + wobble(i, 37))
                .clamp(0.0, math.max(0.0, width - rect.width)),
            (rect.top + wobble(i, 53))
                .clamp(0.0, math.max(0.0, height - rect.height)),
          ) &
          rect.size,
  ];
}

/// [placeSets] once, taking the sets nobody placed in [order] (as given when
/// null); null if one does not fit above [height].
List<Rect>? _place(
  List<Size> sizes,
  List<Offset?> wanted,
  double width,
  double? height,
  double gap,
  List<int>? order,
) {
  final placed = List<Rect?>.filled(sizes.length, null);
  final taken = <Rect>[];

  bool free(Rect rect, double spacing) {
    if (rect.left < -0.5 || rect.top < -0.5) return false;
    if (rect.right > width + 0.5 && rect.left > 0.5) return false;
    if (height != null && rect.bottom > height + 0.5) return false;
    for (final other in taken) {
      if (_crowds(rect, other, spacing)) return false;
    }
    return true;
  }

  double clampX(double x, Size size) =>
      x.clamp(0.0, math.max(0.0, width - size.width));
  double clampY(double y, Size size) => height == null
      ? math.max(0.0, y)
      : y.clamp(0.0, math.max(0.0, height - size.height));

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

  final all = order ?? [for (var i = 0; i < sizes.length; i++) i];
  final placedFirst = [
    for (final i in all)
      if (wanted[i] != null) i,
    for (final i in all)
      if (wanted[i] == null) i,
  ];
  for (final i in placedFirst) {
    final size = sizes[i];
    final want = wanted[i];
    Rect? spot;
    if (want != null) {
      final at = Offset(clampX(want.dx, size), clampY(want.dy, size));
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
    if (spot == null && height != null) return null;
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

/// A set just cut into [pieceIds], left to right (the first keeps the set's
/// id, [originId]), waiting for the board to lay the pieces out where the
/// set lay (see [arrangeSplit]).
class SplitLayout {
  SplitLayout(this.originId, this.pieceIds);

  final String originId;
  final List<String> pieceIds;
}

/// Where every set lies after [split], changing the table as little as it
/// can. [before] is where each set lay before the cut (the cut set's rect
/// included), [sizes] the size of each set now, by id.
///
/// The set's row is the sets beside it (those overlapping it from top to
/// bottom). The pieces lie side by side in that row, left to right, starting
/// where the set started. The sets right of it move right only as far as
/// needed to make room, and if the row then runs past [width], the row moves
/// left only as far as needed; so every set stays on its side of the pieces,
/// in its order, and sets already further apart keep their places. When the
/// pieces do not all fit in the row, the last ones go to a new row right
/// under the first piece; the sets below move down only if they are in the
/// way, all together, so their own arrangement stays. Returns null when no
/// tidy arrangement exists: then the board places the pieces by itself.
Map<String, Offset>? arrangeSplit({
  required SplitLayout split,
  required Map<String, Rect> before,
  required Map<String, Size> sizes,
  required double width,
  double gap = kBoardGap,
}) {
  final origin = before[split.originId];
  final pieces = split.pieceIds;
  if (origin == null || pieces.any((id) => !sizes.containsKey(id))) {
    return null;
  }
  // Every other set, as it lies (with its size now, which a cut elsewhere
  // does not change).
  final others = <String, Rect>{};
  for (final MapEntry(key: id, value: size) in sizes.entries) {
    if (pieces.contains(id)) continue;
    final was = before[id];
    if (was == null) return null;
    others[id] = was.topLeft & size;
  }
  bool inRow(Rect r) => r.top < origin.bottom && r.bottom > origin.top;
  final row = [
    for (final MapEntry(key: id, value: rect) in others.entries)
      if (inRow(rect)) id,
  ]..sort((a, b) => others[a]!.left.compareTo(others[b]!.left));
  final leftOf = [
    for (final id in row)
      if (others[id]!.center.dx < origin.center.dx) id,
  ];
  final rightOf = [
    for (final id in row)
      if (others[id]!.center.dx >= origin.center.dx) id,
  ];

  for (var kept = pieces.length; kept >= 1; kept--) {
    final spots = _arrangeRow(
      origin: origin,
      inRow: pieces.sublist(0, kept),
      below: pieces.sublist(kept),
      leftOf: leftOf,
      rightOf: rightOf,
      others: others,
      sizes: sizes,
      width: width,
      gap: gap,
    );
    if (spots != null) return spots;
  }
  return null;
}

/// [arrangeSplit] with the pieces [inRow] in the set's row and the rest
/// [below] it; null if that does not fit.
Map<String, Offset>? _arrangeRow({
  required Rect origin,
  required List<String> inRow,
  required List<String> below,
  required List<String> leftOf,
  required List<String> rightOf,
  required Map<String, Rect> others,
  required Map<String, Size> sizes,
  required double width,
  required double gap,
}) {
  final line = [...leftOf, ...inRow, ...rightOf];
  final pieceSet = {...inRow, ...below};
  bool isPiece(String id) => pieceSet.contains(id);
  double widthOf(String id) => sizes[id]!.width;

  // Where each wants to be: the others where they lie, the pieces side by
  // side from where the set started.
  final want = <double>[];
  var next = origin.left;
  for (final id in line) {
    if (isPiece(id)) {
      want.add(next);
      next += widthOf(id) + gap;
    } else {
      want.add(others[id]!.left);
    }
  }
  // The space after each: what it was between two others or next to the
  // set, if that was less than a gap.
  Rect was(String id) => isPiece(id) ? origin : others[id]!;
  final space = [
    for (var i = 0; i + 1 < line.length; i++)
      isPiece(line[i]) && isPiece(line[i + 1])
          ? gap
          : math.min(
              gap, math.max(0.0, was(line[i + 1]).left - was(line[i]).right)),
  ];

  // Pushed right only as needed, then back left only as needed.
  final xs = [...want];
  for (var i = 1; i < line.length; i++) {
    xs[i] = math.max(xs[i], xs[i - 1] + widthOf(line[i - 1]) + space[i - 1]);
  }
  for (var i = line.length - 1; i >= 0; i--) {
    final limit = i == line.length - 1
        ? width - widthOf(line[i])
        : xs[i + 1] - space[i] - widthOf(line[i]);
    xs[i] = math.min(xs[i], limit);
  }
  if (xs.isNotEmpty && xs.first < -0.5) return null;

  final rects = <String, Rect>{...others};
  for (var i = 0; i < line.length; i++) {
    final id = line[i];
    final top = isPiece(id) ? origin.top : others[id]!.top;
    rects[id] = Offset(xs[i], top) & sizes[id]!;
  }

  if (below.isNotEmpty) {
    final rowBottom =
        [for (final id in line) rects[id]!.bottom].reduce(math.max);
    final belowWidth = below.fold(0.0, (sum, id) => sum + widthOf(id)) +
        gap * (below.length - 1);
    if (belowWidth > width) return null;
    var x = rects[inRow.first]!.left.clamp(0.0, width - belowWidth);
    for (final id in below) {
      rects[id] = Offset(x, rowBottom + gap) & sizes[id]!;
      x += widthOf(id) + gap;
    }
  }

  // The sets under the row move down together, only if a piece (or a set it
  // pushed) is now in the way of one.
  final under = [
    for (final MapEntry(key: id, value: rect) in others.entries)
      if (!line.contains(id) && rect.top > origin.top) id,
  ];
  final moved = [...line, ...below];
  var down = 0.0;
  for (final id in under) {
    for (final m in moved) {
      if (_crowds(rects[m]!, rects[id]!, _kTouchGap)) {
        down = math.max(down, rects[m]!.bottom + gap - rects[id]!.top);
      }
    }
  }
  for (final id in under) {
    rects[id] = rects[id]!.shift(Offset(0, down));
  }

  // Only what the board would take as it is.
  final all = rects.values.toList();
  for (var i = 0; i < all.length; i++) {
    final rect = all[i];
    if (rect.left < -0.5 || rect.top < -0.5) return null;
    if (rect.right > width + 0.5 && rect.left > 0.5) return null;
    for (var j = i + 1; j < all.length; j++) {
      if (_crowds(rect, all[j], _kTouchGap)) return null;
    }
  }
  return {
    for (final MapEntry(key: id, value: rect) in rects.entries)
      id: rect.topLeft,
  };
}

/// Whether [a] and [b] come closer than [spacing].
bool _crowds(Rect a, Rect b, double spacing) =>
    a.left < b.right + spacing &&
    b.left < a.right + spacing &&
    a.top < b.bottom + spacing &&
    b.top < a.bottom + spacing;

/// Shifts each row of an automatic layout to the middle of [width].
///
/// A row is every set whose height overlaps another's in it, not only the
/// sets with the same top: a short set can sit under another, beside a tall
/// one. The whole row moves by one amount, so sets beside each other never
/// slide onto each other.
List<Rect> _centerRows(List<Rect> rects, double width) {
  final order = [for (var i = 0; i < rects.length; i++) i]
    ..sort((a, b) => rects[a].top.compareTo(rects[b].top));
  final shifted = [...rects];
  var start = 0;
  while (start < order.length) {
    var bottom = rects[order[start]].bottom;
    var end = start + 1;
    while (end < order.length && rects[order[end]].top < bottom) {
      bottom = math.max(bottom, rects[order[end]].bottom);
      end++;
    }
    final row = order.sublist(start, end);
    final right = row.fold(0.0, (r, i) => math.max(r, rects[i].right));
    final dx = math.max(0.0, (width - right) / 2);
    for (final i in row) {
      shifted[i] = rects[i].shift(Offset(dx, 0));
    }
    start = end;
  }
  return shifted;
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
/// at least [minHeight] tall, so the whole table takes drops. A [bounded] one
/// keeps to that height while its sets fit (see [placeSets]), so dragging and
/// adding sets does not stretch the table.
///
/// A [split] waiting to be laid out is laid out with the sets' real sizes,
/// where the cut set lay (see [arrangeSplit]); once it is on screen, where
/// every set lies goes to [onSplitPlaced], to be kept.
class FreeBoard extends MultiChildRenderObjectWidget {
  const FreeBoard({
    super.key,
    this.minHeight = 0,
    this.bounded = false,
    this.split,
    this.onSplitPlaced,
    super.children,
  });

  final double minHeight;
  final bool bounded;
  final SplitLayout? split;
  final void Function(SplitLayout split, Map<String, Offset> spots)?
      onSplitPlaced;

  @override
  RenderFreeBoard createRenderObject(BuildContext context) =>
      RenderFreeBoard(minHeight: minHeight, bounded: bounded)
        ..split = split
        ..onSplitPlaced = onSplitPlaced;

  @override
  void updateRenderObject(BuildContext context, RenderFreeBoard renderObject) {
    renderObject
      ..minHeight = minHeight
      ..bounded = bounded
      // Before the children change: the cut set is still as it lay.
      ..split = split
      ..onSplitPlaced = onSplitPlaced;
  }
}

class RenderFreeBoard extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, FreeBoardParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, FreeBoardParentData> {
  RenderFreeBoard({double minHeight = 0, bool bounded = false})
      : _minHeight = minHeight,
        _bounded = bounded;

  double get minHeight => _minHeight;
  double _minHeight;
  set minHeight(double value) {
    if (value == _minHeight) return;
    _minHeight = value;
    markNeedsLayout();
  }

  bool get bounded => _bounded;
  bool _bounded;
  set bounded(bool value) {
    if (value == _bounded) return;
    _bounded = value;
    markNeedsLayout();
  }

  /// The split being laid out, and where every set lay before it.
  SplitLayout? get split => _split;
  SplitLayout? _split;
  Map<String, Rect> _before = const {};
  set split(SplitLayout? value) {
    if (identical(value, _split)) return;
    _split = value;
    _before = value == null ? const {} : Map.of(_rects);
    _splitSpots = null;
    markNeedsLayout();
  }

  void Function(SplitLayout split, Map<String, Offset> spots)? onSplitPlaced;

  /// Where each set lay in the last layout, by id.
  Map<String, Rect> _rects = const {};

  /// Where [split] put every set in the last layout; null if it could not.
  Map<String, Offset>? _splitSpots;
  bool _reportPending = false;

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
    final ids = <String?>[];
    final sizes = <Size>[];
    var wanted = <Offset?>[];
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final data = child.parentData! as FreeBoardParentData;
      children.add(child);
      ids.add(data.id);
      sizes.add(layoutChild(child, BoxConstraints(maxWidth: width)));
      wanted.add(data.at);
    }
    Map<String, Offset>? arranged;
    if (_split case final split? when !ids.contains(null)) {
      arranged = arrangeSplit(
        split: split,
        before: _before,
        sizes: {for (var i = 0; i < ids.length; i++) ids[i]!: sizes[i]},
        width: width,
      );
      if (arranged != null) wanted = [for (final id in ids) arranged[id]];
    }
    final rects = placeSets(
      sizes: sizes,
      wanted: wanted,
      width: width,
      height: bounded ? minHeight : null,
    );
    var bottom = 0.0;
    for (var i = 0; i < children.length; i++) {
      if (position) {
        (children[i].parentData! as FreeBoardParentData).offset =
            rects[i].topLeft;
      }
      bottom = math.max(bottom, rects[i].bottom);
    }
    if (position) {
      _rects = {
        for (var i = 0; i < ids.length; i++)
          if (ids[i] case final id?) id: rects[i],
      };
      // Where they ended up: a full table may have been laid out afresh.
      _splitSpots = arranged == null
          ? null
          : {for (var i = 0; i < ids.length; i++) ids[i]!: rects[i].topLeft};
      _reportSplit();
    }
    final room = bounded && bottom <= minHeight + 0.5 ? 0 : 8;
    return constraints
        .constrain(Size(width, math.max(minHeight, bottom + room)));
  }

  /// Once the frame is drawn, hands where [split] put every set to
  /// [onSplitPlaced] (from the last of the frame's layouts).
  void _reportSplit() {
    if (_split == null || _splitSpots == null || _reportPending) return;
    _reportPending = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _reportPending = false;
      final split = _split;
      final spots = _splitSpots;
      if (split != null && spots != null) onSplitPlaced?.call(split, spots);
    });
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

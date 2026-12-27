import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'tile_widget.dart';

/// Scrolls [child] (a vertical scroll view driven by [controller]) while a
/// tile or a set is held near its top or bottom edge, so it can be carried to
/// a set that is out of view. The closer to the edge, the faster.
///
/// Past the edge it goes on at full speed over the bare table (beside the
/// rack, say), but not over another place to drop, like the rack or the deck.
class DragScroll extends StatefulWidget {
  const DragScroll({
    super.key,
    required this.controller,
    required this.dragging,
    required this.child,
  });

  final ScrollController controller;

  /// Something is being dragged now, from anywhere on the screen.
  final bool dragging;
  final Widget child;

  /// How far from an edge scrolling starts; less in a short view, so that
  /// most of it stays calm.
  static const edge = 56.0;
  static const _edgeShare = 0.25;

  /// How long the pointer stays near an edge before scrolling starts, so
  /// carrying a tile across it (to or from the rack) moves nothing.
  static const dwell = Duration(milliseconds: 200);

  /// Pixels per second, where scrolling starts and at the edge itself.
  static const _minSpeed = 120.0;
  static const _maxSpeed = 800.0;

  @override
  State<DragScroll> createState() => _DragScrollState();
}

class _DragScrollState extends State<DragScroll>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;

  /// The last move of the pointer that drags.
  PointerMoveEvent? _pointer;

  /// The pointer has been over the view in this drag. Until then nothing
  /// scrolls: a tile just picked up in the deck's tray is not at the top
  /// edge of the table.
  bool _entered = false;

  /// The ticker runs while the pointer is near an edge; its time at the last
  /// tick.
  Duration _last = Duration.zero;

  bool _following = false;

  bool _refreshPending = false;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    widget.controller.addListener(_onScrolled);
    if (widget.dragging) _start();
  }

  @override
  void didUpdateWidget(DragScroll old) {
    super.didUpdateWidget(old);
    if (widget.controller != old.controller) {
      old.controller.removeListener(_onScrolled);
      widget.controller.addListener(_onScrolled);
    }
    if (widget.dragging != old.dragging) widget.dragging ? _start() : _stop();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScrolled);
    _stop();
    _ticker.dispose();
    super.dispose();
  }

  void _start() {
    _entered = false;
    _following = true;
    // The drag may have started outside the view (in the rack), so its
    // pointer is followed wherever it is.
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  void _stop() {
    if (!_following) return;
    _following = false;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    _pointer = null;
    _ticker.stop();
  }

  void _onPointer(PointerEvent event) {
    if (_refreshing) return;
    final pointer = _pointer?.pointer;
    if (pointer != null && event.pointer != pointer) return;
    if (event is PointerMoveEvent) {
      _pointer = event;
      if (_speed() == 0) {
        _ticker.stop();
      } else if (!_ticker.isActive) {
        _last = Duration.zero;
        _ticker.start();
      }
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _pointer = null;
      _ticker.stop();
    }
  }

  /// Pixels per second to scroll now: down is positive, 0 is not at all.
  double _speed() {
    final pointer = _pointer?.position;
    final box = context.findRenderObject();
    if (pointer == null || box is! RenderBox || !box.hasSize) return 0;
    final view = box.localToGlobal(Offset.zero) & box.size;
    final inside = view.contains(pointer);
    if (inside) _entered = true;
    if (!_entered || !widget.controller.hasClients) return 0;

    final zone = math.min(DragScroll.edge, view.height * DragScroll._edgeShare);
    final fromTop = pointer.dy - view.top;
    final fromBottom = view.bottom - pointer.dy;
    final near = math.min(fromTop, fromBottom);
    if (near >= zone) return 0;
    final down = fromBottom < fromTop;
    final position = widget.controller.position;
    if (down
        ? position.pixels >= position.maxScrollExtent
        : position.pixels <= position.minScrollExtent) {
      return 0;
    }
    if (!inside && _overDropTarget(pointer)) return 0;
    final depth = (1 - near / zone).clamp(0.0, 1.0);
    final speed = DragScroll._minSpeed +
        (DragScroll._maxSpeed - DragScroll._minSpeed) * depth;
    return down ? speed : -speed;
  }

  /// Whether a tile let go at [pointer] would land on something, found the
  /// way [Draggable] finds it.
  bool _overDropTarget(Offset pointer) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      result,
      pointer,
      View.of(context).viewId,
    );
    return result.path.any((entry) {
      final target = entry.target;
      return target is RenderMetaData &&
          target.metaData is State<DragTarget<TileDrag>>;
    });
  }

  void _onTick(Duration elapsed) {
    final speed = _speed();
    if (speed == 0) {
      _ticker.stop();
      return;
    }
    final step = elapsed - _last;
    _last = elapsed;
    if (elapsed < DragScroll.dwell) return;
    final position = widget.controller.position;
    // A slow frame does not make the table leap.
    final seconds = math.min(step.inMicroseconds / 1e6, 0.05);
    position.jumpTo(
      (position.pixels + speed * seconds).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  /// The table moved under a pointer that may be holding still. Flutter looks
  /// for what lies under a drag only when its pointer moves, and would drop
  /// on whatever was there before. So the pointer's last move is sent again,
  /// going nowhere, once the table lies in its new place.
  void _onScrolled() {
    if (_pointer == null || _refreshPending) return;
    _refreshPending = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _refreshPending = false;
      final last = _pointer;
      if (!mounted || last == null) return;
      _refreshing = true;
      try {
        GestureBinding.instance.handlePointerEvent(
          last.copyWith(delta: Offset.zero, synthesized: true),
        );
      } finally {
        _refreshing = false;
      }
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

import 'package:flutter/material.dart';

import 'tabletop.dart';
import 'tile_widget.dart';

/// The pool: a few tile stacks at the middle of the horizon. Tapping it opens
/// the [PoolShelf]; a tile or a set dropped on it goes back to the pool, that
/// is, it is removed. While something is dragged ([offerRemoval]) it says so.
class DeckButton extends StatefulWidget {
  const DeckButton({
    super.key,
    required this.open,
    required this.onTap,
    required this.onTileReturned,
    this.offerRemoval = false,
  });

  /// The shelf is open: the label offers to close it.
  final bool open;
  final VoidCallback onTap;
  final ValueChanged<TileDrag> onTileReturned;
  final bool offerRemoval;

  @override
  State<DeckButton> createState() => _DeckButtonState();
}

class _DeckButtonState extends State<DeckButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return DragTarget<TileDrag>(
      onWillAcceptWithDetails: (details) => !details.data.fromDeck,
      onAcceptWithDetails: (details) => widget.onTileReturned(details.data),
      builder: (context, candidates, _) {
        final returning = candidates.isNotEmpty;
        final glow = returning
            ? const Color(0xFFE57373)
            : _hovered || widget.open || widget.offerRemoval
                ? const Color(0xFFFFE08A)
                : null;
        final (icon, label) = returning
            ? (Icons.delete_outline, 'Let go to remove')
            : widget.offerRemoval
                ? (Icons.delete_outline, 'Drop here to remove')
                : widget.open
                    ? (Icons.close, 'Close')
                    : (Icons.add, 'Add tiles');
        return Tooltip(
          message: widget.open
              ? 'Close the tiles'
              : 'Add tiles: drag them onto a set or the rack. '
                  'Drop a tile here to remove it.',
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CustomPaint(
                    size: const Size(124, 62),
                    painter: _DeckPainter(glow: glow),
                  ),
                  Transform.translate(
                    offset: const Offset(0, -6),
                    child: DeckPill(
                      icon: icon,
                      label: label,
                      danger: returning,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// What a press or a drop on the pool does, in a word or two.
class DeckPill extends StatelessWidget {
  const DeckPill({
    super.key,
    required this.icon,
    required this.label,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final ink = danger ? Colors.white : TableColors.brown;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: danger ? const Color(0xFFD32F2F) : const Color(0xFFFFFCF5),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: const Color(0xFFD8C7A3)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x332B1D0B),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 3, 12, 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: ink),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: ink,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Three stacks of the pool, crisp because they are the ones to touch, with a
/// halo of [glow] behind them.
class _DeckPainter extends CustomPainter {
  const _DeckPainter({this.glow});

  final Color? glow;

  @override
  void paint(Canvas canvas, Size size) {
    final glow = this.glow;
    if (glow != null) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(size.width / 2, size.height * 0.62),
          width: size.width * 1.05,
          height: size.height * 0.95,
        ),
        Paint()
          ..color = glow.withValues(alpha: 0.75)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
      );
    }
    const f = 0.8;
    for (final (x, count) in const [(4.0, 5), (44.0, 7), (84.0, 4)]) {
      paintPoolStack(canvas, Offset(x, size.height - 2), count, f);
    }
  }

  @override
  bool shouldRepaint(_DeckPainter old) => old.glow != glow;
}

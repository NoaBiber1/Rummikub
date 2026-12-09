import 'package:flutter/material.dart';

import 'tabletop.dart';

/// A pushed screen in the tabletop look (history, leaderboard, results): the
/// wall behind a transparent app bar, the table below it with the pool's
/// stacks along the horizon, and the content lying on the table in cream
/// sheets ([TableSheet]).
///
/// [builder] gets the padding that keeps the content clear of the stacks at
/// rest; scrolled content slides over them, never under the title.
class TablePage extends StatelessWidget {
  const TablePage({
    super.key,
    required this.title,
    required this.builder,
    this.actions,
    this.maxWidth = maxContentWidth,
  });

  final String title;
  final Widget Function(BuildContext context, EdgeInsets padding) builder;
  final List<Widget>? actions;

  /// The widest the content gets. The results page passes
  /// `double.infinity`: its sidebar sits at the window's left edge.
  final double maxWidth;

  /// Content wider than this is centered: lists stay readable on desktop.
  static const maxContentWidth = 820.0;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: tableTheme,
      child: Scaffold(
        extendBodyBehindAppBar: true,
        backgroundColor: TableColors.tableNear,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          foregroundColor: TableColors.ink,
          title: Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          actions: actions,
        ),
        body: Builder(
          // Below the transparent app bar, which the wall runs behind.
          builder: (context) {
            final top = MediaQuery.paddingOf(context).top;
            final width = MediaQuery.sizeOf(context).width;
            final padding = EdgeInsets.fromLTRB(
              16,
              TabletopPainter.stackDepth(width) + 4,
              16,
              24,
            );
            return Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: TabletopPainter(horizon: top + 18),
                  ),
                ),
                Positioned.fill(
                  top: top,
                  child: ClipRect(
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: maxWidth),
                        child: builder(context, padding),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// A cream sheet lying on the table; tappable when [onTap] is set.
class TableSheet extends StatelessWidget {
  const TableSheet({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(16),
    this.borderColor,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  /// Outlines the sheet, e.g. the player's own leaderboard row.
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    final border = borderColor;
    return DecoratedBox(
      decoration: border == null
          ? tableSheet()
          : tableSheet().copyWith(border: Border.all(color: border, width: 2)),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          hoverColor: TableColors.tan.withValues(alpha: 0.5),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// A sheet's title in the table's dark-brown ink, with an optional note.
class SheetTitle extends StatelessWidget {
  const SheetTitle(this.text, {super.key, this.note});

  final String text;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final note = this.note;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            style: const TextStyle(
              color: TableColors.ink,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (note != null) ...[
            const SizedBox(height: 2),
            Text(
              note,
              style: const TextStyle(color: TableColors.muted, fontSize: 13),
            ),
          ],
        ],
      ),
    );
  }
}

/// A short message (and Retry) centered on the table: empty lists, errors.
class TableMessage extends StatelessWidget {
  const TableMessage({
    super.key,
    required this.text,
    this.icon,
    this.onRetry,
  });

  final String text;
  final IconData? icon;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: TableSheet(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 36, color: TableColors.wood),
                const SizedBox(height: 12),
              ],
              Text(
                text,
                textAlign: TextAlign.center,
                style: const TextStyle(color: TableColors.ink, height: 1.4),
              ),
              if (onRetry != null) ...[
                const SizedBox(height: 16),
                FilledButton(onPressed: onRetry, child: const Text('Retry')),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A small rounded label: a stat on the results screen, a badge on a row.
class TablePill extends StatelessWidget {
  const TablePill(
    this.text, {
    super.key,
    this.icon,
    this.background = TableColors.tan,
    this.foreground = TableColors.ink,
  });

  final String text;
  final IconData? icon;
  final Color background;
  final Color foreground;

  /// Gold, for beating the algorithm and winning.
  static const gold = Color(0xFFF5D78E);

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: foreground),
              const SizedBox(width: 4),
            ],
            // Flexible, so a long label wraps on a narrow screen.
            Flexible(
              child: Text(
                text,
                style: TextStyle(
                  color: foreground,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../models/models.dart';
import 'rummikub_tiles.dart';
import 'table_page.dart';
import 'tabletop.dart';

/// The results page's list of proposed solutions, each with the tiles it
/// plays, and a warning above it when the solve hit its time limit.
///
/// On a wide screen it is a sidebar at the top left: one entry per row. With
/// [horizontal] it is the strip a phone shows above the solution: the entries
/// sit side by side and scroll sideways.
///
/// The entries are in rank order, as the backend sent them. The one at
/// [selected] is marked, and tapping another calls [onSelect] with its index.
class SolutionsSidebar extends StatelessWidget {
  const SolutionsSidebar({
    super.key,
    required this.moves,
    required this.selected,
    required this.onSelect,
    required this.timedOut,
    required this.placed,
    this.horizontal = false,
  });

  final List<SolveMove> moves;

  /// Index in [moves] of the solution that is shown in full.
  final int selected;
  final ValueChanged<int> onSelect;

  /// The search hit its time limit: the list may be incomplete.
  final bool timedOut;

  /// The rack tiles a move plays: two moves can play as many tiles, so the
  /// count alone does not tell them apart.
  final List<Tile> Function(SolveMove move) placed;

  /// Lay the entries out in one row (the phone strip) instead of a column.
  final bool horizontal;

  /// Width of one entry in the phone strip: two fit on a phone and the third
  /// peeks in, which shows that the strip scrolls.
  static const _stripEntryWidth = 168.0;

  @override
  Widget build(BuildContext context) {
    final entries = [
      for (var i = 0; i < moves.length; i++)
        _SolutionEntry(
          key: ValueKey('solution-$i'),
          move: moves[i],
          placed: placed(moves[i]),
          selected: i == selected,
          onTap: () => onSelect(i),
        ),
    ];

    return TableSheet(
      key: const ValueKey('solutions-sidebar'),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // The strip has no title: on a phone every line of height counts.
          if (!horizontal) const SheetTitle('Solutions'),
          if (timedOut) ...[
            const TimedOutLine(),
            const SizedBox(height: 10),
          ],
          if (horizontal)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final entry in entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: SizedBox(width: _stripEntryWidth, child: entry),
                    ),
                ],
              ),
            )
          else
            for (final entry in entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: entry,
              ),
        ],
      ),
    );
  }
}

/// The search stopped at its time limit: a red dot and a warning.
class TimedOutLine extends StatelessWidget {
  const TimedOutLine({super.key});

  static const color = Color(0xFFB3261E);

  @override
  Widget build(BuildContext context) {
    return Row(
      key: const ValueKey('solve-timed-out'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Pushed down a little so the dot sits beside the first text line.
        Padding(
          padding: const EdgeInsets.only(top: 4, right: 8),
          child: Container(
            width: 10,
            height: 10,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: color,
            ),
          ),
        ),
        // Expanded, so a long text wraps inside the sidebar.
        const Expanded(
          child: Text(
            'Timed out. The result may be incomplete.',
            style: TextStyle(
              color: TableColors.ink,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

/// One proposed solution in the list: its rank, how many rack tiles it plays
/// and which ones.
class _SolutionEntry extends StatelessWidget {
  const _SolutionEntry({
    super.key,
    required this.move,
    required this.placed,
    required this.selected,
    required this.onTap,
  });

  final SolveMove move;
  final List<Tile> placed;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tiles = move.tilesUsedFromRack;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(
        color: selected ? TableColors.wood : TableColors.line,
        width: selected ? 2 : 1,
      ),
    );

    // The selected entry is gold with a wood border and a check mark, and
    // screen readers announce it as selected.
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? TablePill.gold : TableColors.cream,
        shape: shape,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                // The rank, 1 to 5, in a wood circle.
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: TableColors.wood,
                  ),
                  child: Text(
                    '${move.id}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '$tiles ${tiles == 1 ? 'tile' : 'tiles'}',
                              style: const TextStyle(
                                color: TableColors.ink,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (selected)
                            const Icon(
                              Icons.check,
                              size: 18,
                              color: TableColors.wood,
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        key: const ValueKey('solution-tiles'),
                        spacing: 2,
                        runSpacing: 3,
                        children: [
                          for (final tile in placed)
                            SizedBox(
                              width: 21,
                              height: 26,
                              child: FittedBox(
                                child:
                                    TileView(tile: tile, look: TileLook.flat),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

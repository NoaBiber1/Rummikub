import 'package:flutter/material.dart';

import '../models/models.dart';
import 'rummikub_tiles.dart';
import 'tabletop.dart';

/// The move as a short numbered list, all steps at once: what to do in a few
/// words, and the set it makes, with the tiles that move highlighted.
///
/// Under every tile that moves it says where the tile comes from: "Rack", or
/// the set on the table that it leaves ("Set 2").
///
/// [before] and [after] are the boards around the move; they let a step show
/// the whole set it adds to, as it looks once that step is done, rather than
/// only the tiles that move. Without them a step shows its own tiles.
///
/// With [setLabels] a step names its sets the way the boards do ("Set 2",
/// "New set 1"); a set missing there is called by its kind ("the run"), so a
/// raw set id is never shown.
class SolutionStepsViewer extends StatelessWidget {
  const SolutionStepsViewer({
    super.key,
    required this.steps,
    this.before,
    this.after,
    this.setLabels = const {},
  });

  final List<SolutionStep> steps;
  final GameState? before;
  final GameState? after;

  /// Readable set names by set id; see `solveSetLabels`.
  final Map<String, String> setLabels;

  static String _kind(TileSet? set) => switch (set?.type) {
        'RUN' => 'run',
        'GROUP' => 'group',
        _ => 'set',
      };

  /// How a step calls a set: its label, else "the run" / "the group".
  String _name(String? setId, TileSet? set) =>
      setLabels[setId] ?? 'the ${_kind(set)}';

  TileSet? _find(GameState? state, String? setId) {
    if (state == null || setId == null) return null;
    for (final set in state.board) {
      if (set.id == setId) return set;
    }
    return null;
  }

  /// The tiles of every original set after the steps before [count].
  Map<String, List<Tile>> _tableAfter(int count) {
    final table = {
      for (final set in before?.board ?? <TileSet>[]) set.id: [...set.tiles],
    };
    for (final step in steps.take(count)) {
      if (step.type == SolutionStepType.disbandSet) continue;
      final moving = {for (final tile in step.tiles) tile.id};
      for (final tiles in table.values) {
        tiles.removeWhere((tile) => moving.contains(tile.id));
      }
      table[step.targetSetId]?.addAll(step.tiles);
    }
    return table;
  }

  /// The set step [index] adds to, as it looks once the step is done.
  List<Tile> _builtSet(int index) {
    final step = steps[index];
    final tiles = _tableAfter(index + 1)[step.targetSetId];
    if (tiles == null) return step.tiles;
    final ids = {for (final tile in tiles) tile.id};
    final target = _find(after, step.targetSetId);
    // The finished set is shown just like on the After board.
    if (target != null &&
        target.tiles.length == ids.length &&
        target.tiles.every((tile) => ids.contains(tile.id))) {
      return target.tiles;
    }
    return _inOrder(tiles);
  }

  /// Lays out a set that is still being changed: by value, with the jokers in
  /// the gaps of a run and the rest of them at its end.
  static List<Tile> _inOrder(List<Tile> tiles) {
    final jokers = [
      for (final tile in tiles)
        if (tile.color == 'JOKER') tile,
    ];
    final naturals = [
      for (final tile in tiles)
        if (tile.color != 'JOKER') tile,
    ];
    if ({for (final tile in naturals) tile.color}.length != 1) {
      return [...naturals, ...jokers];
    }
    naturals.sort((a, b) => a.value.compareTo(b.value));
    final row = <Tile>[];
    var next = naturals.first.value;
    for (final tile in naturals) {
      for (; next < tile.value && jokers.isNotEmpty; next++) {
        row.add(jokers.removeAt(0));
      }
      row.add(tile);
      next = tile.value + 1;
    }
    return [...row, ...jokers];
  }

  /// Where each tile of [step] comes from, by tile id, in the words shown
  /// under it. A tile whose origin is not known is left out.
  Map<String, String> _origins(SolutionStep step) {
    String setName(String? id) => setLabels[id] ?? 'Table';
    switch (step.type) {
      case SolutionStepType.disbandSet:
        return const {};
      case SolutionStepType.placeFromRack:
        return {for (final tile in step.tiles) tile.id: 'Rack'};
      case SolutionStepType.moveBetweenSets:
        return {
          for (final tile in step.tiles) tile.id: setName(step.sourceSetId),
        };
      case SolutionStepType.formNewSet:
        final moving = {for (final tile in step.tiles) tile.id};
        return {
          for (final tile in before?.rack ?? <Tile>[])
            if (moving.contains(tile.id)) tile.id: 'Rack',
          for (final set in before?.board ?? <TileSet>[])
            for (final tile in set.tiles)
              if (moving.contains(tile.id)) tile.id: setName(set.id),
        };
    }
  }

  _StepView _describe(int index) {
    final step = steps[index];
    final moving = {for (final tile in step.tiles) tile.id};
    final target = _find(after, step.targetSetId);
    final origins = _origins(step);
    switch (step.type) {
      case SolutionStepType.placeFromRack:
        return _StepView(
          'From your rack, add to ${_name(step.targetSetId, target)}',
          _builtSet(index),
          highlighted: moving,
          origins: origins,
        );
      case SolutionStepType.moveBetweenSets:
        final from = _find(before, step.sourceSetId);
        return _StepView(
          'Move from ${_name(step.sourceSetId, from)} to '
          '${_name(step.targetSetId, target)}',
          _builtSet(index),
          highlighted: moving,
          origins: origins,
        );
      case SolutionStepType.formNewSet:
        final rack = {for (final tile in before?.rack ?? <Tile>[]) tile.id};
        final fromRack = moving.intersection(rack);
        final made = setLabels[step.targetSetId] ?? 'a new ${_kind(target)}';
        return _StepView(
          fromRack.length == step.tiles.length
              ? 'Lay down $made from your rack'
              : 'Make $made',
          step.tiles,
          highlighted: fromRack,
          origins: origins,
        );
      case SolutionStepType.disbandSet:
        final from = _find(before, step.sourceSetId);
        return _StepView(
          'Break up ${_name(step.sourceSetId, from)}; its tiles are used below',
          // What is left of it: some of its tiles may have been used already.
          _tableAfter(index)[step.sourceSetId] ?? step.tiles,
          faded: true,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (steps.isEmpty) {
      return const Text(
        'No steps: the board is already optimal.',
        style: TextStyle(color: TableColors.muted),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, step) in steps.indexed) ...[
          if (i > 0) const SizedBox(height: 14),
          _StepRow(number: i + 1, step: step, view: _describe(i)),
        ],
      ],
    );
  }
}

/// What one step shows.
class _StepView {
  const _StepView(
    this.title,
    this.tiles, {
    this.highlighted = const {},
    this.origins = const {},
    this.faded = false,
  });

  /// The step in a few words.
  final String title;
  final List<Tile> tiles;

  /// Ids of the tiles that stand out.
  final Set<String> highlighted;

  /// Where a moving tile comes from, by tile id.
  final Map<String, String> origins;
  final bool faded;
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.number,
    required this.step,
    required this.view,
  });

  final int number;
  final SolutionStep step;
  final _StepView view;

  @override
  Widget build(BuildContext context) {
    return Row(
      key: ValueKey('step-$number'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: TableColors.wood,
            shape: BoxShape.circle,
          ),
          child: Text(
            '$number',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Tooltip(
                  // The full wording from the solver, for whoever wants it.
                  message: step.description,
                  child: Text(
                    view.title,
                    style: const TextStyle(
                      color: TableColors.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Opacity(
                opacity: view.faded ? 0.55 : 1,
                child: Wrap(
                  spacing: 3,
                  runSpacing: 6,
                  children: [
                    for (final tile in view.tiles)
                      _StepTile(
                        tile: tile,
                        highlighted: view.highlighted.contains(tile.id),
                        origin: view.origins[tile.id],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A tile of a step, with where it comes from written under it.
class _StepTile extends StatelessWidget {
  const _StepTile({
    required this.tile,
    required this.highlighted,
    required this.origin,
  });

  final Tile tile;
  final bool highlighted;

  /// Null for a tile that is already in the set, which gets no caption.
  final String? origin;

  @override
  Widget build(BuildContext context) {
    final view = TileView(
      tile: tile,
      look: TileLook.flat,
      highlighted: highlighted,
    );
    final origin = this.origin;
    if (origin == null) return view;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        view,
        const SizedBox(height: 2),
        SizedBox(
          width: TileView.sizeOf(TileLook.flat).width,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              origin,
              style: const TextStyle(
                color: TableColors.brown,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

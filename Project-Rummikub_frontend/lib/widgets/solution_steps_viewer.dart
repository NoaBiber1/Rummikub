import 'package:flutter/material.dart';

import '../models/models.dart';
import 'rummikub_tiles.dart';
import 'tabletop.dart';

/// The move as a short numbered list, all steps at once: what to do in a few
/// words, and the set it makes, with the tiles that move highlighted.
///
/// [before] and [after] are the boards around the move; they let a step show
/// the whole set it builds rather than only the tiles that move. Without them
/// a step shows its own tiles.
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

  /// The step in a few words, the tiles to show and which of them stand out.
  (String, List<Tile>, Set<String>, bool) _describe(SolutionStep step) {
    final moving = {for (final tile in step.tiles) tile.id};
    final target = _find(after, step.targetSetId);
    switch (step.type) {
      case SolutionStepType.placeFromRack:
        return (
          'From your rack, add to ${_name(step.targetSetId, target)}',
          target?.tiles ?? step.tiles,
          moving,
          false,
        );
      case SolutionStepType.moveBetweenSets:
        final from = _find(before, step.sourceSetId);
        return (
          'Move from ${_name(step.sourceSetId, from)} to '
              '${_name(step.targetSetId, target)}',
          target?.tiles ?? step.tiles,
          moving,
          false,
        );
      case SolutionStepType.formNewSet:
        final rack = {for (final tile in before?.rack ?? <Tile>[]) tile.id};
        final fromRack = {
          for (final tile in step.tiles)
            if (rack.contains(tile.id)) tile.id,
        };
        final allFromRack = fromRack.length == step.tiles.length;
        final made = setLabels[step.targetSetId] ?? 'a new ${_kind(target)}';
        return (
          allFromRack ? 'Lay down $made from your rack' : 'Make $made',
          step.tiles,
          fromRack,
          false,
        );
      case SolutionStepType.disbandSet:
        final from = _find(before, step.sourceSetId);
        return (
          'Break up ${_name(step.sourceSetId, from)}; its tiles are used below',
          step.tiles,
          const {},
          true,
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
          _StepRow(number: i + 1, step: step, view: _describe(step)),
        ],
      ],
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.number,
    required this.step,
    required this.view,
  });

  final int number;
  final SolutionStep step;
  final (String, List<Tile>, Set<String>, bool) view;

  @override
  Widget build(BuildContext context) {
    final (title, tiles, highlighted, faded) = view;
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
                    title,
                    style: const TextStyle(
                      color: TableColors.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Opacity(
                opacity: faded ? 0.55 : 1,
                child: Wrap(
                  spacing: 3,
                  runSpacing: 6,
                  children: [
                    for (final tile in tiles)
                      TileView(
                        tile: tile,
                        look: TileLook.flat,
                        highlighted: highlighted.contains(tile.id),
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

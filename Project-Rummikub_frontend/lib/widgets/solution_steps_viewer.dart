import 'package:flutter/material.dart';

import '../models/models.dart';
import 'rummikub_tiles.dart';

/// Walks through `solution_steps` one at a time: `Source ➔ Target`, the tiles
/// that move, and Previous / Next controls.
class SolutionStepsViewer extends StatefulWidget {
  const SolutionStepsViewer({
    super.key,
    required this.steps,
    this.setLabels = const {},
  });

  final List<SolutionStep> steps;

  /// Readable set names by set id ("Set 2", "New set 1"); see
  /// `solveSetLabels`. A set missing here is numbered in the order the steps
  /// first name it, so a raw id is never shown.
  final Map<String, String> setLabels;

  @override
  State<SolutionStepsViewer> createState() => _SolutionStepsViewerState();
}

class _SolutionStepsViewerState extends State<SolutionStepsViewer> {
  int _index = 0;

  @override
  void didUpdateWidget(SolutionStepsViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_index >= widget.steps.length) {
      _index = widget.steps.isEmpty ? 0 : widget.steps.length - 1;
    }
  }

  /// [SolutionStepsViewer.setLabels], plus a number for any set it lacks.
  Map<String, String> get _labels {
    final labels = {...widget.setLabels};
    final used = labels.values.toSet();
    var next = 0;
    String fresh() {
      String label;
      do {
        label = 'Set ${++next}';
      } while (used.contains(label));
      used.add(label);
      return label;
    }

    for (final step in widget.steps) {
      for (final id in [step.sourceSetId, step.targetSetId]) {
        if (id != null) labels.putIfAbsent(id, fresh);
      }
    }
    return labels;
  }

  /// Null for a new set: its tiles can come from several places, which the
  /// description lists.
  static String? _sourceLabel(SolutionStep step, Map<String, String> labels) {
    if (step.type == SolutionStepType.placeFromRack) return 'Your rack';
    final id = step.sourceSetId;
    return id == null ? null : labels[id];
  }

  static String _targetLabel(SolutionStep step, Map<String, String> labels) {
    final id = step.targetSetId;
    if (id == null) return 'Lifted off, used below';
    return labels[id]!;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final steps = widget.steps;

    if (steps.isEmpty) {
      return Text(
        'No steps: the board is already optimal.',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }

    final step = steps[_index];
    final labels = _labels;
    final source = _sourceLabel(step, labels);
    final isFirst = _index == 0;
    final isLast = _index == steps.length - 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Step ${_index + 1} of ${steps.length}',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            // Ellipsis as a last resort: on a narrow phone, or beside the
            // solutions sidebar, a long label still fits on its line.
            if (source != null) ...[
              Chip(label: Text(source, overflow: TextOverflow.ellipsis)),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Icon(Icons.arrow_forward),
              ),
            ],
            Chip(
              label: Text(
                _targetLabel(step, labels),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 4,
          runSpacing: 8,
          children: step.tiles
              .map((t) => TileView(tile: t, look: TileLook.flat))
              .toList(),
        ),
        const SizedBox(height: 8),
        Text(step.description, style: theme.textTheme.bodyMedium),
        const SizedBox(height: 12),
        // A Wrap, so the second button moves to its own line when the two
        // do not fit side by side.
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: isFirst ? null : () => setState(() => _index--),
              icon: const Icon(Icons.chevron_left),
              label: const Text('Previous Step'),
            ),
            FilledButton.icon(
              onPressed: isLast ? null : () => setState(() => _index++),
              icon: const Icon(Icons.chevron_right),
              label: const Text('Next Step'),
            ),
          ],
        ),
      ],
    );
  }
}

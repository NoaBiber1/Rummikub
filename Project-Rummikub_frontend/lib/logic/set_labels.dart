import '../models/models.dart';

/// Names the sets of a solve the way the result screen shows them: a set that
/// was on the table before is "Set N" (its place on the Before board), and a
/// set the move makes is "New set N". Keyed by set id, so the solution steps
/// and both boards name a set the same way.
Map<String, String> solveSetLabels(GameState before, GameState after) {
  final labels = <String, String>{
    for (final (i, set) in before.board.indexed) set.id: 'Set ${i + 1}',
  };
  var created = 0;
  for (final set in after.board) {
    labels.putIfAbsent(set.id, () => 'New set ${++created}');
  }
  return labels;
}

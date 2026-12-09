import 'package:flutter_test/flutter_test.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/services/firebase_service.dart';

/// How a `games_history` record is read back. No Firebase app is touched:
/// it is plain map code.
void main() {
  final tile = Tile(id: 'r10', color: 'RED', value: 10);
  final before = GameState(board: [], rack: [tile]);
  final after = GameState(board: [], rack: []);

  // A record as the server writes it (`score_records.record_solve`; the
  // writing side, `timed_out` included, is tested in the backend's
  // tests/test_solve_record.py).
  Map<String, dynamic> record({bool timedOut = false}) => {
        'user_id': 'u1',
        'tiles_dropped': 1,
        'before_state': before.toJson(),
        'after_state': after.toJson(),
        'source': 'solver',
        if (timedOut) 'timed_out': true,
      };

  test('the flag is read back from a record', () {
    final entry = FirebaseService.historyEntryFromData(
      'g1',
      record(timedOut: true),
    );

    expect(entry.timedOut, isTrue);
    expect(entry.tilesDropped, 1);
    expect(entry.beforeState.rack.single.id, 'r10');
  });

  test('a record saved before the field existed is not timed out', () {
    // The fields an old solver record has: no timed_out, no first_meld.
    final old = <String, dynamic>{
      'user_id': 'u1',
      'tiles_dropped': 1,
      'before_state': before.toJson(),
      'after_state': after.toJson(),
      'source': 'solver',
    };

    final entry = FirebaseService.historyEntryFromData('old', old);

    expect(entry.timedOut, isFalse);
    expect(entry.firstMeld, isFalse);
  });

  test('only a true boolean counts as timed out', () {
    final odd = {...record(), 'timed_out': 'yes'};
    expect(FirebaseService.historyEntryFromData('g', odd).timedOut, isFalse);
  });
}

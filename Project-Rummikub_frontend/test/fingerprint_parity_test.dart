import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rummikub_assistant/logic/game_state_fingerprint.dart';
import 'package:rummikub_assistant/models/models.dart';

/// Shared with the backend's tests/test_fingerprint.py: the server now
/// publishes challenges and credits solved positions, so its ids must be the
/// ones this app (and older builds) used.
const _casesPath =
    '../project_rummikub_backend/tests/fixtures/fingerprint_cases.json';

void main() {
  final fixture =
      jsonDecode(File(_casesPath).readAsStringSync()) as Map<String, dynamic>;
  final cases = fixture['cases'] as List<dynamic>;

  test('the shared fixture is present and not empty', () {
    expect(cases, isNotEmpty);
  });

  for (final raw in cases) {
    final testCase = raw as Map<String, dynamic>;
    test('parity: ${testCase['name']}', () {
      final state =
          GameState.fromJson(testCase['state'] as Map<String, dynamic>);
      final firstMeld = testCase['first_meld'] as bool;

      expect(GameStateFingerprint.canonical(state), testCase['canonical']);
      expect(
        GameStateFingerprint.challengeId(state, firstMeld: firstMeld),
        testCase['challenge_id'],
      );
    });
  }
}

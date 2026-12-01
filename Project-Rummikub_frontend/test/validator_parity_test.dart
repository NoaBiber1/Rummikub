import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rummikub_assistant/logic/set_validator.dart';
import 'package:rummikub_assistant/models/models.dart';

/// Shared with the backend's tests/test_validator.py: both validators must
/// give these exact answers, so the app never accepts a board `/solve`
/// rejects (or the other way round).
const _casesPath =
    '../project_rummikub_backend/tests/fixtures/validator_cases.json';

/// `RED5`, `JOKER` (joker, value 0), or a malformed `JOKER5` / `RED0`.
Tile _tile(String name, String id) {
  if (name == 'JOKER') return Tile(id: id, color: 'JOKER', value: 0);
  final color = name.replaceAll(RegExp(r'\d+$'), '');
  return Tile(
      id: id, color: color, value: int.parse(name.substring(color.length)));
}

List<Tile> _tiles(List<dynamic> names, {String prefix = 't'}) => [
      for (var i = 0; i < names.length; i++)
        _tile(names[i] as String, '$prefix$i'),
    ];

void main() {
  final file = File(_casesPath);
  final fixture = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final cases = fixture['cases'] as List<dynamic>;
  final stateCases = fixture['state_cases'] as List<dynamic>;

  test('the shared fixture is present and not empty', () {
    expect(cases, isNotEmpty);
    expect(stateCases, isNotEmpty);
  });

  for (final raw in cases) {
    final testCase = raw as Map<String, dynamic>;
    test('parity: ${testCase['name']}', () {
      final tiles = _tiles(testCase['tiles'] as List<dynamic>);
      final validAs = testCase['valid_as'] as Map<String, dynamic>;

      for (final entry in validAs.entries) {
        final (ok, message) = SetValidator.validateSet(
          TileSet(id: 's', type: entry.key, tiles: tiles),
          0,
        );
        expect(ok, entry.value, reason: 'declared ${entry.key}: $message');
      }
      expect(
        SetValidator.classifySet(TileSet(type: 'INVALID', tiles: tiles)).type,
        testCase['classify'],
      );
    });
  }

  for (final raw in fixture['points_cases'] as List<dynamic>) {
    final testCase = raw as Map<String, dynamic>;
    test('points parity: ${testCase['name']}', () {
      expect(
        SetValidator.meldPoints(_tiles(testCase['tiles'] as List<dynamic>)),
        testCase['points'],
      );
    });
  }

  for (final raw in fixture['opening_cases'] as List<dynamic>) {
    final testCase = raw as Map<String, dynamic>;
    test('opening parity: ${testCase['name']}', () {
      // A tile name is its id here, so a set is recognized by its tiles.
      List<TileSet> board(Object? sets) => [
            for (final names in sets! as List<dynamic>)
              TileSet(type: 'INVALID', tiles: [
                for (final name in names as List<dynamic>)
                  _tile(name as String, name),
              ]),
          ];
      final (ok, message) = SetValidator.validateOpening(
        board(testCase['before']),
        board(testCase['after']),
      );
      expect(ok, testCase['valid'], reason: message);
    });
  }

  for (final raw in stateCases) {
    final testCase = raw as Map<String, dynamic>;
    test('tile counts parity: ${testCase['name']}', () {
      final board = testCase['board'] as List<dynamic>;
      final state = GameState(
        board: [
          for (var i = 0; i < board.length; i++)
            TileSet(
              id: 's$i',
              type: 'INVALID',
              tiles: _tiles(board[i] as List<dynamic>, prefix: 's${i}t'),
            ),
        ],
        rack: _tiles(testCase['rack'] as List<dynamic>, prefix: 'r'),
      );
      final (ok, message) = SetValidator.validateTileCounts(state);
      expect(ok, testCase['valid'], reason: message);
    });
  }
}

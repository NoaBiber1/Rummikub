import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rummikub_assistant/logic/set_labels.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/widgets/rummikub_tiles.dart';
import 'package:rummikub_assistant/widgets/solution_steps_viewer.dart';

SolutionStep _step(
  int i,
  SolutionStepType type,
  String description, {
  String? source,
  String? target,
}) {
  return SolutionStep(
    stepIndex: i,
    type: type,
    sourceSetId: source,
    targetSetId: target,
    tiles: [Tile(id: 't$i', color: 'RED', value: i + 1)],
    description: description,
  );
}

Widget _wrap(List<SolutionStep> steps, {GameState? before, GameState? after}) =>
    MaterialApp(
      home: Scaffold(
        body: SolutionStepsViewer(steps: steps, before: before, after: after),
      ),
    );

Tile _t(String id, String color, int value) =>
    Tile(id: id, color: color, value: value);

void main() {
  final steps = [
    _step(0, SolutionStepType.placeFromRack, 'Place red 1', target: 'a'),
    _step(1, SolutionStepType.moveBetweenSets, 'Move red 2',
        source: 'a', target: 'b'),
    _step(2, SolutionStepType.disbandSet, 'Disband b', source: 'b'),
  ];

  testWidgets('empty steps shows a message', (tester) async {
    await tester.pumpWidget(_wrap(const []));
    expect(find.textContaining('No steps'), findsOneWidget);
  });

  testWidgets('lists every step at once, numbered, with no set ids',
      (tester) async {
    await tester.pumpWidget(_wrap(steps));

    for (final n in [1, 2, 3]) {
      expect(find.byKey(ValueKey('step-$n')), findsOneWidget);
      expect(find.text('$n'), findsWidgets);
    }
    expect(find.text('From your rack, add to the set'), findsOneWidget);
    expect(find.text('Move from the set to the set'), findsOneWidget);
    expect(find.textContaining('Break up the set'), findsOneWidget);
    expect(find.text('Next Step'), findsNothing);
    expect(find.textContaining('Set a'), findsNothing);
    // The solver's full wording is kept, one hover away.
    expect(find.byTooltip('Place red 1'), findsOneWidget);
  });

  testWidgets('a step shows the set it builds, the moved tiles highlighted',
      (tester) async {
    final before = GameState(
      board: [
        TileSet(id: 'run', type: 'RUN', tiles: [
          _t('r4', 'RED', 4),
          _t('r5', 'RED', 5),
          _t('r6', 'RED', 6),
        ]),
      ],
      rack: [
        _t('r3', 'RED', 3),
        _t('k9', 'BLACK', 9),
        _t('b9', 'BLUE', 9),
        _t('y9', 'YELLOW', 9)
      ],
    );
    final after = GameState(
      board: [
        TileSet(id: 'run', type: 'RUN', tiles: [
          _t('r3', 'RED', 3),
          _t('r4', 'RED', 4),
          _t('r5', 'RED', 5),
          _t('r6', 'RED', 6),
        ]),
        TileSet(id: 'new', type: 'GROUP', tiles: [
          _t('k9', 'BLACK', 9),
          _t('b9', 'BLUE', 9),
          _t('y9', 'YELLOW', 9),
        ]),
      ],
      rack: const [],
    );
    await tester.pumpWidget(_wrap(
      [
        SolutionStep(
          stepIndex: 0,
          type: SolutionStepType.placeFromRack,
          targetSetId: 'run',
          tiles: [_t('r3', 'RED', 3)],
          description: 'Place Red 3 from your rack onto the run',
        ),
        SolutionStep(
          stepIndex: 1,
          type: SolutionStepType.formNewSet,
          targetSetId: 'new',
          tiles: after.board[1].tiles,
          description: 'Form a new group',
        ),
      ],
      before: before,
      after: after,
    ));

    expect(find.text('From your rack, add to the run'), findsOneWidget);
    expect(find.text('Lay down a new group from your rack'), findsOneWidget);
    List<(String, bool)> shown(int n) => [
          for (final view in tester.widgetList<TileView>(find.descendant(
            of: find.byKey(ValueKey('step-$n')),
            matching: find.byType(TileView),
          )))
            (view.tile.id, view.highlighted),
        ];
    expect(shown(1), [
      ('r3', true),
      ('r4', false),
      ('r5', false),
      ('r6', false),
    ]);
    expect(shown(2), [('k9', true), ('b9', true), ('y9', true)]);
  });

  testWidgets('names sets with the labels it is given', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SolutionStepsViewer(
          steps: [
            _step(0, SolutionStepType.formNewSet, 'Form a run', target: 'n'),
            ...steps,
          ],
          setLabels: const {'a': 'Set 3', 'n': 'New set 1'},
        ),
      ),
    ));

    expect(find.text('Make New set 1'), findsOneWidget);
    expect(find.text('From your rack, add to Set 3'), findsOneWidget);
    // 'b' has no label: it is called by its kind, never by its id.
    expect(find.text('Move from Set 3 to the set'), findsOneWidget);
    expect(find.textContaining('Break up the set'), findsOneWidget);
  });

  testWidgets('a new run from the rack gets a label, not its UUID (SCRUM-138)',
      (tester) async {
    // The case from the bug report: Red 1, Red 2, Red 3 laid down from the
    // rack as a new set whose id is a UUID.
    const tableId = 'aac580eb-1f2e-4c3d-9a8b-7c6d5e4f3a2b';
    const newId = '5a1dc13d-24a8-5e8c-829d-d80ebf2e65c1';
    final r1 = _t('r1', 'RED', 1), r2 = _t('r2', 'RED', 2);
    final r3 = _t('r3', 'RED', 3);
    final table = TileSet(id: tableId, type: 'GROUP', tiles: [
      _t('k9', 'BLACK', 9),
      _t('b9', 'BLUE', 9),
      _t('y9', 'YELLOW', 9),
    ]);
    final before = GameState(board: [table], rack: [r1, r2, r3]);
    final after = GameState(board: [
      table,
      TileSet(id: newId, type: 'RUN', tiles: [r1, r2, r3]),
    ], rack: const []);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SolutionStepsViewer(
          steps: [
            SolutionStep(
              stepIndex: 0,
              type: SolutionStepType.formNewSet,
              targetSetId: newId,
              tiles: [r1, r2, r3],
              description: 'Form a new run with Red 1, Red 2, Red 3',
            ),
          ],
          before: before,
          after: after,
          setLabels: solveSetLabels(before, after),
        ),
      ),
    ));

    expect(find.text('Lay down New set 1 from your rack'), findsOneWidget);
    final uuidLike = RegExp(r'[0-9a-f]{8}-[0-9a-f]{4}-', caseSensitive: false);
    for (final text in tester.widgetList<Text>(find.byType(Text))) {
      expect(text.data ?? '', isNot(contains(uuidLike)));
    }
    expect(find.byTooltip('Form a new run with Red 1, Red 2, Red 3'),
        findsOneWidget);
  });

  test('solveSetLabels names old sets by place and new ones in order', () {
    TileSet set(String id) => TileSet(id: id, type: 'RUN', tiles: []);
    final before = GameState(board: [set('x'), set('y')], rack: []);
    final after = GameState(board: [set('y'), set('n1'), set('n2')], rack: []);
    expect(solveSetLabels(before, after), {
      'x': 'Set 1',
      'y': 'Set 2',
      'n1': 'New set 1',
      'n2': 'New set 2',
    });
  });

  test('SolutionStep.fromJson round-trips the backend payload', () {
    final json = {
      'stepIndex': 0,
      'type': 'FORM_NEW_SET',
      'sourceSetId': null,
      'targetSetId': 'n1',
      'tiles': [
        {'id': 'r1', 'color': 'RED', 'value': 1},
      ],
      'description': 'Form a set',
    };
    final step = SolutionStep.fromJson(json);
    expect(step.type, SolutionStepType.formNewSet);
    expect(step.tiles.single.id, 'r1');
    expect(step.toJson(), json);
  });
}

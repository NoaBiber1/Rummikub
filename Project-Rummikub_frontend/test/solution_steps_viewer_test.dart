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

/// The caption right under the tile drawn by [tile], or null without one.
String? _captionUnder(WidgetTester tester, Element tile) {
  final box = tester.getRect(find.byWidget(tile.widget));
  for (final caption in ['Rack', 'Set 1', 'Set 2', 'Table']) {
    for (final element in find.text(caption).evaluate()) {
      final at = tester.getRect(find.byWidget(element.widget));
      if ((at.center.dx - box.center.dx).abs() < 1 &&
          at.top >= box.bottom &&
          at.top - box.bottom < 8) {
        return caption;
      }
    }
  }
  return null;
}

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

  group('each step can be followed by eye (SCRUM-145)', () {
    // Per tile of step [n]: its id and the caption under it, if any.
    List<(String, String?)> shown(WidgetTester tester, int n) {
      final row = find.byKey(ValueKey('step-$n'));
      return [
        for (final element in find
            .descendant(of: row, matching: find.byType(TileView))
            .evaluate())
          (
            (element.widget as TileView).tile.id,
            _captionUnder(tester, element),
          ),
      ];
    }

    Future<void> pump(WidgetTester tester, GameState before, GameState after,
        List<SolutionStep> steps) {
      return tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SolutionStepsViewer(
            steps: steps,
            before: before,
            after: after,
            setLabels: solveSetLabels(before, after),
          ),
        ),
      ));
    }

    SolutionStep step(int i, SolutionStepType type, List<Tile> tiles,
            {String? source, String? target}) =>
        SolutionStep(
          stepIndex: i,
          type: type,
          sourceSetId: source,
          targetSetId: target,
          tiles: tiles,
          description: 'step $i',
        );

    testWidgets('every moving tile says if it is from the rack or which set',
        (tester) async {
      final tens = TileSet(id: 'tens', type: 'GROUP', tiles: [
        _t('k10', 'BLACK', 10),
        _t('b10', 'BLUE', 10),
        _t('r10', 'RED', 10),
      ]);
      final run = [for (var v = 8; v <= 12; v++) _t('B$v', 'BLUE', v)];
      final b6 = _t('b6', 'BLUE', 6), b7 = _t('b7', 'BLUE', 7);
      final b9 = _t('b9', 'BLUE', 9);
      final made = [b6, b7, run[0], run[1]];
      await pump(
        tester,
        GameState(
          board: [tens, TileSet(id: 'run', type: 'RUN', tiles: run)],
          rack: [b9, b6, b7],
        ),
        GameState(board: [
          tens,
          TileSet(id: 'run', type: 'RUN', tiles: [b9, ...run.skip(2)]),
          TileSet(id: 'new', type: 'RUN', tiles: made),
        ], rack: const []),
        [
          step(0, SolutionStepType.formNewSet, made, target: 'new'),
          step(1, SolutionStepType.placeFromRack, [b9], target: 'run'),
        ],
      );

      expect(shown(tester, 1), [
        ('b6', 'Rack'),
        ('b7', 'Rack'),
        ('B8', 'Set 2'),
        ('B9', 'Set 2'),
      ]);
      expect(shown(tester, 2), [
        ('b9', 'Rack'),
        ('B10', null),
        ('B11', null),
        ('B12', null),
      ]);
    });

    testWidgets('a step shows its set as it looks then, not at the end',
        (tester) async {
      final run = [for (var v = 1; v <= 3; v++) _t('r$v', 'RED', v)];
      final r4 = _t('r4', 'RED', 4);
      final b1 = _t('b1', 'BLUE', 1), k1 = _t('k1', 'BLACK', 1);
      final ones = [run[0], b1, k1];
      await pump(
        tester,
        GameState(
          board: [TileSet(id: 'run', type: 'RUN', tiles: run)],
          rack: [r4, b1, k1],
        ),
        GameState(board: [
          TileSet(id: 'run', type: 'RUN', tiles: [run[1], run[2], r4]),
          TileSet(id: 'ones', type: 'GROUP', tiles: ones),
        ], rack: const []),
        [
          step(0, SolutionStepType.placeFromRack, [r4], target: 'run'),
          step(1, SolutionStepType.formNewSet, ones, target: 'ones'),
        ],
      );

      // The red 1 is still in the run in step 1; step 2 takes it.
      expect(shown(tester, 1),
          [('r1', null), ('r2', null), ('r3', null), ('r4', 'Rack')]);
      expect(
          shown(tester, 2), [('r1', 'Set 1'), ('b1', 'Rack'), ('k1', 'Rack')]);
    });

    testWidgets('a joker fills the gap of a run that is not finished yet',
        (tester) async {
      final joker = _t('j', 'JOKER', 0);
      final r5 = _t('r5', 'RED', 5), r7 = _t('r7', 'RED', 7);
      final r8 = _t('r8', 'RED', 8), r9 = _t('r9', 'RED', 9);
      final fours = [
        for (final c in ['RED', 'BLUE', 'BLACK', 'YELLOW']) _t('${c}4', c, 4),
      ];
      await pump(
        tester,
        GameState(board: [
          TileSet(id: 'run', type: 'RUN', tiles: [r5, joker, r7]),
          TileSet(id: 'fours', type: 'GROUP', tiles: fours),
        ], rack: [
          r8,
          r9
        ]),
        GameState(board: [
          TileSet(
              id: 'run', type: 'RUN', tiles: [fours[0], r5, joker, r7, r8, r9]),
          TileSet(id: 'fours', type: 'GROUP', tiles: fours.sublist(1)),
        ], rack: const []),
        [
          step(0, SolutionStepType.moveBetweenSets, [fours[0]],
              source: 'fours', target: 'run'),
          step(1, SolutionStepType.placeFromRack, [r8, r9], target: 'run'),
        ],
      );

      expect(shown(tester, 1),
          [('RED4', 'Set 2'), ('r5', null), ('j', null), ('r7', null)]);
      expect(shown(tester, 2).map((tile) => tile.$1),
          ['RED4', 'r5', 'j', 'r7', 'r8', 'r9']);
    });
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

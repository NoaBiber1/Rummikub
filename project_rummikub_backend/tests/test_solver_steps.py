import random
from itertools import permutations

from fastapi.testclient import TestClient

from conftest import AUTH
from main import app
from models import GameState, Set, SetType, StepType, Tile, TileColor
from solution_steps import compute_solution_steps
from solver import solve_rummikub


def t(tile_id: str, color: str, value: int) -> Tile:
    return Tile(id=tile_id, color=TileColor(color), value=value)


def s(set_id: str, kind: str, *tiles: Tile) -> Set:
    return Set(id=set_id, type=SetType(kind), tiles=list(tiles))


def replay(board: list[Set], rack: list[Tile], steps) -> dict[str, set[str]]:
    """Apply the steps to the starting state; return set id -> tile ids."""
    sets = {x.id: {tile.id for tile in x.tiles} for x in board}
    rack_ids = {tile.id for tile in rack}
    pool: dict[str, set[str]] = {}  # tiles lifted off a disbanded set, by set id
    for index, step in enumerate(steps):
        assert step.stepIndex == index
        ids = {tile.id for tile in step.tiles}
        if step.type == StepType.DISBAND_SET:
            assert sets.pop(step.sourceSetId) == ids
            pool[step.sourceSetId] = ids
        elif step.type == StepType.PLACE_FROM_RACK:
            assert ids <= rack_ids
            rack_ids -= ids
            sets[step.targetSetId] |= ids
        elif step.type == StepType.MOVE_BETWEEN_SETS:
            if step.sourceSetId in pool:
                assert ids <= pool[step.sourceSetId]
                pool[step.sourceSetId] -= ids
            else:
                assert ids <= sets[step.sourceSetId]
                sets[step.sourceSetId] -= ids
            sets[step.targetSetId] |= ids
        else:
            assert step.type == StepType.FORM_NEW_SET and step.targetSetId not in sets
            for source in [rack_ids, *pool.values(), *sets.values()]:
                source -= ids & source
            sets[step.targetSetId] = set(ids)
        assert step.description
    return {k: v for k, v in sets.items() if v}


def assert_replays_to(board, rack, final_board):
    steps = compute_solution_steps(board, rack, final_board)
    assert replay(board, rack, steps) == {x.id: {tile.id for tile in x.tiles} for x in final_board}
    return steps


def test_no_change_gives_no_steps():
    board = [s("a", "RUN", t("r1", "RED", 1), t("r2", "RED", 2), t("r3", "RED", 3))]
    assert compute_solution_steps(board, [t("y9", "YELLOW", 9)], board) == []


def test_rack_tile_extends_a_set():
    board = [s("a", "RUN", t("r1", "RED", 1), t("r2", "RED", 2), t("r3", "RED", 3))]
    rack = [t("r4", "RED", 4), t("y9", "YELLOW", 9)]
    final = [s("a", "RUN", *board[0].tiles, rack[0])]

    steps = assert_replays_to(board, rack, final)

    assert [x.type for x in steps] == [StepType.PLACE_FROM_RACK]
    assert steps[0].sourceSetId is None and steps[0].targetSetId == "a"
    assert [tile.id for tile in steps[0].tiles] == ["r4"]
    assert "Red 4" in steps[0].description


def test_borrowing_a_tile_between_sets():
    # The blue 5 moves from the run onto the group of 5s.
    run = s("run", "RUN", *(t(f"b{i}", "BLUE", i) for i in range(1, 6)))
    group = s("grp", "GROUP", t("r5", "RED", 5), t("k5", "BLACK", 5), t("y5", "YELLOW", 5))
    final = [
        s("run", "RUN", *run.tiles[:4]),
        s("grp", "GROUP", *group.tiles, run.tiles[4]),
    ]
    steps = assert_replays_to([run, group], [], final)
    assert [x.type for x in steps] == [StepType.MOVE_BETWEEN_SETS]
    assert steps[0].sourceSetId == "run" and steps[0].targetSetId == "grp"


def test_pure_restructuring_has_no_rack_placement():
    # Split one 6-run into two 3-runs: disband the old set, form two new ones.
    run = s("six", "RUN", *(t(f"r{i}", "RED", i) for i in range(1, 7)))
    final = [
        s("n1", "RUN", *run.tiles[:3]),
        s("n2", "RUN", *run.tiles[3:]),
    ]
    steps = assert_replays_to([run], [], final)
    assert [x.type for x in steps] == [
        StepType.DISBAND_SET,
        StepType.FORM_NEW_SET,
        StepType.FORM_NEW_SET,
    ]


def test_new_set_from_rack_and_board_tiles():
    run = s("run", "RUN", *(t(f"b{i}", "BLUE", i) for i in range(4, 8)))
    rack = [t("r7", "RED", 7), t("k7", "BLACK", 7)]
    final = [
        s("run", "RUN", *run.tiles[:3]),
        s("new", "GROUP", run.tiles[3], *rack),
    ]
    steps = assert_replays_to([run], rack, final)
    assert [x.type for x in steps] == [StepType.FORM_NEW_SET]
    assert {tile.id for tile in steps[0].tiles} == {"b7", "r7", "k7"}
    assert "your rack" in steps[0].description


def test_one_step_per_source_when_extending_a_set():
    a = s("a", "RUN", t("r1", "RED", 1), t("r2", "RED", 2), t("r3", "RED", 3))
    donor = s("d", "RUN", *(t(f"r{i}", "RED", i) for i in range(4, 9)))
    rack = [t("j", "JOKER", 0)]
    final = [
        s("a", "RUN", *a.tiles, donor.tiles[0], donor.tiles[1], rack[0]),
        s("d", "RUN", *donor.tiles[2:]),
    ]
    steps = assert_replays_to([a, donor], rack, final)
    assert [(x.type, x.sourceSetId) for x in steps] == [
        (StepType.MOVE_BETWEEN_SETS, "d"),
        (StepType.PLACE_FROM_RACK, None),
    ]


def test_steps_for_a_real_solver_result():
    board = [
        s("reds", "RUN", t("r7", "RED", 7), t("r8", "RED", 8), t("r9", "RED", 9)),
        s("fives", "GROUP", t("b5", "BLUE", 5), t("k5", "BLACK", 5), t("y5", "YELLOW", 5)),
    ]
    rack = [t("r10", "RED", 10), t("r5", "RED", 5), t("y2", "YELLOW", 2)]

    moves, timed_out = solve_rummikub(GameState(board=board, rack=rack))

    assert timed_out is False

    assert moves[0].tiles_used_from_rack == 2
    assert len(moves) > 1
    # Every move has its own board, and its steps lead to that board.
    for move in moves:
        steps = assert_replays_to(board, rack, move.board)
        placed = {tile.id for x in steps if x.type == StepType.PLACE_FROM_RACK for tile in x.tiles}
        assert len(placed) <= move.tiles_used_from_rack


def test_solve_route_includes_steps():
    payload = {
        "board": [{"id": "a", "type": "RUN", "tiles": [
            {"id": "r7", "color": "RED", "value": 7},
            {"id": "r8", "color": "RED", "value": 8},
            {"id": "r9", "color": "RED", "value": 9}]}],
        "rack": [{"id": "r10", "color": "RED", "value": 10}],
    }
    body = TestClient(app, headers=AUTH).post("/solve", json=payload).json()
    steps = body["moves"][0]["solution_steps"]
    assert [x["type"] for x in steps] == ["PLACE_FROM_RACK"]
    assert steps[0]["stepIndex"] == 0 and steps[0]["targetSetId"] == "a"


# --- the order of the steps (SCRUM-145) -----------------------------------------


def is_legal(tiles: list[Tile]) -> bool:
    """A run or a group, whatever order the tiles are listed in."""
    if len(tiles) < 3:
        return False
    jokers = sum(tile.color == TileColor.JOKER for tile in tiles)
    naturals = [tile for tile in tiles if tile.color != TileColor.JOKER]
    values = sorted(tile.value for tile in naturals)
    colors = {tile.color for tile in naturals}
    group = len(set(values)) <= 1 and len(colors) == len(naturals) and len(tiles) <= 4
    run = (
        len(colors) <= 1
        and len(set(values)) == len(values)
        and len(tiles) <= 13
        and (not values or values[-1] - values[0] + 1 - len(values) <= jokers)
    )
    return group or run


def bad_adds(board: list[Set], steps) -> int | None:
    """How many steps add tiles to a set and leave it not legal.

    None when a step uses tiles of a set that is only broken up later.
    """
    sets = {x.id: {tile.id: tile for tile in x.tiles} for x in board}
    broken_up_later = {x.sourceSetId for x in steps if x.type == StepType.DISBAND_SET}
    loose: dict[str, Tile] = {}
    count = 0
    for step in steps:
        if step.type == StepType.DISBAND_SET:
            broken_up_later.discard(step.sourceSetId)
            loose.update(sets.pop(step.sourceSetId))
            continue
        for tile in step.tiles:
            loose.pop(tile.id, None)
            for set_id, tiles in sets.items():
                if tiles.pop(tile.id, None) and set_id in broken_up_later:
                    return None
        target = sets.setdefault(step.targetSetId, {})
        target.update((tile.id, tile) for tile in step.tiles)
        count += not is_legal(list(target.values()))
    return count


def test_a_run_is_split_before_its_second_copy_is_added():
    # The example of SCRUM-145: adding the rack's blue 9 first would leave a
    # run with two blue 9s.
    tens = s("tens", "GROUP", t("r10", "RED", 10), t("k10", "BLACK", 10), t("b10", "BLUE", 10))
    run = s("run", "RUN", *(t(f"B{i}", "BLUE", i) for i in range(8, 13)))
    b6, b7, b9 = (t(f"b{i}", "BLUE", i) for i in (6, 7, 9))
    rack = [t("r7", "RED", 7), b9, t("r13", "RED", 13), b6, t("k8", "BLACK", 8), b7]
    final = [
        tens,
        s("run", "RUN", b9, *run.tiles[2:]),
        s("new", "RUN", b6, b7, *run.tiles[:2]),
    ]

    steps = assert_replays_to([tens, run], rack, final)

    assert [x.type for x in steps] == [StepType.FORM_NEW_SET, StepType.PLACE_FROM_RACK]
    assert steps[0].description == (
        "Form a new run with Blue 6, Blue 7 from your rack and Blue 8, Blue 9 from "
        "the run [Blue 8, Blue 9, Blue 10, Blue 11, Blue 12]"
    )
    # The run is named as it looks now, without the tiles that left it.
    assert steps[1].description == (
        "Place Blue 9 from your rack onto the run [Blue 10, Blue 11, Blue 12]"
    )


def test_a_run_is_extended_before_a_tile_it_needs_is_taken():
    # Taking the red 1 first would leave a run of two tiles.
    run = s("run", "RUN", *(t(f"r{i}", "RED", i) for i in range(1, 4)))
    rack = [t("r4", "RED", 4), t("b1", "BLUE", 1), t("k1", "BLACK", 1)]
    final = [
        s("run", "RUN", *run.tiles[1:], rack[0]),
        s("ones", "GROUP", run.tiles[0], *rack[1:]),
    ]
    steps = assert_replays_to([run], rack, final)
    assert [x.type for x in steps] == [StepType.PLACE_FROM_RACK, StepType.FORM_NEW_SET]
    assert "from the run [Red 1, Red 2, Red 3, Red 4]" in steps[1].description


def test_a_set_is_broken_up_right_before_its_tiles_are_used():
    threes = s("threes", "GROUP", *(t(f"{c}3", c, 3) for c in ("RED", "BLUE", "BLACK")))
    nines = s("nines", "GROUP", *(t(f"{c}9", c, 9) for c in ("RED", "BLUE", "BLACK")))
    runs = [
        s(f"{c}{low}", "RUN", *(t(f"{c}{i}", c, i) for i in range(low, low + 3)))
        for low in (4, 10)
        for c in ("RED", "BLUE", "BLACK")
    ]
    final = [
        s(run.id, "RUN", (threes if i < 3 else nines).tiles[i % 3], *run.tiles)
        for i, run in enumerate(runs)
    ]
    steps = assert_replays_to([threes, nines, *runs], [], final)
    # One set is finished before the other is touched.
    assert [x.sourceSetId for x in steps] == ["threes"] * 4 + ["nines"] * 4
    assert [i for i, x in enumerate(steps) if x.type == StepType.DISBAND_SET] == [0, 4]
    assert "from the broken-up group" in steps[1].description


def test_no_avoidable_illegal_set_on_random_positions():
    """On solver answers, no other order of the same steps has fewer steps
    that leave their set illegal. Checked against every order."""
    from test_solve_moves import _random_state

    rng = random.Random(145)
    checked = 0
    for number in range(60):
        state = _random_state(rng, rng.randint(2, 6), rng.randint(4, 14), joker_chance=0.1)
        for move in solve_rummikub(state)[0]:
            steps = assert_replays_to(state.board, state.rack, move.board)
            count = bad_adds(state.board, steps)
            assert count is not None, number
            checked += 1
            if count > 0:  # then it has to be unavoidable
                assert len(steps) <= 8, f"{number}: too many orders to compare"
                others = (bad_adds(state.board, order) for order in permutations(steps))
                assert count == min(x for x in others if x is not None), number
    assert checked > 100

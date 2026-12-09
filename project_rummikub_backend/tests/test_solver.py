"""``solve_rummikub``: the agent's moves as physical tiles.

The agent's own tests (in ``agent/greedy``) show that it finds the best moves.
These tests are about the boundary: tile ids, set ids, the order of the moves,
their counts and value sums, and the checks on every converted move.
"""

import logging
import random
from collections import Counter

import solver
from models import GameState, Move, Set, SetType, Tile, TileColor
from validator import validate_board

RED, BLUE, BLACK, YELLOW, JOKER = (
    TileColor.RED,
    TileColor.BLUE,
    TileColor.BLACK,
    TileColor.YELLOW,
    TileColor.JOKER,
)
JOKER_VALUE = 30


def _tile(tile_id: str, color: TileColor, value: int) -> Tile:
    return Tile(id=tile_id, color=color, value=value)


def _joker(tile_id: str) -> Tile:
    return Tile(id=tile_id, color=JOKER, value=0)


def _run(set_id: str, *tiles: Tile) -> Set:
    return Set(id=set_id, type=SetType.RUN, tiles=list(tiles))


def _group(set_id: str, *tiles: Tile) -> Set:
    return Set(id=set_id, type=SetType.GROUP, tiles=list(tiles))


def _labels(rummikub_set: Set) -> list[str]:
    return [f"{tile.color.value}{tile.value}" for tile in rummikub_set.tiles]


def _ids(tiles: list[Tile]) -> list[str]:
    return [tile.id for tile in tiles]


def _solve(state: GameState, first_meld: bool = False) -> list[Move]:
    """The moves for a state. The time limit is far away for these small states."""
    moves, timed_out = solver.solve_rummikub(state, first_meld=first_meld)
    assert timed_out is False
    return moves


def _played_tiles(state: GameState, move: Move) -> list[Tile]:
    """The rack tiles a move plays, in rack order."""
    kept = set(_ids(move.remaining_rack))
    return [tile for tile in state.rack if tile.id not in kept]


def _assert_legal_moves(state: GameState, moves: list[Move]) -> None:
    """What every answer must satisfy: each move legal, the list ranked and numbered."""
    assert len(moves) <= 5
    assert [move.id for move in moves] == list(range(1, len(moves) + 1))

    board_in = [tile.id for rummikub_set in state.board for tile in rummikub_set.tiles]
    rack_in = _ids(state.rack)
    for move in moves:
        is_valid, message = validate_board(move.board)
        assert is_valid, message

        board_out = [tile.id for rummikub_set in move.board for tile in rummikub_set.tiles]
        rack_out = _ids(move.remaining_rack)
        # Every board tile is still on the board, nothing appears twice,
        # nothing is invented, and the rack only shrinks, keeping its order.
        assert Counter(board_in) <= Counter(board_out)
        assert Counter(board_in + rack_in) == Counter(board_out + rack_out)
        assert rack_out == [tile_id for tile_id in rack_in if tile_id in set(rack_out)]

        played = _played_tiles(state, move)
        assert move.tiles_used_from_rack == len(played) > 0
        assert move.value_sum == sum(JOKER_VALUE if tile.color == JOKER else tile.value for tile in played)

    # Best first: more tiles, then a higher value sum.
    scores = [(move.tiles_used_from_rack, move.value_sum) for move in moves]
    assert scores == sorted(scores, reverse=True)
    # No two moves play the same tiles.
    played_kinds = [
        frozenset(Counter((tile.color, tile.value) for tile in _played_tiles(state, move)).items())
        for move in moves
    ]
    assert len(set(played_kinds)) == len(played_kinds)


def test_tiles_are_converted_by_colour_name():
    assert solver._agent_tile(_tile("a", RED, 5)) == (5, "red")
    assert solver._agent_tile(_tile("b", YELLOW, 13)) == (13, "yellow")
    assert solver._agent_tile(_tile("c", BLUE, 1)) == (1, "blue")
    assert solver._agent_tile(_tile("d", BLACK, 7)) == (7, "black")
    assert solver._agent_tile(_joker("e")) == "J"


def test_moves_are_ranked_with_ids_counts_and_value_sums():
    state = GameState(
        board=[],
        rack=[_tile("r5", RED, 5), _tile("r6", RED, 6), _tile("r7", RED, 7), _tile("r8", RED, 8)],
    )

    moves = _solve(state)

    _assert_legal_moves(state, moves)
    assert [move.id for move in moves] == [1, 2, 3]
    assert [(move.tiles_used_from_rack, move.value_sum) for move in moves] == [(4, 26), (3, 21), (3, 18)]
    assert [_ids(move.remaining_rack) for move in moves] == [[], ["r5"], ["r8"]]
    # Every move has its own board.
    assert [[_ids(rummikub_set.tiles) for rummikub_set in move.board] for move in moves] == [
        [["r5", "r6", "r7", "r8"]],
        [["r6", "r7", "r8"]],
        [["r5", "r6", "r7"]],
    ]


def test_extends_a_run_and_keeps_its_id():
    state = GameState(
        board=[_run("reds", _tile("r7", RED, 7), _tile("r8", RED, 8), _tile("r9", RED, 9))],
        rack=[_tile("r10", RED, 10), _tile("b2", BLUE, 2)],
    )

    moves = _solve(state)

    _assert_legal_moves(state, moves)
    assert len(moves) == 1
    assert moves[0].tiles_used_from_rack == 1
    assert moves[0].value_sum == 10
    assert _ids(moves[0].remaining_rack) == ["b2"]
    (run,) = moves[0].board
    assert run.id == "reds"
    assert _labels(run) == ["RED7", "RED8", "RED9", "RED10"]


def test_completes_a_group_from_the_rack():
    state = GameState(
        board=[_group("fours", _tile("k4", BLACK, 4), _tile("b4", BLUE, 4), _tile("r4", RED, 4))],
        rack=[_tile("y4", YELLOW, 4)],
    )

    moves = _solve(state)

    _assert_legal_moves(state, moves)
    (group,) = moves[0].board
    assert group.id == "fours"
    assert group.type == SetType.GROUP
    assert len(group.tiles) == 4


def test_sets_the_move_does_not_need_come_back_as_they_were():
    # The agent searches on loose tiles and would lay these three runs out as
    # three groups of four with the yellow tiles. It is given the table's
    # sets, so the runs stay and the yellow tiles form a run of their own.
    board = [
        _run(f"{color.value}-run", *(_tile(f"{color.value}{value}", color, value) for value in (1, 2, 3)))
        for color in (RED, BLUE, BLACK)
    ]
    state = GameState(board=board, rack=[_tile(f"y{value}", YELLOW, value) for value in (1, 2, 3)])

    moves = _solve(state)

    _assert_legal_moves(state, moves)
    assert moves[0].tiles_used_from_rack == 3
    assert moves[0].board[:3] == board
    assert _ids(moves[0].board[3].tiles) == ["y1", "y2", "y3"]


def test_a_set_the_move_leaves_alone_comes_back_as_it_was():
    # The agent would list this group as red, blue, black. The move does not
    # touch it, so it comes back with its id and in the order it was given.
    fours = _group("fours", _tile("k4", BLACK, 4), _tile("b4", BLUE, 4), _tile("r4", RED, 4))
    reds = _run("reds", _tile("r7", RED, 7), _tile("r8", RED, 8), _tile("r9", RED, 9))
    state = GameState(board=[fours, reds], rack=[_tile("r10", RED, 10)])

    moves = _solve(state)

    _assert_legal_moves(state, moves)
    assert moves[0].board[0] == fours
    assert moves[0].board[1].id == "reds"
    assert _ids(moves[0].board[1].tiles) == ["r7", "r8", "r9", "r10"]


def test_lays_down_a_new_run_from_the_rack_alone():
    state = GameState(
        board=[],
        rack=[_tile("r1", RED, 1), _tile("r2", RED, 2), _tile("r3", RED, 3), _tile("b9", BLUE, 9)],
    )

    moves = _solve(state)

    _assert_legal_moves(state, moves)
    assert moves[0].tiles_used_from_rack == 3
    assert _ids(moves[0].remaining_rack) == ["b9"]


def test_of_two_equal_rack_tiles_the_first_is_played():
    state = GameState(
        board=[],
        rack=[_tile("r5a", RED, 5), _tile("r5b", RED, 5), _tile("r6", RED, 6), _tile("r7", RED, 7)],
    )

    moves = _solve(state)

    _assert_legal_moves(state, moves)
    assert len(moves) == 1
    assert _ids(moves[0].remaining_rack) == ["r5b"]


def test_joker_fills_the_gap_in_a_new_run():
    state = GameState(board=[], rack=[_tile("r5", RED, 5), _joker("j1"), _tile("r7", RED, 7)])

    moves = _solve(state)

    _assert_legal_moves(state, moves)
    assert moves[0].tiles_used_from_rack == 3
    assert moves[0].value_sum == 5 + JOKER_VALUE + 7
    (run,) = moves[0].board
    assert run.type == SetType.RUN
    assert _ids(run.tiles) == ["r5", "j1", "r7"]


def test_rack_joker_bridges_a_gap_to_extend_a_board_run():
    state = GameState(
        board=[_run("yellows", _tile("y4", YELLOW, 4), _tile("y5", YELLOW, 5), _tile("y6", YELLOW, 6))],
        rack=[_tile("y8", YELLOW, 8), _joker("j1")],
    )

    moves = _solve(state)

    _assert_legal_moves(state, moves)
    assert moves[0].tiles_used_from_rack == 2
    (run,) = moves[0].board
    assert run.id == "yellows"
    assert _ids(run.tiles) == ["y4", "y5", "y6", "j1", "y8"]


def test_takes_a_tile_from_a_group_and_leaves_the_other_set_alone():
    blacks = _run("blacks", _tile("k6", BLACK, 6), _tile("k7", BLACK, 7), _tile("k8", BLACK, 8))
    state = GameState(
        board=[
            _group("fives", _tile("r5", RED, 5), _tile("b5", BLUE, 5), _tile("k5", BLACK, 5), _tile("y5", YELLOW, 5)),
            blacks,
        ],
        rack=[_tile("k3", BLACK, 3), _tile("k4", BLACK, 4)],
    )

    moves = _solve(state)

    _assert_legal_moves(state, moves)
    assert moves[0].tiles_used_from_rack == 2
    # K3 and K4 need the black 5 of the group. The black run is not needed,
    # so it comes back as it was; the group keeps its id with three tiles;
    # K3-K4-K5 is a new set.
    fives, same_blacks, new_run = moves[0].board
    assert same_blacks == blacks
    assert fives.id == "fives"
    assert sorted(_labels(fives)) == ["BLUE5", "RED5", "YELLOW5"]
    assert new_run.id not in ("fives", "blacks")
    assert _ids(new_run.tiles) == ["k3", "k4", "k5"]


def test_rearranges_the_whole_board_when_needed():
    groups = [
        _group(f"g{value}", _tile(f"r{value}", RED, value), _tile(f"b{value}", BLUE, value), _tile(f"k{value}", BLACK, value))
        for value in (1, 2, 3)
    ]
    state = GameState(board=groups, rack=[_tile("r4", RED, 4), _tile("b4", BLUE, 4)])

    moves = _solve(state)

    _assert_legal_moves(state, moves)
    # The only way to place R4 and B4 is to turn the three groups into runs.
    assert moves[0].tiles_used_from_rack == 2
    assert all(rummikub_set.type == SetType.RUN for rummikub_set in moves[0].board)
    assert sorted(_labels(rummikub_set)[0] for rummikub_set in moves[0].board) == ["BLACK1", "BLUE1", "RED1"]


def test_long_run_comes_back_as_one_run():
    reds = [_tile(f"r{value}", RED, value) for value in range(1, 10)]
    state = GameState(board=[_run("long", *reds)], rack=[_tile("r10", RED, 10)])

    moves = _solve(state)

    _assert_legal_moves(state, moves)
    (run,) = moves[0].board
    assert run.id == "long"
    assert [tile.value for tile in run.tiles] == list(range(1, 11))


def test_points_decide_between_moves_of_equal_size():
    # One joker, two runs it could complete: the higher one sheds more points.
    state = GameState(
        board=[],
        rack=[_tile("r1", RED, 1), _tile("r2", RED, 2), _tile("k12", BLACK, 12), _tile("k13", BLACK, 13), _joker("j1")],
    )

    moves = _solve(state)

    _assert_legal_moves(state, moves)
    assert [(move.tiles_used_from_rack, move.value_sum) for move in moves] == [(3, 55), (3, 33)]
    assert _ids(moves[0].remaining_rack) == ["r1", "r2"]
    assert _ids(moves[1].remaining_rack) == ["k12", "k13"]


def test_no_possible_move_returns_no_moves():
    board = [_run("reds", _tile("r1", RED, 1), _tile("r2", RED, 2), _tile("r3", RED, 3))]
    state = GameState(board=board, rack=[_tile("b9", BLUE, 9)])

    assert _solve(state) == []


def test_empty_rack_returns_no_moves():
    board = [_group("fives", _tile("r5", RED, 5), _tile("b5", BLUE, 5), _tile("k5", BLACK, 5))]

    assert _solve(GameState(board=board, rack=[])) == []
    assert _solve(GameState(board=[], rack=[])) == []


def test_joker_on_the_board_is_not_taken_for_a_new_set():
    # The run needs its joker; K9 and K10 cannot borrow it.
    board = [_run("reds", _tile("r4", RED, 4), _joker("j1"), _tile("r6", RED, 6))]
    state = GameState(board=board, rack=[_tile("k9", BLACK, 9), _tile("k10", BLACK, 10)])

    assert _solve(state) == []


def test_running_out_of_time_is_reported_and_is_not_the_same_as_no_move(monkeypatch):
    import rummikub_greedy

    playable = GameState(
        board=[_run("reds", _tile("r7", RED, 7), _tile("r8", RED, 8), _tile("r9", RED, 9))],
        rack=[_tile("r10", RED, 10), _tile("r11", RED, 11), _tile("r12", RED, 12)],
    )
    not_playable = GameState(board=playable.board, rack=[_tile("b2", BLUE, 2)])

    # No move, and the search finished: there really is none.
    assert solver.solve_rummikub(not_playable) == ([], False)

    # The agent's whole limit is its reserve, so no solve gets any time.
    monkeypatch.setattr(rummikub_greedy, "TIME_LIMIT_SECONDS", rummikub_greedy.RESERVED_SECONDS)
    # No move, but only because time ran out: this state has one.
    assert solver.solve_rummikub(playable) == ([], True)
    assert solver.solve_rummikub(playable, first_meld=True) == ([], True)


def test_moves_found_before_time_ran_out_are_returned_with_the_flag(monkeypatch):
    state = GameState(
        board=[],
        rack=[_tile("r5", RED, 5), _tile("r6", RED, 6), _tile("r7", RED, 7), _tile("r8", RED, 8)],
    )
    get_move = solver.get_move

    def only_the_first_move_in_time(*arguments):
        answer, _ = get_move(*arguments)
        return answer[:1], True

    monkeypatch.setattr(solver, "get_move", only_the_first_move_in_time)

    moves, timed_out = solver.solve_rummikub(state)

    assert timed_out is True
    assert [(move.id, move.tiles_used_from_rack, move.value_sum) for move in moves] == [(1, 4, 26)]
    _assert_legal_moves(state, moves)


def test_a_board_the_agent_rejects_returns_no_moves(caplog):
    # Not reachable through /solve (the route validates first): a 2-tile set
    # whose BLUE7 fits no legal set, so the board cannot be split into sets.
    board = [Set(id="broken", type=SetType.INVALID, tiles=[_tile("r1", RED, 1), _tile("b7", BLUE, 7)])]
    state = GameState(board=board, rack=[_tile("r2", RED, 2), _tile("r3", RED, 3)])

    with caplog.at_level(logging.WARNING, logger="solver"):
        answer = solver.solve_rummikub(state)

    # The agent refused the state; that is not a time-out.
    assert answer == ([], False)
    assert "rejected the game state" in caplog.text


def test_a_move_that_loses_a_tile_is_not_returned(monkeypatch, caplog):
    monkeypatch.setattr(solver, "_build_board", lambda original_sets, played_tiles, agent_sets: [])
    board = [_run("reds", _tile("r7", RED, 7), _tile("r8", RED, 8), _tile("r9", RED, 9))]
    state = GameState(board=board, rack=[_tile("r10", RED, 10)])

    with caplog.at_level(logging.ERROR, logger="solver"):
        moves = _solve(state)

    assert moves == []
    assert "tile ids are not conserved" in caplog.text


def test_a_move_with_an_illegal_set_is_not_returned(monkeypatch, caplog):
    # The conversion keeps every tile but lays the run down backwards.
    build_board = solver._build_board

    def backwards(original_sets, played_tiles, agent_sets):
        board = build_board(original_sets, played_tiles, agent_sets)
        board[0].tiles.reverse()
        return board

    monkeypatch.setattr(solver, "_build_board", backwards)
    board = [_run("reds", _tile("r7", RED, 7), _tile("r8", RED, 8), _tile("r9", RED, 9))]
    state = GameState(board=board, rack=[_tile("r10", RED, 10)])

    with caplog.at_level(logging.ERROR, logger="solver"):
        moves = _solve(state)

    assert moves == []
    assert "is not a valid RUN" in caplog.text


def test_ids_stay_1_2_3_when_a_move_is_dropped(monkeypatch):
    state = GameState(
        board=[],
        rack=[_tile("r5", RED, 5), _tile("r6", RED, 6), _tile("r7", RED, 7), _tile("r8", RED, 8)],
    )
    find_problem = solver._find_problem

    def fail_the_four_tile_move(game_state, move, first_meld):
        if move.tiles_used_from_rack == 4:
            return "made to fail by the test"
        return find_problem(game_state, move, first_meld)

    monkeypatch.setattr(solver, "_find_problem", fail_the_four_tile_move)

    moves = _solve(state)

    assert [(move.id, move.tiles_used_from_rack, move.value_sum) for move in moves] == [(1, 3, 21), (2, 3, 18)]


def _random_state(seed: int, board_pool: int, rack_size: int) -> GameState:
    colors = (RED, BLUE, BLACK, YELLOW)
    deck = [
        _tile(f"{color.value}{value}-{copy}", color, value)
        for color in colors
        for value in range(1, 14)
        for copy in "ab"
    ] + [_joker("joker-a"), _joker("joker-b")]
    random.Random(seed).shuffle(deck)
    # A legal board: what the best move lays down from an empty table.
    board = _solve(GameState(board=[], rack=deck[:board_pool]))[0].board
    on_board = {tile.id for rummikub_set in board for tile in rummikub_set.tiles}
    rest = [tile for tile in deck if tile.id not in on_board]
    return GameState(board=board, rack=rest[:rack_size])


def test_random_states_are_legal_and_give_the_same_answer_twice():
    with_moves = 0
    for seed in range(4):
        state = _random_state(seed, board_pool=45, rack_size=14)

        first = _solve(state)
        second = _solve(state)

        _assert_legal_moves(state, first)
        assert first == second
        with_moves += len(first) > 0
    # A random rack can have no legal move at all, so only some must have one.
    assert with_moves > 0


def _opening_state() -> GameState:
    return GameState(
        board=[_run("reds", _tile("r7", RED, 7), _tile("r8", RED, 8), _tile("r9", RED, 9))],
        rack=[
            _tile("r10", RED, 10),
            _tile("r11", RED, 11),
            _tile("r12", RED, 12),
            _tile("b2", BLUE, 2),
            _tile("r6", RED, 6),
        ],
    )


def test_first_meld_uses_only_the_rack_and_leaves_the_board_alone():
    state = _opening_state()

    moves = _solve(state, first_meld=True)

    _assert_legal_moves(state, moves)
    # R6 would extend the board's run, but an opening may not touch it.
    assert len(moves) == 1
    assert moves[0].tiles_used_from_rack == 3
    assert moves[0].board[0] == state.board[0]
    assert _ids(moves[0].board[1].tiles) == ["r10", "r11", "r12"]
    assert _solve(state)[0].tiles_used_from_rack == 4


def test_first_meld_on_a_board_with_several_sets_leaves_them_as_they_are():
    # The agent's own answer rearranges these three runs into three groups
    # (it gets the board as a flat list). The move must still show the runs.
    board = [
        _run(f"{color.value}-run", *(_tile(f"{color.value}{value}", color, value) for value in (1, 2, 3)))
        for color in (RED, BLUE, BLACK)
    ]
    board.append(_group("nines", _tile("y9", YELLOW, 9), _joker("j1"), _tile("k9", BLACK, 9)))
    rack = [
        _tile("y10", YELLOW, 10),
        _tile("b10", BLUE, 10),
        _tile("k10", BLACK, 10),
        _tile("r11", RED, 11),
        _tile("r12", RED, 12),
        _tile("r13", RED, 13),
        _tile("b4", BLUE, 4),
    ]
    state = GameState(board=board, rack=rack)

    moves = _solve(state, first_meld=True)

    _assert_legal_moves(state, moves)
    assert [(move.tiles_used_from_rack, move.value_sum) for move in moves] == [(6, 66), (3, 36), (3, 30)]
    for move in moves:
        # The sets on the table are unchanged: same ids, same tiles, same order.
        assert move.board[: len(board)] == board
        # The new sets hold exactly the tiles played from the rack.
        new_set_ids = [tile.id for rummikub_set in move.board[len(board):] for tile in rummikub_set.tiles]
        assert sorted(new_set_ids) == sorted(_ids(_played_tiles(state, move)))
    # B4 would extend the blue run, but an opening may not touch the table.
    assert all("b4" in _ids(move.remaining_rack) for move in moves)


def test_first_meld_under_30_points_is_no_move():
    state = GameState(board=[], rack=[_tile("r8", RED, 8), _tile("r9", RED, 9), _tile("r10", RED, 10)])

    assert _solve(state, first_meld=True) == []
    assert _solve(state)[0].tiles_used_from_rack == 3


def test_first_meld_counts_a_joker_as_the_tile_it_replaces():
    state = GameState(board=[], rack=[_tile("r9", RED, 9), _joker("j1"), _tile("r11", RED, 11)])

    moves = _solve(state, first_meld=True)

    assert moves[0].tiles_used_from_rack == 3
    # The meld is worth 9 + 10 + 11 points, but the value sum counts the joker as 30.
    assert moves[0].value_sum == 9 + JOKER_VALUE + 11


def test_first_meld_whose_new_sets_are_not_the_played_tiles_is_not_returned(monkeypatch, caplog):
    # An answer the agent never gives: the played tiles are joined to the
    # board's run, so no set after the board's own tiles holds them.
    from rummikub_greedy import MoveResult

    reds = [(value, "red") for value in range(7, 13)]
    joined = MoveResult(hand=[], action=reds[3:], sBoard=[reds], numOfTails=3, valueSum=33)
    monkeypatch.setattr(solver, "get_move", lambda *arguments: ([joined], False))
    state = GameState(
        board=[_run("reds", _tile("r7", RED, 7), _tile("r8", RED, 8), _tile("r9", RED, 9))],
        rack=[_tile("r10", RED, 10), _tile("r11", RED, 11), _tile("r12", RED, 12)],
    )

    with caplog.at_level(logging.ERROR, logger="solver"):
        moves = _solve(state, first_meld=True)

    assert moves == []
    assert "not exactly the tiles played from the rack" in caplog.text


def test_first_meld_that_changes_a_set_on_the_table_is_not_returned(monkeypatch, caplog):
    # The conversion returns the table's two sets in the other order.
    build_board = solver._build_board

    def swapped(original_sets, played_tiles, agent_sets):
        board = build_board(original_sets, played_tiles, agent_sets)
        return [board[1], board[0]] + board[2:]

    monkeypatch.setattr(solver, "_build_board", swapped)
    state = GameState(
        board=[
            _run("reds", _tile("r1", RED, 1), _tile("r2", RED, 2), _tile("r3", RED, 3)),
            _run("blues", _tile("b1", BLUE, 1), _tile("b2", BLUE, 2), _tile("b3", BLUE, 3)),
        ],
        rack=[_tile("k10", BLACK, 10), _tile("k11", BLACK, 11), _tile("k12", BLACK, 12)],
    )

    with caplog.at_level(logging.ERROR, logger="solver"):
        moves = _solve(state, first_meld=True)

    assert moves == []
    assert "must leave the sets on the table as they are" in caplog.text

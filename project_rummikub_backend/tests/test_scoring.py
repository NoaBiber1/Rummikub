import pytest

from challenge_scoring import challenge_score, count_placed_rack_tiles, rescore_challenge
from models import GameState, Set, SetType, Tile, TileColor


def _tile(tile_id: str, color: str, value: int) -> Tile:
    return Tile(id=tile_id, color=TileColor(color), value=value)


R6, R7, R8, R9, R10 = (_tile(f"r{v}", "RED", v) for v in (6, 7, 8, 9, 10))
Y2 = _tile("y2", "YELLOW", 2)
INITIAL = GameState(board=[Set(id="reds", type=SetType.RUN, tiles=[R7, R8, R9])], rack=[R6, R10, Y2])


def _count(*run_tiles: Tile) -> int:
    return count_placed_rack_tiles(INITIAL, [Set(id="reds", type=SetType.RUN, tiles=list(run_tiles))])


def test_counts_only_the_rack_tiles_placed():
    assert _count(R7, R8, R9) == 0
    assert _count(R7, R8, R9, R10) == 1
    assert _count(R6, R7, R8, R9, R10) == 2


def test_score_is_human_placed_minus_ai_placed():
    assert challenge_score(1, 2) == -1
    assert challenge_score(2, 2) == 0
    assert challenge_score(2, 1) == 1


@pytest.mark.parametrize(
    "tiles",
    [
        (R7, R8, R10),  # not consecutive
        (R8, R9, R10),  # an original board tile (r7) was removed
        (R7, R8, R9, R9),  # duplicate tile
        (R7, R8, R9, _tile("r10", "RED", 11)),  # same id, different tile
        (R7, R8, R9, _tile("zz", "RED", 10)),  # tile that is not in the challenge
    ],
)
def test_illegal_submissions_are_rejected(tiles):
    with pytest.raises(ValueError):
        _count(*tiles)


def test_first_meld_challenge_applies_the_opening_rule():
    extended = [Set(id="reds", type=SetType.RUN, tiles=[R7, R8, R9, R10])]

    assert count_placed_rack_tiles(INITIAL, extended) == 1
    with pytest.raises(ValueError, match="first meld"):
        count_placed_rack_tiles(INITIAL, extended, first_meld=True)
    assert count_placed_rack_tiles(INITIAL, INITIAL.board, first_meld=True) == 0


def _json(state: GameState) -> dict:
    return state.model_dump(mode="json")


def test_rescore_fixes_a_challenge_stored_with_no_move():
    """The challenge QA found in global_arena: stored as 0 with the board unchanged."""
    reds = Set(id="reds", type=SetType.RUN, tiles=[_tile("r4", "RED", 4), _tile("r5", "RED", 5), _tile("r6", "RED", 6)])
    eights = Set(
        id="eights",
        type=SetType.GROUP,
        tiles=[_tile("u8", "BLUE", 8), _tile("k8", "BLACK", 8), _tile("y8", "YELLOW", 8)],
    )
    initial = GameState(board=[reds, eights], rack=[_tile("r3", "RED", 3), _tile("r7", "RED", 7)])
    stored = {"initial_state": _json(initial), "algorithm_score": 0, "algorithm_after_state": _json(initial)}

    fields = rescore_challenge(stored)

    assert fields["algorithm_score"] == 2
    after = GameState.model_validate(fields["algorithm_after_state"])
    assert after.rack == []
    assert count_placed_rack_tiles(initial, after.board) == 2
    assert fields["fingerprint"] == "BLUE:8,BLACK:8,YELLOW:8|RED:4,RED:5,RED:6||RED:3,RED:7"
    assert fields["title"] == "Solver: 2 sets, 2 rack → 2"


def test_rescore_applies_the_first_meld_rule():
    """A 6-point first meld that an old backend, ignoring first_meld, published as 3."""
    initial = GameState(board=[], rack=[_tile("r1", "RED", 1), _tile("r2", "RED", 2), _tile("r3", "RED", 3)])
    stored = {"initial_state": _json(initial), "algorithm_score": 3, "first_meld": True}

    fields = rescore_challenge(stored)

    assert fields["algorithm_score"] == 0
    assert GameState.model_validate(fields["algorithm_after_state"]) == initial
    assert rescore_challenge({**stored, "first_meld": False})["algorithm_score"] == 3


def test_rescore_refuses_an_answer_cut_short_by_the_time_limit(monkeypatch):
    """A partial answer may score too low, so it must never be stored as the algorithm's score."""
    import rummikub_greedy

    initial = GameState(board=[], rack=[_tile("r1", "RED", 1), _tile("r2", "RED", 2), _tile("r3", "RED", 3)])
    stored = {"initial_state": _json(initial), "algorithm_score": 3}
    assert rescore_challenge(stored)["algorithm_score"] == 3

    monkeypatch.setattr(rummikub_greedy, "TIME_LIMIT_SECONDS", rummikub_greedy.RESERVED_SECONDS)
    with pytest.raises(RuntimeError, match="ran out of time"):
        rescore_challenge(stored)

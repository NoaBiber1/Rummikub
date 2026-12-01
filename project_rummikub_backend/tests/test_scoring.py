import pytest

from challenge_scoring import challenge_score, count_placed_rack_tiles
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

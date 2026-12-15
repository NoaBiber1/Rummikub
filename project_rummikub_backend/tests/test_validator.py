import json
from pathlib import Path

import pytest

from models import GameState, Set, SetType, Tile, TileColor
from validator import (
    classify_tiles,
    meld_points,
    validate_board,
    validate_opening,
    validate_tile_counts,
    validate_tile_ids,
)

# The Flutter test/validator_parity_test.dart reads the same file, so both
# validators are held to one set of expected answers.
_FIXTURE = json.loads(
    (Path(__file__).parent / "fixtures" / "validator_cases.json").read_text(encoding="utf-8")
)
_CASES = _FIXTURE["cases"]
_STATE_CASES = _FIXTURE["state_cases"]
_POINTS_CASES = _FIXTURE["points_cases"]
_OPENING_CASES = _FIXTURE["opening_cases"]


def _tiles(names: list[str], id_prefix: str = "t") -> list[Tile]:
    tiles = []
    for index, name in enumerate(names):
        color = name.rstrip("0123456789")
        # A bare JOKER is value 0; JOKER5 is a malformed joker carrying a value.
        value = int(name[len(color):] or 0)
        tiles.append(Tile(id=f"{id_prefix}{index}", color=TileColor(color), value=value))
    return tiles


@pytest.mark.parametrize("case", _CASES, ids=[case["name"] for case in _CASES])
def test_validator_matches_shared_cases(case):
    tiles = _tiles(case["tiles"])

    for declared, expected in case["valid_as"].items():
        board = [Set(id="s", type=SetType(declared), tiles=tiles)]
        is_valid, message = validate_board(board)
        assert is_valid is expected, f"declared {declared}: {message}"
    assert classify_tiles(tiles) == SetType(case["classify"])


@pytest.mark.parametrize("case", _STATE_CASES, ids=[case["name"] for case in _STATE_CASES])
def test_tile_counts_match_shared_cases(case):
    state = GameState(
        board=[
            Set(id=f"s{index}", type=SetType.INVALID, tiles=_tiles(names, f"s{index}t"))
            for index, names in enumerate(case["board"])
        ],
        rack=_tiles(case["rack"], "r"),
    )

    is_valid, message = validate_tile_counts(state)

    assert is_valid is case["valid"], message


@pytest.mark.parametrize("case", _POINTS_CASES, ids=[case["name"] for case in _POINTS_CASES])
def test_meld_points_match_shared_cases(case):
    assert meld_points(_tiles(case["tiles"])) == case["points"]


@pytest.mark.parametrize("case", _OPENING_CASES, ids=[case["name"] for case in _OPENING_CASES])
def test_opening_rule_matches_shared_cases(case):
    # A tile name is its id here, so a set is recognized by its tiles.
    def board(sets):
        return [
            Set(
                id=f"s{index}",
                type=SetType.INVALID,
                tiles=[tile.model_copy(update={"id": name}) for name, tile in zip(names, _tiles(names))],
            )
            for index, names in enumerate(sets)
        ]

    is_valid, message = validate_opening(board(case["before"]), board(case["after"]))

    assert is_valid is case["valid"], message


def test_tile_count_errors_name_the_problem():
    def check(rack: list[str]) -> str:
        is_valid, message = validate_tile_counts(GameState(board=[], rack=_tiles(rack)))
        assert not is_valid
        return message

    assert "3 copies of RED 7" in check(["RED7", "RED7", "RED7"])
    assert "3 jokers" in check(["JOKER", "JOKER", "JOKER"])
    assert "Tile t0" in check(["JOKER4"])


def test_first_failing_set_is_reported():
    good = Set(id="good", type=SetType.RUN, tiles=_tiles(["RED1", "RED2", "RED3"]))
    bad = Set(id="bad", type=SetType.GROUP, tiles=_tiles(["RED5", "RED5", "BLUE5"]))

    is_valid, message = validate_board([good, bad])

    assert not is_valid
    assert message.startswith("Set 2 is")
    assert "bad" not in message


def test_repeated_tile_id_is_rejected():
    tile = Tile(id="same", color=TileColor.RED, value=4)
    state = GameState(
        board=[Set(id="s", type=SetType.GROUP, tiles=[
            tile,
            Tile(id="b4", color=TileColor.BLUE, value=4),
            Tile(id="k4", color=TileColor.BLACK, value=4),
        ])],
        rack=[tile],
    )

    is_valid, message = validate_tile_ids(state)

    assert not is_valid
    assert "same" in message

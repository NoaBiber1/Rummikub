from collections import Counter

from models import GameState, Set, SetType, Tile, TileColor

_MIN_SET_SIZE = 3
_MAX_GROUP_SIZE = 4
_MIN_TILE_VALUE = 1
_MAX_TILE_VALUE = 13
# A player's first meld must be worth at least this, from the rack alone.
OPENING_POINTS = 30
# A standard Rummikub set has two copies of every (color, value) and two jokers.
_MAX_COPIES = 2
_MAX_JOKERS = 2


def validate_board(board: list[Set]) -> tuple[bool, str]:
    """Validate every set currently on the board against standard Rummikub rules.

    A board is valid when every set is either a legal RUN or a legal GROUP
    (including correct Joker substitution). Returns ``(True, "Board is valid")``
    on success, or ``(False, error_message)`` describing the first failing set.
    """
    for index, rummikub_set in enumerate(board):
        is_valid, error_message = _validate_set(rummikub_set, index)
        if not is_valid:
            return False, error_message
    return True, "Board is valid"


def validate_tile_ids(game_state: GameState) -> tuple[bool, str]:
    """Every physical tile id must appear once across the board and the rack.

    The solver tracks tiles by id, so a repeated id would make a tile appear
    twice (or vanish) in the answer.
    """
    seen: set[str] = set()
    tiles = [tile for rummikub_set in game_state.board for tile in rummikub_set.tiles]
    for tile in tiles + list(game_state.rack):
        if tile.id in seen:
            return False, f"Tile id {tile.id} appears more than once in the game state."
        seen.add(tile.id)
    return True, "Tile ids are unique"


def validate_tile_counts(game_state: GameState) -> tuple[bool, str]:
    """The board and the rack together must fit in one physical tile set.

    A joker is color JOKER with value 0, and nothing else has value 0. At most
    two jokers and two copies of each (color, value) exist.
    """
    tiles = [tile for rummikub_set in game_state.board for tile in rummikub_set.tiles]
    tiles += list(game_state.rack)
    for tile in tiles:
        if (tile.color == TileColor.JOKER) != (tile.value == 0):
            return False, (
                f"Tile {tile.id} is invalid: a JOKER must have value 0 and only a "
                f"JOKER can have value 0 (found {tile.color.value} {tile.value})."
            )

    jokers = sum(1 for tile in tiles if tile.color == TileColor.JOKER)
    if jokers > _MAX_JOKERS:
        return False, (
            f"Found {jokers} jokers; a Rummikub set has only {_MAX_JOKERS}."
        )

    copies = Counter((tile.color, tile.value) for tile in tiles if tile.color != TileColor.JOKER)
    for (color, value), count in copies.items():
        if count > _MAX_COPIES:
            return False, (
                f"Found {count} copies of {color.value} {value}; a Rummikub set has "
                f"only {_MAX_COPIES}."
            )
    return True, "Tile counts fit one Rummikub set"


def classify_tiles(tiles: list[Tile]) -> SetType:
    """RUN, GROUP or INVALID from the tiles alone (RUN preferred if both).

    Mirror of ``SetValidator.classifySet`` in the Flutter app.
    """
    if len(tiles) < _MIN_SET_SIZE:
        return SetType.INVALID
    if _validate_run(tiles, "")[0]:
        return SetType.RUN
    if _validate_group(tiles, "")[0]:
        return SetType.GROUP
    return SetType.INVALID


def meld_points(tiles: list[Tile]) -> int:
    """Points of a set, each joker counted as the tile it stands for; 0 if invalid.

    A joker's tile can be ambiguous (7 and two jokers is a run or a group):
    the better reading counts.
    """
    if len(tiles) < _MIN_SET_SIZE:
        return 0
    first = next((index for index, tile in enumerate(tiles) if not _is_joker(tile)), None)
    if first is None:
        return 0
    points = 0
    if _validate_run(tiles, "")[0]:
        start = tiles[first].value - first
        points = sum(range(start, start + len(tiles)))
    if _validate_group(tiles, "")[0]:
        points = max(points, tiles[first].value * len(tiles))
    return points


def validate_opening(initial: list[Set], final: list[Set]) -> tuple[bool, str]:
    """A first meld: the sets on the table stay, new ones hold only rack tiles
    and are worth at least ``OPENING_POINTS`` together.

    ``final`` must already be a valid board made of the right tiles. Sets are
    compared by their tiles, so a set may be listed elsewhere or renamed.
    """
    remaining = Counter(frozenset(tile.id for tile in s.tiles) for s in initial)
    points = 0
    new_sets = 0
    for rummikub_set in final:
        ids = frozenset(tile.id for tile in rummikub_set.tiles)
        if remaining[ids] > 0:
            remaining[ids] -= 1
            continue
        new_sets += 1
        points += meld_points(rummikub_set.tiles)
    if any(remaining.values()):
        return False, "The first meld must leave the sets on the table as they are."
    if new_sets and points < OPENING_POINTS:
        return False, (
            f"The first meld must be worth at least {OPENING_POINTS} points "
            f"(this one is worth {points})."
        )
    return True, "The first meld is valid"


def _is_joker(tile: Tile) -> bool:
    return tile.color == TileColor.JOKER or tile.value == 0


def _set_label(rummikub_set: Set, index: int) -> str:
    # Its place on the board, never its id: players read this message.
    return f"Set {index + 1}"


def _validate_set(rummikub_set: Set, index: int) -> tuple[bool, str]:
    label = _set_label(rummikub_set, index)
    tiles = rummikub_set.tiles

    if len(tiles) < _MIN_SET_SIZE:
        return False, (
            f"{label} is invalid: a set must contain at least {_MIN_SET_SIZE} tiles "
            f"(found {len(tiles)})."
        )

    if rummikub_set.type == SetType.RUN:
        return _validate_run(tiles, label)
    if rummikub_set.type == SetType.GROUP:
        return _validate_group(tiles, label)

    # type == INVALID (or any unexpected value): accept the set only if the
    # tiles themselves form a legal run or a legal group.
    run_ok, run_error = _validate_run(tiles, label)
    if run_ok:
        return True, ""
    group_ok, group_error = _validate_group(tiles, label)
    if group_ok:
        return True, ""
    return False, (
        f"{label} is invalid: tiles do not form a valid RUN or GROUP. "
        f"RUN check: {run_error} GROUP check: {group_error}"
    )


def _validate_run(tiles: list[Tile], label: str) -> tuple[bool, str]:
    """Same color, strictly consecutive values in board order. Jokers fill gaps."""
    if len(tiles) > _MAX_TILE_VALUE:
        return False, (
            f"{label} is not a valid RUN: a run cannot contain more than "
            f"{_MAX_TILE_VALUE} tiles (found {len(tiles)})."
        )

    natural_indices = [i for i, tile in enumerate(tiles) if not _is_joker(tile)]
    if not natural_indices:
        return True, ""

    colors = {tiles[i].color for i in natural_indices}
    if len(colors) > 1:
        color_list = ", ".join(sorted(color.value for color in colors))
        return False, (
            f"{label} is not a valid RUN: all non-Joker tiles must be the same color "
            f"(found {color_list})."
        )

    first_index = natural_indices[0]
    start_value = tiles[first_index].value - first_index
    end_value = start_value + len(tiles) - 1

    if start_value < _MIN_TILE_VALUE or end_value > _MAX_TILE_VALUE:
        out_of_range = start_value if start_value < _MIN_TILE_VALUE else end_value
        return False, (
            f"{label} is not a valid RUN: Joker placement would require a tile with "
            f"value {out_of_range}, which is outside the valid range "
            f"{_MIN_TILE_VALUE}-{_MAX_TILE_VALUE}."
        )

    for index in natural_indices:
        expected = start_value + index
        actual = tiles[index].value
        if actual != expected:
            return False, (
                f"{label} is not a valid RUN: values must be strictly consecutive "
                f"in board order (expected {expected} at position {index + 1}, "
                f"found {actual})."
            )

    return True, ""


def _validate_group(tiles: list[Tile], label: str) -> tuple[bool, str]:
    """Same value, strictly different colors. Jokers stand in for missing colors."""
    if len(tiles) > _MAX_GROUP_SIZE:
        return False, (
            f"{label} is not a valid GROUP: a group cannot contain more than "
            f"{_MAX_GROUP_SIZE} tiles, one per color (found {len(tiles)})."
        )

    naturals = [tile for tile in tiles if not _is_joker(tile)]
    if not naturals:
        return True, ""

    values = {tile.value for tile in naturals}
    if len(values) > 1:
        value_list = ", ".join(str(value) for value in sorted(values))
        return False, (
            f"{label} is not a valid GROUP: all non-Joker tiles must have the same "
            f"value (found {value_list})."
        )

    seen_colors: set[TileColor] = set()
    for tile in naturals:
        if tile.color in seen_colors:
            return False, (
                f"{label} is not a valid GROUP: colors must be strictly unique "
                f"(duplicate {tile.color.value})."
            )
        seen_colors.add(tile.color)

    return True, ""

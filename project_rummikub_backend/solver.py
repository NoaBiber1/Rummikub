"""Find the best moves for a game state, using the greedy agent.

The search is done by the agent in the ``agent`` folder. Its one function,
``get_move``, gets the rack and the tiles on the table and returns up to five
moves, best first (see ``agent/greedy_advisor.md``). The agent knows nothing
about the app: its tiles are plain values, ``(number, "color")`` or ``"J"``,
with no ids, and its board is a flat list with no sets.

This module is the boundary between the two formats:

* in: the physical tiles of a ``GameState`` become agent tiles;
* in: the agent also gets the sets on the table, so that the board of each
  move keeps as many of them unchanged as it can find;
* out: every move of the agent becomes a ``Move`` made of the same physical
  tiles, and a set that the move left alone keeps its id;
* every converted move is checked before it is returned.

Moves only need to be legal at the end of the turn, so board sets may be
broken up and rebuilt freely, jokers included. The exception is a player's
first meld (``first_meld=True``): new sets from the rack alone, worth at least
30 points, with the board left untouched.

The time limit of a call (3 seconds) is enforced inside the agent.
"""

from __future__ import annotations

import logging
import sys
import uuid
from collections import Counter
from pathlib import Path

from models import GameState, Move, Set, Tile, TileColor
from validator import classify_tiles, validate_board

# The agent is used the way greedy_advisor.md says: its folder goes on
# Python's path and ``get_move`` is imported from ``greedy_advisor``.
AGENT_FOLDER = Path(__file__).resolve().parent / "agent"
sys.path.insert(0, str(AGENT_FOLDER))
from greedy_advisor import get_move  # noqa: E402

logger = logging.getLogger(__name__)

# The agent's formats, from greedy_advisor.md.
AGENT_JOKER = "J"
AGENT_NO_MOVE = "Draw a tile"
# Colours are matched by name. The agent and the app list the colours in
# different orders, so a colour's position in a list is never used.
AGENT_COLOR_NAMES = {
    TileColor.RED: "red",
    TileColor.YELLOW: "yellow",
    TileColor.BLUE: "blue",
    TileColor.BLACK: "black",
}


class _ConversionProblem(Exception):
    """A move of the agent could not be turned into a legal move of physical tiles."""


def solve_rummikub(game_state: GameState, first_meld: bool = False) -> tuple[list[Move], bool]:
    """Return the best moves for a game state, best first, and whether time ran out.

    The result is a pair ``(moves, timed_out)``.

    There are at most five moves. They are ranked by the number of rack tiles
    played, then by the sum of the values of those tiles (a joker counts 30).
    Each move has its rank as ``id`` (1 is the best move), its own board and
    its own remaining rack. The list is empty when no tile can be played.

    ``timed_out`` is True when the agent stopped at its time limit. The moves
    are then only what it found in time: there may be more moves or better
    ones, and an empty list does not mean that no tile can be played.

    With ``first_meld`` the player has not opened yet: a move must be new sets
    from the rack alone worth 30 points, and the board stays as it is.
    """
    hand = [_agent_tile(tile) for tile in game_state.rack]
    # The agent gets the board twice: as loose tiles, which is what it
    # searches on, and as the sets on the table, so that each move's board
    # can keep as many of those sets as possible.
    board_sets = [
        [_agent_tile(tile) for tile in rummikub_set.tiles] for rummikub_set in game_state.board
    ]
    board = [tile for tile_set in board_sets for tile in tile_set]

    try:
        answer, timed_out = get_move(hand, board, first_meld, board_sets)
    except ValueError as error:
        # Not reachable through /solve, which validates the state first. Other
        # callers (the challenge rescoring tool) may pass a stored state the
        # agent refuses, for example a board that is not legal.
        logger.warning("The agent rejected the game state (%s); no move is returned.", error)
        return [], False
    if timed_out:
        logger.warning("The agent ran out of time; its answer may be incomplete.")
    if answer == AGENT_NO_MOVE:
        return [], timed_out

    moves: list[Move] = []
    for agent_move in answer:
        try:
            # The id is the rank among the moves that are returned.
            move = _convert_move(game_state, agent_move, first_meld, move_id=len(moves) + 1)
        except _ConversionProblem as problem:
            logger.error(
                "BUG: a move of the agent was not returned (%s). first_meld=%r hand=%r board=%r",
                problem, first_meld, hand, board,
            )
            continue
        moves.append(move)
    return moves, timed_out


def _agent_tile(tile: Tile):
    """Return a physical tile in the agent's format: ``"J"`` or ``(number, "color")``."""
    if tile.color == TileColor.JOKER:
        return AGENT_JOKER
    return (tile.value, AGENT_COLOR_NAMES[tile.color])


def _convert_move(game_state: GameState, agent_move, first_meld: bool, move_id: int) -> Move:
    """Turn one move of the agent into a ``Move`` of physical tiles.

    ``agent_move`` is the tuple ``(hand, action, sBoard, numOfTails, valueSum)``
    of greedy_advisor.md: ``action`` lists the tiles played from the rack and
    ``sBoard`` the sets on the table after the move.

    Raises:
        _ConversionProblem: If the move cannot be built from the physical
            tiles, or the finished move fails a check.
    """
    played_tiles, remaining_rack = _split_rack(game_state.rack, agent_move.action)

    if first_meld:
        # A first meld leaves the table as it is: the sets on the new board
        # are the original sets, tile for tile, followed by the new sets.
        board_tile_count = sum(len(rummikub_set.tiles) for rummikub_set in game_state.board)
        new_sets = _new_sets_of_first_meld(agent_move.sBoard, board_tile_count, agent_move.action)
        agent_sets = [
            [_agent_tile(tile) for tile in rummikub_set.tiles] for rummikub_set in game_state.board
        ]
        agent_sets = agent_sets + new_sets
    else:
        agent_sets = agent_move.sBoard

    move = Move(
        id=move_id,
        tiles_used_from_rack=agent_move.numOfTails,
        value_sum=agent_move.valueSum,
        board=_build_board(game_state.board, played_tiles, agent_sets),
        remaining_rack=remaining_rack,
    )
    problem = _find_problem(game_state, move, first_meld)
    if problem is not None:
        raise _ConversionProblem(problem)
    return move


def _split_rack(rack: list[Tile], action: list) -> tuple[list[Tile], list[Tile]]:
    """Split the rack into the tiles a move plays and the tiles it keeps.

    ``action`` lists the agent tiles the move plays. The rack is walked in
    order, and a tile is played while the move still needs one of its kind. So
    of two equal tiles in the rack the first one is played, and both results
    keep the rack's order.
    """
    still_needed = Counter(action)
    played = []
    remaining = []
    for tile in rack:
        kind = _agent_tile(tile)
        if still_needed[kind] > 0:
            still_needed[kind] -= 1
            played.append(tile)
        else:
            remaining.append(tile)
    if sum(still_needed.values()) > 0:
        raise _ConversionProblem("the move plays a tile that is not in the rack")
    return played, remaining


def _new_sets_of_first_meld(agent_sets: list, board_tile_count: int, action: list) -> list:
    """Return the sets a first meld adds to the table, in the agent's format.

    The agent lists the board's tiles first, in sets of its own choosing, and
    the new sets after them. Its arrangement of the board is not used. The
    position alone is not trusted: the new sets must hold exactly the tiles
    the move plays from the rack.
    """
    tiles_seen = 0
    first_new_set = 0
    while first_new_set < len(agent_sets) and tiles_seen < board_tile_count:
        tiles_seen += len(agent_sets[first_new_set])
        first_new_set += 1
    new_sets = agent_sets[first_new_set:]

    new_tiles = [tile for agent_set in new_sets for tile in agent_set]
    if Counter(new_tiles) != Counter(action):
        raise _ConversionProblem(
            "the new sets of the first meld are not exactly the tiles played from the rack"
        )
    return new_sets


def _build_board(original_sets: list[Set], played_tiles: list[Tile], agent_sets: list) -> list[Set]:
    """Return the table after a move, as sets of physical tiles.

    ``agent_sets`` says which tiles lie together after the move, in the
    agent's format. Two physical tiles of the same colour and value are
    interchangeable for the rules, so which copy goes where is chosen to keep
    the move easy to follow:

    1. a set the move left alone comes back as the same ``Set``;
    2. every other set takes its tiles from the original set it has most in
       common with, and keeps that set's id when it holds most of its tiles.
    """
    # Step 1: the sets the move left alone.
    waiting = list(agent_sets)  # sets of the move that still need physical tiles
    kept_sets = []
    taken_apart = []  # original sets whose tiles are free to move
    for original in original_sets:
        position = _find_set_with_same_tiles(waiting, original)
        if position is None:
            taken_apart.append(original)
        else:
            del waiting[position]
            kept_sets.append(original)

    # Step 2: the physical tiles that are free to be placed, by kind (a kind
    # is a tile in the agent's format).
    home_set = {}  # tile id -> id of the original set the tile lay in
    free_board_tiles: dict = {}  # kind -> board tiles of that kind
    for original in taken_apart:
        for tile in original.tiles:
            home_set[tile.id] = original.id
            free_board_tiles.setdefault(_agent_tile(tile), []).append(tile)
    free_rack_tiles: dict = {}  # kind -> played rack tiles of that kind
    for tile in played_tiles:
        free_rack_tiles.setdefault(_agent_tile(tile), []).append(tile)

    # Step 3, first round: each set takes what it can from the original set it
    # has most in common with. A position it cannot fill that way stays None.
    rebuilt_sets = []
    for agent_set in waiting:
        closest = _closest_original_set(agent_set, taken_apart)
        tiles = [
            _take_tile_of_set(kind, closest, free_board_tiles, home_set) for kind in agent_set
        ]
        rebuilt_sets.append(tiles)
    # Second round: the empty positions. Board tiles go before rack tiles, so
    # every board tile ends up on the board.
    for agent_set, tiles in zip(waiting, rebuilt_sets):
        for position, kind in enumerate(agent_set):
            if tiles[position] is None:
                tiles[position] = _take_any_tile(kind, free_board_tiles, free_rack_tiles)

    # Step 4: ids, then the finished sets.
    set_ids = _choose_set_ids(rebuilt_sets, taken_apart, home_set)
    board = list(kept_sets)
    for tiles, set_id in zip(rebuilt_sets, set_ids):
        board.append(Set(id=set_id, type=classify_tiles(tiles), tiles=tiles))

    # Sets that carry an original id stay where they were; new sets go last.
    original_position = {
        rummikub_set.id: index for index, rummikub_set in enumerate(original_sets)
    }
    board.sort(key=lambda rummikub_set: original_position.get(rummikub_set.id, len(original_sets)))
    return board


def _find_set_with_same_tiles(agent_sets: list, original: Set) -> int | None:
    """Return the position of the agent set that holds exactly ``original``'s tiles, or None.

    An original set that is not legal as it was given is never matched, so it
    is rebuilt in the agent's order instead of being returned as it is.
    """
    if not validate_board([original])[0]:
        return None
    wanted = Counter(_agent_tile(tile) for tile in original.tiles)
    for position, agent_set in enumerate(agent_sets):
        if Counter(agent_set) == wanted:
            return position
    return None


def _closest_original_set(agent_set: list, taken_apart: list[Set]) -> str | None:
    """Return the id of the original set that shares the most tiles with ``agent_set``.

    None when no original set shares a tile with it. Of two sets that share
    equally many, the one that comes first on the board is returned.
    """
    closest = None
    most_shared = 0
    for original in taken_apart:
        left = Counter(_agent_tile(tile) for tile in original.tiles)
        shared = 0
        for kind in agent_set:
            if left[kind] > 0:
                left[kind] -= 1
                shared += 1
        if shared > most_shared:
            closest = original.id
            most_shared = shared
    return closest


def _take_tile_of_set(kind, set_id: str | None, free_board_tiles: dict, home_set: dict) -> Tile | None:
    """Take a free board tile of ``kind`` that lay in the original set ``set_id``; None if there is none."""
    candidates = free_board_tiles.get(kind, [])
    for position, tile in enumerate(candidates):
        if home_set[tile.id] == set_id:
            return candidates.pop(position)
    return None


def _take_any_tile(kind, free_board_tiles: dict, free_rack_tiles: dict) -> Tile:
    """Take a free tile of ``kind``: a board tile if one is left, otherwise a played rack tile."""
    if free_board_tiles.get(kind):
        return free_board_tiles[kind].pop(0)
    if free_rack_tiles.get(kind):
        return free_rack_tiles[kind].pop(0)
    raise _ConversionProblem(f"the move needs a tile {kind!r} that is neither on the board nor played")


def _choose_set_ids(rebuilt_sets: list[list[Tile]], taken_apart: list[Set], home_set: dict) -> list[str]:
    """Return an id for every rebuilt set, in the same order.

    A rebuilt set keeps the id of an original set when it holds more than half
    of that set's tiles: it is that set, made longer or shorter. Each id is
    given once, to the set that holds the most of the original's tiles. Any
    other set is new and gets an id made from its tiles. ``solution_steps``
    relies on this: a set whose id survives is described as changed, not as
    broken up and formed again.
    """
    original_size = {rummikub_set.id: len(rummikub_set.tiles) for rummikub_set in taken_apart}
    claims = []  # (tiles in common, position of the rebuilt set, original set id)
    for position, tiles in enumerate(rebuilt_sets):
        in_common = Counter(home_set[tile.id] for tile in tiles if tile.id in home_set)
        for original_id, count in in_common.items():
            if count * 2 > original_size[original_id]:
                claims.append((count, position, original_id))
    # Largest count first. The sort is stable, so equal counts stay in board order.
    claims.sort(key=lambda claim: claim[0], reverse=True)

    set_ids: list = [None] * len(rebuilt_sets)
    given = set()
    for _, position, original_id in claims:
        if set_ids[position] is None and original_id not in given:
            set_ids[position] = original_id
            given.add(original_id)
    for position, tiles in enumerate(rebuilt_sets):
        if set_ids[position] is None:
            set_ids[position] = _new_set_id(tiles)
    return set_ids


def _new_set_id(tiles: list[Tile]) -> str:
    """Stable id for a new set, so the same request always gets the same answer."""
    key = ",".join(sorted(tile.id for tile in tiles))
    return str(uuid.uuid5(uuid.NAMESPACE_URL, f"rummikub-set:{key}"))


def _find_problem(game_state: GameState, move: Move, first_meld: bool) -> str | None:
    """Return what is wrong with a converted move, or None when it is a legal end of turn.

    The agent has already checked its own answer against the rules, but on
    its own tiles, before the conversion. These checks run on the physical
    tiles the app will receive.
    """
    # Every set on the new board is a legal run or group.
    is_valid, message = validate_board(move.board)
    if not is_valid:
        return message

    # No tile appeared, vanished or was used twice.
    board_ids_before = [tile.id for rummikub_set in game_state.board for tile in rummikub_set.tiles]
    rack_ids_before = [tile.id for tile in game_state.rack]
    board_ids_after = [tile.id for rummikub_set in move.board for tile in rummikub_set.tiles]
    rack_ids_after = [tile.id for tile in move.remaining_rack]
    if Counter(board_ids_after + rack_ids_after) != Counter(board_ids_before + rack_ids_before):
        return "tile ids are not conserved"

    # Every tile that was on the board is still on it.
    on_board = set(board_ids_after)
    for tile_id in board_ids_before:
        if tile_id not in on_board:
            return "a board tile left the board"

    # The number of rack tiles now on the board is the agent's count.
    rack_tiles_on_board = sum(1 for tile_id in rack_ids_before if tile_id in on_board)
    if rack_tiles_on_board != move.tiles_used_from_rack:
        return "tiles_used_from_rack does not match the board"

    # A first meld leaves the sets on the table exactly as they were. With the
    # checks above, the sets after them then hold exactly the rack tiles played.
    if first_meld and move.board[: len(game_state.board)] != game_state.board:
        return "a first meld must leave the sets on the table as they are"
    return None

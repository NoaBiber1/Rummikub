"""Drop as many rack tiles as possible onto a legal board.

The search itself is Gal Shoshan's model in ``rummikub_greedy`` (an integer
program over tile types, solved with CP-SAT). This module is the boundary to
the app: it turns a ``GameState`` into tile types, puts the physical tiles into
the sets the model chose (board tiles first, reusing an original set's id where
that set survives), and checks the result before anything is returned.

Moves only need to be legal at the end of the turn, so board sets may be
broken up and rebuilt freely, jokers included. The exception is a player's
first meld (``first_meld=True``): new sets from the rack alone, worth at least
30 points, with the board left untouched.
"""

from __future__ import annotations

import logging
import time
import uuid
from collections import Counter
from dataclasses import dataclass, field

import rummikub_greedy
from models import GameState, OptimalState, Set, SetType, Tile
from rummikub_tiles import JOKER, count_types, type_of
from validator import classify_tiles, validate_board, validate_opening

logger = logging.getLogger(__name__)

# Project constraint: a solve never runs longer than this, model building
# included (the CP-SAT limit is set to whatever is left of it).
TIME_LIMIT_SECONDS = rummikub_greedy.TIME_LIMIT_SECONDS
# Kept back for placing the tiles and the self-check on a slow CPU.
_FINISH_SECONDS = 0.25


# Identity equality: two copies of one layout are different sets.
@dataclass(eq=False, slots=True)
class _Instance:
    """One new set, waiting for physical tiles."""

    slots: tuple[int, ...]
    tiles: list[Tile] = field(default_factory=list)


@dataclass(eq=False, slots=True)
class _Draft:
    """A set on the new board before it gets its final id."""

    tiles: list[Tile]
    set_id: str | None = None
    # The draft carries the id of an input set (kept untouched or claimed).
    from_input: bool = False


@dataclass(slots=True)
class _BoardTile:
    tile: Tile
    set_id: str


def solve_rummikub(game_state: GameState, first_meld: bool = False) -> OptimalState:
    """Maximize tiles dropped from the rack onto a valid Rummikub board.

    Every board tile stays on the board, every output set is a legal RUN or
    GROUP, and the whole call is capped at ``TIME_LIMIT_SECONDS``. Equal tile
    counts are decided by the points shed, then by how many original sets stay
    untouched. With ``first_meld`` the player has not opened yet: the move must
    be new sets from the rack alone worth 30 points. When there is no move, no
    solution is found in time, or the result fails the final self-check, the
    input is echoed with ``tiles_used_from_rack=0``.
    """
    start = time.perf_counter()
    deadline = start + TIME_LIMIT_SECONDS - _FINISH_SECONDS
    if not game_state.rack:
        return _fallback(game_state)

    hand = count_types(game_state.rack)
    if first_meld:
        plan = rummikub_greedy.best_opening(hand, deadline)
        kept_sets = list(game_state.board)
    else:
        plan = rummikub_greedy.best_turn(
            [
                (count_types(s.tiles), classify_tiles(s.tiles) != SetType.INVALID)
                for s in game_state.board
            ],
            hand,
            deadline,
        )
        kept_sets = (
            [s for s, stays in zip(game_state.board, plan.kept, strict=True) if stays]
            if plan
            else []
        )
    if plan is None or plan.placed == 0:
        logger.info("No move found (first_meld=%s); echoing the input.", first_meld)
        return _fallback(game_state)

    instances = [_Instance(slots=layout) for layout in plan.layouts]
    result = _build_result(game_state, kept_sets, instances, join_kept=not first_meld)

    problem = _self_check(game_state, result, first_meld)
    if problem is not None:
        logger.error("Solver result failed the self-check (%s); echoing the input.", problem)
        return _fallback(game_state)

    logger.info(
        "Solved: status=%s placed=%d kept=%d/%d first_meld=%s wall=%.3fs",
        plan.status,
        result.tiles_used_from_rack,
        len(kept_sets),
        len(game_state.board),
        first_meld,
        time.perf_counter() - start,
    )
    return result


def _fallback(game_state: GameState) -> OptimalState:
    """Deterministic no-move answer: the board and rack exactly as given."""
    return OptimalState(
        board=list(game_state.board),
        tiles_used_from_rack=0,
        remaining_rack=list(game_state.rack),
    )


def _build_result(
    game_state: GameState,
    kept_sets: list[Set],
    instances: list[_Instance],
    join_kept: bool = True,
) -> OptimalState:
    """Assign physical tiles to the chosen sets and lay out the new board.

    Without ``join_kept`` the input sets come back exactly as they were: new
    runs are not joined to them.
    """
    kept_ids = {rummikub_set.id for rummikub_set in kept_sets}
    original_index = {rummikub_set.id: index for index, rummikub_set in enumerate(game_state.board)}

    # Free tiles, by type. Board tiles are always consumed before rack tiles:
    # the model guarantees each type's demand covers its board copies, so
    # taking board copies first places every board tile.
    free_board: dict[int, list[_BoardTile]] = {}
    for rummikub_set in game_state.board:
        if rummikub_set.id in kept_ids:
            continue
        for tile in rummikub_set.tiles:
            free_board.setdefault(type_of(tile), []).append(_BoardTile(tile, rummikub_set.id))
    free_rack: dict[int, list[Tile]] = {}
    for tile in game_state.rack:
        free_rack.setdefault(type_of(tile), []).append(tile)

    # Fill the sets that overlap an input set the most first, taking that
    # set's tiles, so a set that was only extended keeps its own tiles.
    pending = list(instances)
    while pending:
        instance, anchor = max(
            ((item, _best_anchor(item, free_board)) for item in pending),
            key=lambda entry: entry[1][1],
        )
        pending.remove(instance)
        for key in instance.slots:
            instance.tiles.append(_take_tile(key, anchor[0], free_board, free_rack))

    drafts = [
        _Draft(tiles=list(rummikub_set.tiles), set_id=rummikub_set.id, from_input=True)
        for rummikub_set in kept_sets
    ]
    drafts += [_Draft(tiles=instance.tiles) for instance in instances]
    if join_kept:
        drafts = _join_runs(drafts)
    _claim_input_ids(drafts, game_state.board)

    board = [
        Set(
            id=draft.set_id or _new_set_id(draft.tiles),
            type=classify_tiles(draft.tiles),
            tiles=draft.tiles,
        )
        for draft in drafts
    ]
    # Surviving sets keep their original position; new sets go last.
    board.sort(key=lambda rummikub_set: original_index.get(rummikub_set.id, len(game_state.board)))
    placed_ids = {tile.id for rummikub_set in board for tile in rummikub_set.tiles}
    remaining = [tile for tile in game_state.rack if tile.id not in placed_ids]
    return OptimalState(
        board=board,
        tiles_used_from_rack=len(game_state.rack) - len(remaining),
        remaining_rack=remaining,
    )


def _run_bounds(tiles: list[Tile]) -> tuple[str, int, int] | None:
    """Color, first and last value of a legal run; None for anything else."""
    if classify_tiles(tiles) != SetType.RUN:
        return None
    for index, tile in enumerate(tiles):
        if type_of(tile) != JOKER:
            start = tile.value - index
            return tile.color.value, start, start + len(tiles) - 1
    return None


def _join_runs(drafts: list[_Draft]) -> list[_Draft]:
    """Join runs that continue each other (R1-4 + R5-9 -> R1-9).

    New runs arrive already joined to one another, but a run kept untouched can
    sit right next to the tiles that extend it. Joining changes no tile counts
    and gives the board a player would lay down. Two sets that both carry an
    input id stay separate.
    """
    runs: list[tuple[tuple[str, int, int], _Draft]] = []
    others: list[_Draft] = []
    for draft in drafts:
        bounds = _run_bounds(draft.tiles)
        if bounds is None:
            others.append(draft)
        else:
            runs.append((bounds, draft))

    joined: list[_Draft] = []
    ends: list[tuple[str, int]] = []
    for (color, start, end), draft in sorted(runs, key=lambda entry: entry[0][:2]):
        for index, chain in enumerate(joined):
            if ends[index] == (color, start - 1) and not (chain.from_input and draft.from_input):
                chain.tiles.extend(draft.tiles)
                if draft.from_input:
                    chain.set_id, chain.from_input = draft.set_id, True
                ends[index] = (color, end)
                break
        else:
            joined.append(draft)
            ends.append((color, end))
    return joined + others


def _claim_input_ids(drafts: list[_Draft], board: list[Set]) -> None:
    """Give a new set the id of the input set most of whose tiles it holds."""
    origin = {tile.id: rummikub_set.id for rummikub_set in board for tile in rummikub_set.tiles}
    size = {rummikub_set.id: len(rummikub_set.tiles) for rummikub_set in board}
    taken = {draft.set_id for draft in drafts if draft.set_id}
    claims = []
    for index, draft in enumerate(drafts):
        if draft.set_id:
            continue
        overlaps = Counter(origin[tile.id] for tile in draft.tiles if tile.id in origin)
        for set_id, overlap in overlaps.items():
            if overlap * 2 > size[set_id]:
                claims.append((-overlap, index, set_id))
    for _, index, set_id in sorted(claims):
        if set_id not in taken and drafts[index].set_id is None:
            drafts[index].set_id = set_id
            drafts[index].from_input = True
            taken.add(set_id)


def _new_set_id(tiles: list[Tile]) -> str:
    """Stable id for a new set, so the same request always gets the same answer."""
    key = ",".join(sorted(tile.id for tile in tiles))
    return str(uuid.uuid5(uuid.NAMESPACE_URL, f"rummikub-set:{key}"))


def _best_anchor(
    instance: _Instance,
    free_board: dict[int, list[_BoardTile]],
) -> tuple[str | None, int]:
    """The original set that can supply most of this instance's tiles."""
    supply: Counter[str] = Counter()
    for key, needed in Counter(instance.slots).items():
        per_set = Counter(board_tile.set_id for board_tile in free_board.get(key, []))
        for set_id, available in per_set.items():
            supply[set_id] += min(needed, available)
    if not supply:
        return None, 0
    set_id, overlap = min(supply.items(), key=lambda item: (-item[1], item[0]))
    return set_id, overlap


def _take_tile(
    key: int,
    anchor: str | None,
    free_board: dict[int, list[_BoardTile]],
    free_rack: dict[int, list[Tile]],
) -> Tile:
    board_tiles = free_board.get(key, [])
    for index, board_tile in enumerate(board_tiles):
        if board_tile.set_id == anchor:
            return board_tiles.pop(index).tile
    if board_tiles:
        return board_tiles.pop(0).tile
    return free_rack[key].pop(0)


def _self_check(
    game_state: GameState, result: OptimalState, first_meld: bool = False
) -> str | None:
    """Reject any result that is not a legal end-of-turn board."""
    is_valid, message = validate_board(result.board)
    if not is_valid:
        return message

    input_ids = Counter(
        [tile.id for rummikub_set in game_state.board for tile in rummikub_set.tiles]
        + [tile.id for tile in game_state.rack]
    )
    output_board_ids = [tile.id for rummikub_set in result.board for tile in rummikub_set.tiles]
    output_ids = Counter(output_board_ids + [tile.id for tile in result.remaining_rack])
    if output_ids != input_ids:
        return "tile ids are not conserved"

    on_board = set(output_board_ids)
    if any(tile.id not in on_board for rummikub_set in game_state.board for tile in rummikub_set.tiles):
        return "a board tile left the board"
    if result.tiles_used_from_rack != sum(tile.id in on_board for tile in game_state.rack):
        return "tiles_used_from_rack does not match the board"
    if first_meld:
        is_valid, message = validate_opening(game_state.board, result.board)
        if not is_valid:
            return message
    return None

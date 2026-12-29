"""Turn the solver's final board into an ordered list of human-readable moves.

The solver only returns the finished board. This module diffs it against the
starting board and rack (tiles keep their ids, so each tile's start and end
set are known) and emits steps that can be replayed one after another:

* ``DISBAND_SET``: an original set that is gone from the final board. Its
  tiles are lifted off the table and wait there until a later step uses them.
* ``PLACE_FROM_RACK`` / ``MOVE_BETWEEN_SETS``: tiles added to a set that
  survives (matched by set id). One step per source (the rack, or the
  original set the tiles came from, which may be a disbanded one).
* ``FORM_NEW_SET``: a final set with a new id; takes its tiles from wherever
  they currently are.

A tile that leaves a surviving set needs no step of its own: it is the
source of the move that puts it somewhere else. Sets whose tile ids did not
change produce no step.

The diff decides which steps there are; ``_playing_order`` then puts them in
an order a player can carry out by hand (SCRUM-145). Each description names
the sets as they look when its step is reached.
"""

from __future__ import annotations

from dataclasses import dataclass

from models import Set, SetType, SolutionStep, StepType, Tile, TileColor

_RACK = None  # origin marker for tiles that start in the rack

# How many partial orders the search keeps after each step. Below this number
# the order found is the best one; only very large rebuilds go above it.
_MAX_PARTIAL_ORDERS = 100


@dataclass(frozen=True)
class _Action:
    """One step before it has a position and a description."""

    type: StepType
    target: str | None
    # The tiles by where they started, in first-seen order.
    parts: list[tuple[str | None, list[Tile]]]
    tiles: list[Tile]

    @property
    def set_ids(self) -> set[str]:
        """The sets on the table that the step touches."""
        return {i for i in (self.target, *(source for source, _ in self.parts)) if i is not None}


def compute_solution_steps(
    initial_board: list[Set], initial_rack: list[Tile], final_board: list[Set]
) -> list[SolutionStep]:
    table = _Table(initial_board, final_board)
    steps: list[SolutionStep] = []
    done: list[_Action] = []
    for action in _playing_order(_find_actions(initial_board, initial_rack, final_board), table):
        source = None if action.type == StepType.FORM_NEW_SET else action.parts[0][0]
        steps.append(
            SolutionStep(
                stepIndex=len(steps),
                type=action.type,
                sourceSetId=source,
                targetSetId=action.target,
                tiles=action.tiles,
                description=_describe(action, table, done),
            )
        )
        done.append(action)
    return steps


def _find_actions(
    initial_board: list[Set], initial_rack: list[Tile], final_board: list[Set]
) -> list[_Action]:
    """What has to be done, listed by type and not yet in playing order."""
    origin: dict[str, str | None] = {tile.id: _RACK for tile in initial_rack}
    initial_by_id = {s.id: s for s in initial_board}
    for rummikub_set in initial_board:
        for tile in rummikub_set.tiles:
            origin[tile.id] = rummikub_set.id
    final_ids = {s.id for s in final_board}

    actions: list[_Action] = []
    for original in initial_board:
        if original.id not in final_ids:
            tiles = list(original.tiles)
            actions.append(_Action(StepType.DISBAND_SET, None, [(original.id, tiles)], tiles))

    for final_set in final_board:
        original = initial_by_id.get(final_set.id)
        if original is None:
            continue
        existing = {t.id for t in original.tiles}
        added = [t for t in final_set.tiles if t.id not in existing]
        for source, tiles in _group_by_origin(added, origin):
            step_type = StepType.PLACE_FROM_RACK if source is _RACK else StepType.MOVE_BETWEEN_SETS
            actions.append(_Action(step_type, final_set.id, [(source, tiles)], tiles))

    for final_set in final_board:
        if final_set.id not in initial_by_id:
            parts = _group_by_origin(final_set.tiles, origin)
            actions.append(
                _Action(StepType.FORM_NEW_SET, final_set.id, parts, list(final_set.tiles))
            )
    return actions


class _Table:
    """The original sets, and how each looks after some of the steps."""

    def __init__(self, initial_board: list[Set], final_board: list[Set]) -> None:
        self.initial = {s.id: s for s in initial_board}
        self.final = {s.id: s for s in final_board}

    def tiles_of(self, set_id: str, done: list[_Action]) -> list[Tile]:
        """The tiles of an original set after ``done``, in the order they lie in.

        For a set that was broken up, these are its tiles that still wait to
        be used.
        """
        original = self.initial[set_id].tiles
        tiles = {tile.id: tile for tile in original}
        for action in done:
            if action.type == StepType.DISBAND_SET:
                continue
            if action.target == set_id:
                tiles.update((tile.id, tile) for tile in action.tiles)
            for source, taken in action.parts:
                if source == set_id:
                    for tile in taken:
                        tiles.pop(tile.id, None)
        for known in (self.initial.get(set_id), self.final.get(set_id)):
            if known is not None and tiles.keys() == {tile.id for tile in known.tiles}:
                return list(known.tiles)
        current = list(tiles.values())
        return _as_legal_set(current) or sorted(
            current, key=lambda tile: (tile.color == TileColor.JOKER, tile.value)
        )

    def is_unfinished(self, set_id: str, done: list[_Action]) -> bool:
        """True while the set is not legal, or was broken up and has tiles left over."""
        tiles = self.tiles_of(set_id, done)
        if set_id in self.final:
            return _as_legal_set(tiles) is None
        broken_up = any(
            action.type == StepType.DISBAND_SET and action.parts[0][0] == set_id for action in done
        )
        return broken_up and bool(tiles)


def _playing_order(actions: list[_Action], table: _Table) -> list[_Action]:
    """Order the steps so that a player can carry them out one by one.

    Steps that share a set, directly or through other steps, are kept
    together. Inside such a chain a set is broken up before its tiles are
    used, and among the orders that allow, the best one has, in this order of
    importance:

    1. the fewest steps that add tiles to a set and leave it not legal;
    2. the least time with a set incomplete or with loose tiles on the table;
    3. the fewest jumps from one set to another.
    """
    chains: list[list[int]] = []
    for index, action in enumerate(actions):
        joined = [c for c in chains if any(actions[i].set_ids & action.set_ids for i in c)]
        chains = [c for c in chains if c not in joined]
        chains.append(sorted([index, *(i for c in joined for i in c)]))
    ordered: list[_Action] = []
    for chain in sorted(chains):
        ordered += _order_chain([actions[i] for i in chain], table)
    return ordered


def _order_chain(actions: list[_Action], table: _Table) -> list[_Action]:
    if len(actions) == 1:
        return actions

    # The steps that change the look of each original set, as a bit mask.
    touching: dict[str, int] = {}
    for index, action in enumerate(actions):
        for set_id in action.set_ids & table.initial.keys():
            touching[set_id] = touching.get(set_id, 0) | 1 << index
    disbanded_by = {
        action.parts[0][0]: 1 << index
        for index, action in enumerate(actions)
        if action.type == StepType.DISBAND_SET
    }
    # The disband steps that must come before each step.
    needs = [
        0 if action.type == StepType.DISBAND_SET
        else sum(disbanded_by.get(source, 0) for source, _ in action.parts)
        for action in actions
    ]

    known: dict[tuple[str, int], bool] = {}

    def is_unfinished(set_id: str, done: int) -> bool:
        key = (set_id, done & touching[set_id])
        if key not in known:
            known[key] = table.is_unfinished(
                set_id, [action for i, action in enumerate(actions) if key[1] >> i & 1]
            )
        return known[key]

    # Build the order one step at a time. Orders with the same steps done and
    # the same last step have the same continuations, so only the best stays.
    # The order itself ends the cost: it settles ties, so the same move always
    # gets the same steps.
    partial: dict[tuple[int, int], tuple] = {(0, -1): (0, 0, 0, ())}
    for _ in actions:
        longer: dict[tuple[int, int], tuple] = {}
        for (done, last), (bad_adds, unfinished, jumps, order) in partial.items():
            for index, action in enumerate(actions):
                if done >> index & 1 or needs[index] & ~done:
                    continue
                now = done | 1 << index
                adds_to_a_set = action.target in table.initial
                cost = (
                    bad_adds + (adds_to_a_set and is_unfinished(action.target, now)),
                    unfinished + sum(is_unfinished(set_id, now) for set_id in touching),
                    jumps + (0 if last < 0 else _jump(actions[last], action)),
                    (*order, index),
                )
                if (now, index) not in longer or cost < longer[now, index]:
                    longer[now, index] = cost
        best = sorted(longer.items(), key=lambda item: item[1])
        partial = dict(best[:_MAX_PARTIAL_ORDERS])
    return [actions[index] for index in min(partial.values())[3]]


def _jump(previous: _Action, action: _Action) -> int:
    """How far the player's eyes move between two steps."""
    if previous.target is not None and previous.target == action.target:
        return 0
    return 1 if previous.set_ids & action.set_ids else 2


def _as_legal_set(tiles: list[Tile]) -> list[Tile] | None:
    """The tiles laid out as a run or a group, or None when they are neither.

    Unlike the validator this ignores the order the tiles come in: a player
    is free to shift the tiles of a set.
    """
    jokers = [tile for tile in tiles if tile.color == TileColor.JOKER]
    naturals = [tile for tile in tiles if tile.color != TileColor.JOKER]
    colors = {tile.color for tile in naturals}
    values = {tile.value for tile in naturals}
    if len(tiles) < 3:
        return None
    if len(values) <= 1 and len(colors) == len(naturals) and len(tiles) <= 4:
        return naturals + jokers
    if len(colors) != 1 or len(values) != len(naturals) or len(tiles) > 13:
        return None
    by_value = {tile.value: tile for tile in naturals}
    low, high = min(values), max(values)
    if high - low + 1 - len(naturals) > len(jokers):
        return None
    run = [by_value.get(value) or jokers.pop() for value in range(low, high + 1)]
    # Jokers left over go at the high end, then at the low end.
    at_the_end = min(len(jokers), 13 - high)
    return jokers[at_the_end:] + run + jokers[:at_the_end]


def _describe(action: _Action, table: _Table, done: list[_Action]) -> str:
    """The step in words, naming the sets as they look after ``done``."""

    def label(set_id: str) -> str:
        original = table.initial[set_id]
        if action.type != StepType.DISBAND_SET and set_id not in table.final:
            return f"the broken-up {_kind(original)} [{_tiles_label(original.tiles)}]"
        tiles = table.tiles_of(set_id, done)
        return f"the {_kind_now(original, tiles)} [{_tiles_label(tiles)}]"

    if action.type == StepType.DISBAND_SET:
        return f"Break up {label(action.parts[0][0])}"
    parts = " and ".join(
        f"{_tiles_label(tiles)} from " + ("your rack" if source is _RACK else label(source))
        for source, tiles in action.parts
    )
    if action.type != StepType.FORM_NEW_SET:
        verb = "Place" if action.type == StepType.PLACE_FROM_RACK else "Move"
        return f"{verb} {parts} onto {label(action.target)}"
    return f"Form a new {_kind(table.final[action.target])} with {parts}"


def _group_by_origin(
    tiles: list[Tile], origin: dict[str, str | None]
) -> list[tuple[str | None, list[Tile]]]:
    """Group tiles by where they started, in first-seen order."""
    groups: dict[str | None, list[Tile]] = {}
    for tile in tiles:
        groups.setdefault(origin[tile.id], []).append(tile)
    return list(groups.items())


def _tile_label(tile: Tile) -> str:
    if tile.color == TileColor.JOKER:
        return "Joker"
    return f"{tile.color.value.capitalize()} {tile.value}"


def _tiles_label(tiles: list[Tile]) -> str:
    return ", ".join(_tile_label(t) for t in tiles)


def _kind(rummikub_set: Set) -> str:
    return {SetType.RUN: "run", SetType.GROUP: "group"}.get(rummikub_set.type, "set")


def _kind_now(original: Set, tiles: list[Tile]) -> str:
    """The kind of a set that may have changed: a group can end up as a run."""
    naturals = [tile for tile in tiles if tile.color != TileColor.JOKER]
    if len(naturals) >= 2:
        if len({tile.color for tile in naturals}) == 1:
            return "run"
        if len({tile.value for tile in naturals}) == 1:
            return "group"
    return _kind(original)

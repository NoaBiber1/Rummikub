"""A second, independent way to find the five best moves, used only by the tests.

The agent finds moves with an integer program (``rummikub_greedy``). This file
finds them with a dynamic program instead, so the tests can compare the two
answers. It shares no code with the agent and the agent never imports it. It
is too slow for crowded tables with jokers, which is why it is not the agent:
callers give it a time budget and skip the positions it cannot finish.

The idea
--------
Walk through the tile types in the order 1 red, 1 yellow, 1 blue, 1 black,
2 red, ... 13 black. For every number there is first one *group step*, which
decides how many tiles of each colour go into groups of that number, and then
one *colour step* per colour, which decides how many tiles of that colour and
number go into runs.

A *state* is everything the remaining steps need to know:

* ``runs``: for each colour, how many unfinished runs end at the last number
  laid, split by length: ``(one, two, long)`` = runs of length 1, of length 2,
  and of length 3 or more. Runs of length 1 or 2 must be continued; a run of
  3 or more may be continued or simply left as it is.
* ``pending``: tiles of the current number already promised to groups, for the
  colours whose colour step has not come yet.
* ``jokers``: jokers placed so far.
* ``points``: initial-meld points so far, capped at 30 (0 on ordinary turns).

Going forward builds every reachable state. Going backward, each state keeps
its five best distinct *completions*: what the rest of the walk can add, as
(tiles played, their value sum, exactly which hand tiles, how many hand
jokers). The start state's list is the answer. Two arrangements that play the
same hand tiles give the same completion, so they are merged, and a joker's
position on the table never makes two moves out of one.
"""

import time
from itertools import combinations, product

NUM_COLOURS = 4
NUM_NUMBERS = 13
JOKER = 52
JOKER_VALUE = 30
MELD_POINTS = 30
MAX_MOVES = 5
COLOURS = ("red", "yellow", "blue", "black")


class OutOfTime(Exception):
    """Raised when the dynamic program cannot finish inside its time budget."""


def _split_into_groups(real, jokers):
    """Return whether per-colour tile counts of one number plus jokers split exactly into groups."""
    if not any(real):
        return jokers == 0
    first = next(colour for colour in range(NUM_COLOURS) if real[colour])
    partners = [colour for colour in range(NUM_COLOURS) if colour != first and real[colour]]
    for size in (3, 4):
        for jokers_here in range(min(jokers, 2) + 1):
            wanted = size - jokers_here - 1
            if wanted < 0:
                continue
            for chosen in combinations(partners, wanted):
                rest = tuple(real[colour] - (colour == first or colour in chosen) for colour in range(NUM_COLOURS))
                if _split_into_groups(rest, jokers - jokers_here):
                    return True
    return False


# Every way to fill the groups of one number: (tiles per colour, jokers).
GROUP_CHOICES = [
    (tiles, jokers)
    for tiles in product(range(3), repeat=NUM_COLOURS)
    for jokers in range(3)
    if _split_into_groups(tiles, jokers)
]


def tile_counts(tiles):
    """Return the 53 counts (colour * 13 + number - 1, joker last) of a list of tiles."""
    counts = [0] * 53
    for tile in tiles:
        if tile == "J":
            counts[JOKER] += 1
        else:
            counts[COLOURS.index(tile[1]) * NUM_NUMBERS + tile[0] - 1] += 1
    return counts


def best_scores(hand, board, first_meld, seconds):
    """Return the ``(tiles played, value sum)`` of the five best moves, best first.

    Args:
        hand: List of the player's tiles.
        board: Flat list of the tiles on the table; assumed legal.
        first_meld: Whether the move must be an initial meld.
        seconds: Time budget.

    Raises:
        OutOfTime: If the budget runs out.
    """
    deadline = time.perf_counter() + seconds
    hand_counts = tile_counts(hand)
    board_counts = [0] * 53 if first_meld else tile_counts(board)
    layers, last_states = _forward(board_counts, hand_counts, first_meld, deadline)
    start = (((0, 0, 0),) * NUM_COLOURS, (0,) * NUM_COLOURS, 0, 0)
    completions = _backward(layers, last_states, board_counts[JOKER], first_meld, deadline).get(start, [])
    return [(count, value) for count, value, _, _ in completions if count > 0][:MAX_MOVES]


def _forward(board, hand, first_meld, deadline):
    """Build every reachable state, step by step.

    Returns:
        ``(layers, last_states)``. Each layer is ``(number, edges)`` where
        ``edges[state]`` lists ``(next state, hand tiles of this type played or
        None on a group step, hand jokers played)``.
    """
    # Two extra empty numbers after 13 so that "the next two numbers" always exist.
    low = [[board[c * 13 + n] for c in range(NUM_COLOURS)] for n in range(NUM_NUMBERS)] + [[0] * 4, [0] * 4]
    high = [[board[c * 13 + n] + hand[c * 13 + n] for c in range(NUM_COLOURS)] for n in range(NUM_NUMBERS)] + [[0] * 4, [0] * 4]
    board_jokers = board[JOKER]
    all_jokers = board_jokers + hand[JOKER]
    frontier = [(((0, 0, 0),) * NUM_COLOURS, (0,) * NUM_COLOURS, 0, 0)]
    layers = []
    for n in range(NUM_NUMBERS):
        number = n + 1
        here, after, after_two = high[n], high[n + 1], high[n + 2]
        choices = [(tiles, jokers) for tiles, jokers in GROUP_CHOICES if all(tiles[c] <= here[c] for c in range(NUM_COLOURS))]

        # Group step: decide the groups of this number.
        edges = {}
        reached = {}
        for state in frontier:
            if time.perf_counter() > deadline:
                raise OutOfTime
            runs, _, jokers, points = state
            jokers_left = all_jokers - jokers
            out = []
            for tiles, group_jokers in choices:
                if group_jokers > jokers_left:
                    continue
                # Every short run needs a tile of this number; what the real
                # tiles cannot cover must come from the jokers that are left.
                needed = 0
                for c in range(NUM_COLOURS):
                    one, two, _long = runs[c]
                    needed += max(0, one + two - (here[c] - tiles[c]))
                if needed > jokers_left - group_jokers:
                    continue
                new_points = min(MELD_POINTS, points + number * (sum(tiles) + group_jokers)) if first_meld else 0
                next_state = (runs, tiles, jokers + group_jokers, new_points)
                reached[next_state] = True
                hand_jokers = max(0, jokers + group_jokers - board_jokers) - max(0, jokers - board_jokers)
                out.append((next_state, None, hand_jokers))
            edges[state] = out
        layers.append((number, edges))
        frontier = list(reached)

        # Colour steps: decide the runs of this number, one colour at a time.
        for c in range(NUM_COLOURS):
            edges = {}
            reached = {}
            for state in frontier:
                if time.perf_counter() > deadline:
                    raise OutOfTime
                runs, pending, jokers, points = state
                one, two, long = runs[c]
                in_groups = pending[c]
                pending_after = pending[:c] + (0,) + pending[c + 1:]
                must_continue = one + two
                jokers_left = all_jokers - jokers
                out = []
                for real in range(max(0, low[n][c] - in_groups), here[c] - in_groups + 1):
                    for run_jokers in range(jokers_left + 1):
                        in_runs = real + run_jokers
                        if in_runs < must_continue:
                            continue
                        # Long runs are continued before any new run is started.
                        continued_long = min(long, in_runs - must_continue)
                        started = in_runs - must_continue - continued_long
                        # The new short runs need tiles of the next two numbers.
                        needed = max(0, started + one - after[c]) + max(0, started - after_two[c])
                        if needed > jokers_left - run_jokers:
                            continue
                        new_runs = runs[:c] + ((started, one, two + continued_long),) + runs[c + 1:]
                        new_points = min(MELD_POINTS, points + number * in_runs) if first_meld else 0
                        next_state = (new_runs, pending_after, jokers + run_jokers, new_points)
                        reached[next_state] = True
                        hand_jokers = max(0, jokers + run_jokers - board_jokers) - max(0, jokers - board_jokers)
                        out.append((next_state, real + in_groups - low[n][c], hand_jokers))
                edges[state] = out
            layers.append((number, edges))
            frontier = list(reached)
    return layers, frontier


def _backward(layers, last_states, board_jokers, first_meld, deadline):
    """Return, for every state of the first layer, its best distinct completions.

    A completion is ``(tiles played, value sum, hand tiles played per remaining
    type, hand jokers played)``. Six are kept per state rather than five,
    because on an ordinary turn "play nothing" is one of them.
    """
    best = {}
    for state in last_states:
        runs, _, jokers, points = state
        short_runs_left = any(one or two for one, two, _long in runs)
        if short_runs_left or jokers < board_jokers or (first_meld and points < MELD_POINTS):
            continue
        best[state] = [(0, 0, (), 0)]
    for number, edges in reversed(layers):
        best_here = {}
        for state, out in edges.items():
            if time.perf_counter() > deadline:
                raise OutOfTime
            found = {}
            for next_state, played, hand_jokers in out:
                for count, value, tiles, jokers in best.get(next_state, ()):
                    if played is not None:
                        tiles = (played,) + tiles
                        count += played
                        value += played * number
                    key = (tiles, jokers + hand_jokers)
                    if key not in found:
                        found[key] = (-(count + hand_jokers), -(value + JOKER_VALUE * hand_jokers), tiles, jokers + hand_jokers)
            if found:
                ranked = sorted(found.values())[:MAX_MOVES + 1]
                best_here[state] = [(-count, -value, tiles, jokers) for count, value, tiles, jokers in ranked]
        best = best_here
    return best

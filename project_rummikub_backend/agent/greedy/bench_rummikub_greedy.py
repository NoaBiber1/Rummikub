"""Timing test of the greedy agent: every fixture state solved as a first call.

Run from this folder::

    python bench_rummikub_greedy.py

The states are those of ``fixtures/ilp_reference.json``: positions from all
stages of play, random positions, a stress set (both jokers in play, crowded
tables, the largest hands) and small rule cases. They are solved in random
order by a new ``GreedySolver`` each, so no state can profit from an earlier
one. The agent keeps nothing between calls; the only things built once per
process are the template catalogue and the HiGHS library itself, and their
one-time cost is printed apart.

Every answer is also checked: index 0 must have the tiles and value sum the
fixture recorded for the original single-move agent, every move must pass
``rummikub_check``, and the list must be ordered, free of repeated moves and
at most five long. The script exits with status 1 if any check fails or any
call takes longer than the time limit.

Options: ``--seed N`` changes the random order; ``--sample N`` times only N
randomly chosen states; ``--with-sets`` also gives the agent the sets on the
table, which adds the step that puts those sets back into each board.

The fixture stores every board as loose tiles. With ``--with-sets`` each
board first gets a set structure: the arrangement the agent's own model finds
for the board alone (computed before the timing starts). The report then also
says how many of those sets move 1 leaves unchanged, with and without the
sets being given.
"""

import argparse
import json
import os
import platform
import random
import statistics
import sys
import time
from collections import Counter
from importlib import metadata
from pathlib import Path

FIXTURE_PATH = Path(__file__).resolve().parent / "fixtures" / "ilp_reference.json"
JOKER_TILE = "J"
STAGE_ORDER = ("pre_meld", "early", "middle", "late")
SOURCE_ORDER = ("game", "random", "stress", "rules")


def load_fixture():
    """Return ``(meta, states)`` with every tile back in the agent's format."""
    with open(FIXTURE_PATH, encoding="utf-8") as file:
        fixture = json.load(file)
    for state in fixture["states"]:
        for name in ("hand", "board"):
            state[name] = [tile if tile == JOKER_TILE else tuple(tile) for tile in state[name]]
    return fixture["meta"], fixture["states"]


def add_table_sets(states):
    """Give every state a ``sets`` entry: one legal arrangement of its board.

    The arrangement is the one the agent's model finds for the board with no
    hand tile added. An empty board has no sets.
    """
    import rummikub_greedy
    from rummikub_melds import catalogue
    from rummikub_tiles import canonical_tile, count_types, parse_tile

    for state in states:
        state["sets"] = []
        if not state["board"]:
            continue
        board_counts = count_types([parse_tile(tile) for tile in state["board"]])
        table = rummikub_greedy._TableModel(catalogue(), board_counts, rummikub_greedy.NO_TILES)
        if table.solve(time.perf_counter() + 60) != rummikub_greedy.OPTIMAL:
            raise RuntimeError(f"no arrangement found for the board of state {state['id']}")
        state["sets"] = [[canonical_tile(tile_type) for tile_type in layout] for layout in table.sets()]


def count_unchanged_sets(table_sets, s_board):
    """Return how many of the table's sets are on the new board with exactly the same tiles."""
    on_board = Counter(frozenset(Counter(tile_set).items()) for tile_set in s_board)
    count = 0
    for tile_set in table_sets:
        same_tiles = frozenset(Counter(tile_set).items())
        if on_board[same_tiles] > 0:
            on_board[same_tiles] -= 1
            count += 1
    return count


def jokers_in_play(state):
    """Return how many jokers the hand and board of a state hold together."""
    return state["hand"].count(JOKER_TILE) + state["board"].count(JOKER_TILE)


def find_answer_problems(state, result):
    """Return what is wrong with the agent's answer for a fixture state, as a list of sentences."""
    from rummikub_check import find_move_problem
    from rummikub_greedy import DRAW, MAX_MOVES

    moves = [] if result == DRAW else result
    problems = []
    best = (moves[0].numOfTails, moves[0].valueSum) if moves else (0, 0)
    if best != (state["ilp_tiles"], state["ilp_value"]):
        problems.append(f"index 0 is {best}, the fixture has {(state['ilp_tiles'], state['ilp_value'])}")
    if len(moves) > MAX_MOVES:
        problems.append(f"{len(moves)} moves returned")
    scores = [(move.numOfTails, move.valueSum) for move in moves]
    if scores != sorted(scores, reverse=True):
        problems.append(f"moves are not in rank order: {scores}")
    played = [frozenset(Counter(move.action).items()) for move in moves]
    if len(set(played)) != len(played):
        problems.append("two moves play the same hand tiles")
    for move in moves:
        problem = find_move_problem(state["hand"], state["board"], move, state["first_meld"])
        if problem:
            problems.append(f"illegal move: {problem}")
    return problems


def run_states(states, seed, with_sets=False):
    """Solve every state once, in random order, each with a new solver.

    Args:
        states: The fixture states.
        seed: Seed of the random order.
        with_sets: Also give the agent each state's ``sets`` (see
            ``add_table_sets``).

    Returns:
        One dict per state, in the order given: ``ms`` (wall time of the
        call), ``moves`` (how many were returned), ``timed_out``,
        ``problems`` and ``first_board`` (the board of move 1, or ``None``).
    """
    from rummikub_greedy import DRAW, TIME_LIMIT_SECONDS, GreedySolver

    order = list(range(len(states)))
    random.Random(seed).shuffle(order)
    results = [None] * len(states)
    for index in order:
        state = states[index]
        solver = GreedySolver()
        start = time.perf_counter()
        result = solver.solve(state["hand"], state["board"], state["first_meld"], state["sets"] if with_sets else None)
        seconds = time.perf_counter() - start
        problems = find_answer_problems(state, result)
        if seconds > TIME_LIMIT_SECONDS:
            problems.append(f"took {seconds:.3f} s, over the {TIME_LIMIT_SECONDS} s limit")
        results[index] = {
            "ms": 1000 * seconds,
            "moves": 0 if result == DRAW else len(result),
            "timed_out": solver.timed_out,
            "problems": problems,
            "first_board": None if result == DRAW else result[0].sBoard,
        }
    return results


def print_unchanged_sets(states, results):
    """Print how many table sets move 1 leaves unchanged, with the sets given and without.

    Only ordinary turns that have a move and a board count. Every state is
    solved once more here, without the sets, outside the timing.
    """
    from rummikub_greedy import GreedySolver

    sets_total = unchanged_with = unchanged_without = 0
    for state, result in zip(states, results):
        if state["first_meld"] or not state["sets"] or result["first_board"] is None:
            continue
        without = GreedySolver().solve(state["hand"], state["board"])
        sets_total += len(state["sets"])
        unchanged_with += count_unchanged_sets(state["sets"], result["first_board"])
        unchanged_without += count_unchanged_sets(state["sets"], without[0].sBoard)
    if not sets_total:
        return
    print(
        f"\ntable sets left unchanged by move 1 (ordinary turns with a move, {sets_total} sets in all):\n"
        f"  with the sets given   : {unchanged_with} ({100 * unchanged_with / sets_total:.0f}%)\n"
        f"  without the sets given: {unchanged_without} ({100 * unchanged_without / sets_total:.0f}%)"
    )


def percentile(sorted_values, fraction):
    """Return the nearest-rank percentile of an ascending list."""
    index = min(len(sorted_values) - 1, max(0, round(fraction * len(sorted_values)) - 1))
    return sorted_values[index]


def print_row(label, states, results):
    """Print one line of the timing table for a group of states."""
    if not states:
        return
    times = sorted(result["ms"] for result in results)
    before = [state["ilp_ms"] for state in states]
    fallbacks = sum(1 for result in results if result["timed_out"])
    print(
        f"{label:20s}{len(times):6d}{statistics.fmean(times):9.1f}{statistics.median(times):9.1f}"
        f"{percentile(times, 0.95):9.1f}{percentile(times, 0.99):9.1f}{times[-1]:9.1f}"
        f"{fallbacks:6d}   |{statistics.fmean(before):8.1f}{max(before):9.1f}"
    )


def print_report(states, results):
    """Print the timing table: all states, then by jokers in play, stage and source."""
    print(
        f"{'':20s}{'states':>6s}{'mean':>9s}{'median':>9s}{'p95':>9s}{'p99':>9s}{'max':>9s}{'fall':>6s}"
        f"   |{'before:':>8s}{'':9s}"
    )
    print(
        f"{'':20s}{'':6s}{'ms':>9s}{'ms':>9s}{'ms':>9s}{'ms':>9s}{'ms':>9s}{'back':>6s}"
        f"   |{'mean':>8s}{'max':>9s}"
    )

    def group(label, keep):
        chosen = [index for index, state in enumerate(states) if keep(state)]
        print_row(label, [states[index] for index in chosen], [results[index] for index in chosen])

    group("all states", lambda state: True)
    for jokers in (0, 1, 2):
        group(f"jokers in play: {jokers}", lambda state: jokers_in_play(state) == jokers)
    for stage in STAGE_ORDER:
        group(f"stage: {stage}", lambda state: state["stage"] == stage)
    for source in SOURCE_ORDER:
        group(f"source: {source}", lambda state: state["source"] == source)
    group("initial meld turns", lambda state: state["first_meld"])
    group("ordinary turns", lambda state: not state["first_meld"])
    print(
        "'before' is the original agent's time for its single best move on the same state,\n"
        "recorded when the fixture was built. 'fallback' counts calls that ran out of time."
    )


def print_slowest(states, results, how_many):
    """Print the slowest calls with what made each position large."""
    print(f"\nslowest {how_many} calls:")
    slowest = sorted(range(len(states)), key=lambda index: -results[index]["ms"])[:how_many]
    for index in slowest:
        state = states[index]
        print(
            f"  {results[index]['ms']:8.1f} ms  state {state['id']:4d}  {state['source']:6s} {state['stage']:8s} "
            f"hand {len(state['hand']):2d}  board {len(state['board']):2d}  jokers {jokers_in_play(state)}  "
            f"moves {results[index]['moves']}"
        )


def main():
    """Time the agent on the fixture and print the report."""
    parser = argparse.ArgumentParser(description="Time the greedy agent on the fixture states as first calls.")
    parser.add_argument("--seed", type=int, default=0, help="seed of the random order")
    parser.add_argument("--sample", type=int, default=0, help="time only this many randomly chosen states")
    parser.add_argument("--with-sets", action="store_true", help="also give the agent the sets on the table")
    arguments = parser.parse_args()

    start = time.perf_counter()
    import rummikub_greedy

    import_ms = 1000 * (time.perf_counter() - start)
    start = time.perf_counter()
    rummikub_greedy.GreedySolver().solve([(4, "red"), (9, "blue")], [(5, "red"), (6, "red"), (7, "red")])
    first_call_ms = 1000 * (time.perf_counter() - start)

    meta, states = load_fixture()
    if arguments.sample:
        states = random.Random(arguments.seed).sample(states, min(arguments.sample, len(states)))

    print(f"machine : {platform.platform()}, {platform.processor()}, {os.cpu_count()} logical CPUs")
    print(f"software: Python {platform.python_version()}, highspy {metadata.version('highspy')}")
    print(f"run     : {time.strftime('%Y-%m-%d %H:%M')}, directly in this process, {len(states)} states, random order (seed {arguments.seed})")
    print(f"limit   : {rummikub_greedy.TIME_LIMIT_SECONDS} s per call, up to {rummikub_greedy.MAX_MOVES} moves per call")
    print(f"start-up, paid once per process and not charged to any state: importing the agent {import_ms:.0f} ms, ")
    print(f"          the very first call (a one-tile move, starts HiGHS) {first_call_ms:.1f} ms")
    if arguments.with_sets:
        add_table_sets(states)
        print("sets    : every board is given to the agent as sets as well (--with-sets)")
    print()

    results = run_states(states, arguments.seed, arguments.with_sets)
    print_report(states, results)
    print_slowest(states, results, 8)
    if arguments.with_sets:
        print_unchanged_sets(states, results)

    failed = [(state, result) for state, result in zip(states, results) if result["problems"]]
    fallbacks = sum(1 for result in results if result["timed_out"])
    over_limit = sum(1 for result in results if result["ms"] > 1000 * rummikub_greedy.TIME_LIMIT_SECONDS)
    print(f"\ncalls over the limit: {over_limit}   fallback fired: {fallbacks}   states with a failed check: {len(failed)}")
    for state, result in failed[:20]:
        print(f"  state {state['id']}: {'; '.join(result['problems'])}")
    if failed:
        sys.exit(1)
    print("every answer passed: index 0 equals the fixture, every move is legal, lists are ordered, distinct and at most 5 long")


if __name__ == "__main__":
    main()

"""Time POST /solve on varied game states, and check every answer.

Run from project_rummikub_backend/ (it needs requirements-dev.txt):

    python bench_solve_route.py
    python bench_solve_route.py --states 100      # a quicker run

Every state goes through the real route with FastAPI's test client, so no
server has to be started. For each request three times are taken:

* request: the whole call, JSON encoding and decoding included;
* execution_time_ms: what the route reports: the agent, the conversion to
  physical tiles and the solution steps of every move;
* agent: the time inside the agent's ``get_move`` alone.

"conversion + steps" is execution_time_ms minus the agent's time.

The states are random but seeded: ordinary boards, crowded boards, a stress
group with large racks and both jokers, and first melds. Every board has a
real set structure, so the report also says how many of the table's sets
move 1 leaves unchanged. After the timing every answer is checked completely
(the same check as tests/test_solve_moves.py). The script exits with status 1
if a request takes longer than the agent's time limit or a time-out is
reported.

The agent's own timing test, on its 2,716 fixture positions, is
agent/greedy/bench_rummikub_greedy.py.
"""

import argparse
import logging
import platform
import random
import statistics
import sys
import time
from collections import Counter
from importlib import metadata
from pathlib import Path

BACKEND_FOLDER = Path(__file__).resolve().parent
sys.path.insert(0, str(BACKEND_FOLDER))
sys.path.insert(0, str(BACKEND_FOLDER / "tests"))

from fastapi.testclient import TestClient  # noqa: E402

import solver  # noqa: E402
from auth import require_uid  # noqa: E402
from main import app  # noqa: E402
from rummikub_greedy import TIME_LIMIT_SECONDS  # noqa: E402
from test_solve_moves import _check_answer, _random_state  # noqa: E402

# (group name, share of the states, sets on the board, rack size, chance of a joker in a set, first meld)
GROUPS = [
    ("ordinary", 0.50, (0, 8), (1, 14), 0.1, False),
    ("crowded", 0.25, (10, 22), (6, 25), 0.3, False),
    ("stress", 0.10, (18, 24), (25, 40), 0.5, False),
    ("first meld", 0.15, (0, 8), (8, 14), 0.1, True),
]

# The time spent inside the agent, one entry per get_move call.
agent_seconds = []
real_get_move = solver.get_move


def timed_get_move(*arguments):
    """Call the agent and note how long it took."""
    start = time.perf_counter()
    try:
        return real_get_move(*arguments)
    finally:
        agent_seconds.append(time.perf_counter() - start)


def build_states(count, seed):
    """Return ``count`` seeded states as (group, state, first_meld), in random order."""
    rng = random.Random(seed)
    states = []
    for group, share, sets, rack, joker_chance, first_meld in GROUPS:
        for _ in range(round(share * count)):
            state = _random_state(rng, rng.randint(*sets), rng.randint(*rack), joker_chance)
            states.append((group, state, first_meld))
    rng.shuffle(states)
    return states


def percentile(sorted_values, fraction):
    """Return the nearest-rank percentile of an ascending list."""
    index = min(len(sorted_values) - 1, max(0, round(fraction * len(sorted_values)) - 1))
    return sorted_values[index]


def print_row(label, values):
    """Print one line of the timing table."""
    values = sorted(values)
    print(
        f"{label:28s}{len(values):6d}{statistics.fmean(values):9.1f}{statistics.median(values):9.1f}"
        f"{percentile(values, 0.95):9.1f}{percentile(values, 0.99):9.1f}{values[-1]:9.1f}"
    )


def count_unchanged_sets(state, move):
    """Return how many sets of the state's board are in the move's board with the same tiles in the same order."""
    after = [[tile["id"] for tile in rummikub_set["tiles"]] for rummikub_set in move["board"]]
    return sum(1 for rummikub_set in state.board if [tile.id for tile in rummikub_set.tiles] in after)


def main():
    """Time the route and print the report."""
    parser = argparse.ArgumentParser(description="Time POST /solve on varied game states.")
    parser.add_argument("--states", type=int, default=400, help="number of states (default 400)")
    parser.add_argument("--seed", type=int, default=7122026, help="seed of the random states")
    arguments = parser.parse_args()

    # The route logs every request; that would be timed too.
    logging.disable(logging.INFO)
    solver.get_move = timed_get_move
    # Every route but /health needs a Firebase ID token; the bench runs as a
    # fixed user instead.
    app.dependency_overrides[require_uid] = lambda: "bench"
    client = TestClient(app)
    states = build_states(arguments.states, arguments.seed)

    print(f"machine : {platform.platform()}, {platform.processor()}")
    print(
        f"software: Python {platform.python_version()}, highspy {metadata.version('highspy')}, "
        f"fastapi {metadata.version('fastapi')}"
    )
    print(f"run     : {time.strftime('%Y-%m-%d %H:%M')}, {len(states)} states (seed {arguments.seed}), one request each")
    print(f"limit   : the agent's {TIME_LIMIT_SECONDS} s per call")

    # One request first: it pays the start-up of the route and of HiGHS.
    first_state = states[0][1].model_dump(mode="json")
    start = time.perf_counter()
    client.post("/solve", json=first_state)
    print(f"start-up: the first request of the process took {1000 * (time.perf_counter() - start):.0f} ms; it is not in the table\n")

    results = []
    for group, state, first_meld in states:
        payload = state.model_dump(mode="json")
        if first_meld:
            payload["first_meld"] = True
        calls_before = len(agent_seconds)
        start = time.perf_counter()
        response = client.post("/solve", json=payload)
        request_ms = 1000 * (time.perf_counter() - start)
        if response.status_code != 200:
            raise SystemExit(f"/solve answered {response.status_code}: {response.text}")
        body = response.json()
        results.append({
            "group": group,
            "state": state,
            "first_meld": first_meld,
            "body": body,
            "request_ms": request_ms,
            "execution_ms": body["execution_time_ms"],
            "agent_ms": 1000 * sum(agent_seconds[calls_before:]),
        })

    print(f"{'':28s}{'states':>6s}{'mean':>9s}{'median':>9s}{'95%':>9s}{'99%':>9s}{'max':>9s}   (ms)")
    print_row("request, all states", [r["request_ms"] for r in results])
    for group, _, _, _, _, _ in GROUPS:
        print_row(f"request, {group}", [r["request_ms"] for r in results if r["group"] == group])
    print_row("execution_time_ms", [r["execution_ms"] for r in results])
    print_row("agent (get_move) alone", [r["agent_ms"] for r in results])
    print_row("conversion + steps", [max(0.0, r["execution_ms"] - r["agent_ms"]) for r in results])

    moves_per_answer = Counter(len(r["body"]["moves"]) for r in results)
    board_tiles = [sum(len(rummikub_set.tiles) for rummikub_set in r["state"].board) for r in results]
    rack_tiles = [len(r["state"].rack) for r in results]
    print(f"\nmoves per answer: {dict(sorted(moves_per_answer.items()))}")
    print(f"largest board: {max(board_tiles)} tiles; largest rack: {max(rack_tiles)} tiles")

    sets_total = unchanged = 0
    for r in results:
        if r["first_meld"] or not r["body"]["moves"]:
            continue
        sets_total += len(r["state"].board)
        unchanged += count_unchanged_sets(r["state"], r["body"]["moves"][0])
    if sets_total:
        print(
            f"sets of the table that move 1 leaves unchanged (ordinary turns with a move): "
            f"{unchanged} of {sets_total} ({100 * unchanged / sets_total:.0f}%)"
        )

    print("\nslowest 5 requests:")
    for r in sorted(results, key=lambda r: -r["request_ms"])[:5]:
        tiles_on_board = sum(len(rummikub_set.tiles) for rummikub_set in r["state"].board)
        print(
            f"  {r['request_ms']:8.1f} ms  {r['group']:10s} board {tiles_on_board:2d}  rack {len(r['state'].rack):2d}  "
            f"moves {len(r['body']['moves'])}  (agent {r['agent_ms']:.1f} ms)"
        )

    limit_ms = 1000 * TIME_LIMIT_SECONDS
    over_limit = sum(1 for r in results if r["request_ms"] > limit_ms)
    timed_out = sum(1 for r in results if r["body"]["timed_out"])
    print(f"\nrequests over the agent's limit of {limit_ms:.0f} ms: {over_limit}   answers flagged timed_out: {timed_out}")

    # Every answer is checked completely, after the timing.
    solver.get_move = real_get_move
    for r in results:
        _check_answer(r["group"], r["state"], r["first_meld"], r["body"])
    print(
        f"all {len(results)} answers passed the full check: legal boards, rank order, ids from 1, counts, "
        "value sums, every tile id conserved, steps that lead to the board"
    )
    if over_limit or timed_out:
        sys.exit(1)


if __name__ == "__main__":
    main()

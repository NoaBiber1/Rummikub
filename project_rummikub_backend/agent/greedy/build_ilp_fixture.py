"""Record of how ``fixtures/ilp_reference.json`` was built. Not runnable against the current agent.

The fixture holds game states with the answer and the runtime of the ORIGINAL
greedy agent: the one that returned a single best move, through PuLP (git
commit 0376cd8 of ``rummikub_greedy.py``). It was built with this script on
2026-12-05, before the agent was changed to return five moves. The tests of
the current agent read the fixture and require index 0 of every answer to
have the same number of tiles and value sum.

The script is kept so that the origin of the fixture can be checked: where
the states come from, how the stages are defined, and how the times were
taken. To run it again, put the original ``rummikub_greedy.py`` and
``test_rummikub_greedy.py`` of that commit next to it; with the current files
it stops at once, because rebuilding the reference from the agent under test
would prove nothing.

Where the states come from:

* ``game``: complete games of 2 to 4 players. Each player plays the agent's
  move, but with some probability "holds back" and draws instead, as a human
  might. Holding back produces large hands next to a crowded table, which pure
  greedy play never reaches. Every position a player faces is a candidate, and
  an equal number is drawn at random from each stage of play.
* ``random``: a random legal table and a random hand, not taken from any game.
* ``stress``: the hardest cases: both jokers in play, a crowded table and the
  largest hands.
* ``rules``: small hand-built positions, one rule each.

Each state was solved once by the original agent with every cache off, in
random order, so each time is a first call on an unrelated state.
"""

import json
import os
import platform
import random
import time
import unittest
from collections import Counter
from pathlib import Path

import rummikub_greedy

if not hasattr(rummikub_greedy, "REQUIRED_PULP"):
    raise SystemExit(
        "build_ilp_fixture.py needs the original single-move agent (git commit 0376cd8) "
        "and PuLP; see the note at the top of this file."
    )

import pulp

from rummikub_greedy import DRAW, GreedySolver
from rummikub_tiles import COLORS
from test_rummikub_greedy import check_move

SEED = 20261205
JOKER = "J"
JOKER_VALUE = 30
HAND_AT_START = 14
FIXTURE_PATH = Path(__file__).resolve().parent / "fixtures" / "ilp_reference.json"

# Stage of play. Before the initial meld is its own stage; after it, the
# number of tiles on the table says how far the game has gone.
PRE_MELD = "pre_meld"
EARLY = "early"
MIDDLE = "middle"
LATE = "late"
STAGES = (PRE_MELD, EARLY, MIDDLE, LATE)
EARLY_MAX_BOARD_TILES = 20
MIDDLE_MAX_BOARD_TILES = 50

GAMES = 48
STATES_PER_STAGE = 450
MAX_TURNS_PER_GAME = 600
HOLD_BACK_CHOICES = (0.0, 0.0, 0.25, 0.5, 0.7, 0.85)
RANDOM_STATES = 400
DENSE_STATES = 120

R, Y, B, K = COLORS


def stage_of(board, first_meld):
    """Return the stage of play of a position."""
    if first_meld:
        return PRE_MELD
    if len(board) <= EARLY_MAX_BOARD_TILES:
        return EARLY
    if len(board) <= MIDDLE_MAX_BOARD_TILES:
        return MIDDLE
    return LATE


def value_sum(tiles):
    """Return the sum of the tile values, a joker counting 30."""
    return sum(JOKER_VALUE if tile == JOKER else tile[0] for tile in tiles)


def full_deck():
    """Return the 106 tiles of the game."""
    return [(value, color) for color in COLORS for value in range(1, 14)] * 2 + [JOKER, JOKER]


# ---------------------------------------------------------------- game states


def play_game(rng, solver, players, hold_back):
    """Play one game and return every ``(hand, board, first_meld)`` a player faced.

    Args:
        rng: Random generator.
        solver: The ILP agent choosing the moves.
        players: Number of players, 2 to 4.
        hold_back: Per player, the probability of drawing although a move exists.
    """
    deck = full_deck()
    rng.shuffle(deck)
    hands = [deck[i * HAND_AT_START:(i + 1) * HAND_AT_START] for i in range(players)]
    deck = deck[players * HAND_AT_START:]
    board = []
    melded = [False] * players
    passes = 0
    positions = []
    for turn in range(MAX_TURNS_PER_GAME):
        if passes >= players or not all(hands):
            break
        me = turn % players
        positions.append((list(hands[me]), list(board), not melded[me]))
        result = solver.solve(hands[me], board, not melded[me])
        if result == DRAW or rng.random() < hold_back[me]:
            if deck:
                hands[me].append(deck.pop())
                passes = 0
            else:
                passes += 1
        else:
            hands[me] = result.hand
            board = [tile for tile_set in result.sBoard for tile in tile_set]
            rng.shuffle(board)
            melded[me] = True
            passes = 0
    return positions


def game_states(rng):
    """Return an equal random sample of game positions from each stage of play."""
    solver = GreedySolver()
    by_stage = {stage: [] for stage in STAGES}
    for _ in range(GAMES):
        players = rng.choice((2, 3, 4))
        hold_back = [rng.choice(HOLD_BACK_CHOICES) for _ in range(players)]
        for hand, board, first_meld in play_game(rng, solver, players, hold_back):
            by_stage[stage_of(board, first_meld)].append((hand, board, first_meld))
    states = []
    for stage in STAGES:
        found = by_stage[stage]
        print(f"  game positions in stage {stage}: {len(found)}")
        for hand, board, first_meld in rng.sample(found, min(STATES_PER_STAGE, len(found))):
            states.append(("game", hand, board, first_meld))
    return states


# -------------------------------------------------------------- random states


def random_set(rng, top, colors, longest_run):
    """Return a random legal set without jokers, values limited to ``1..top``."""
    if rng.random() < 0.4:
        value = rng.randint(1, top)
        size = rng.choice((3, 4)) if len(colors) >= 4 else 3
        return [(value, color) for color in rng.sample(colors, size)]
    length = rng.randint(3, min(longest_run, top))
    start = rng.randint(1, top - length + 1)
    color = rng.choice(colors)
    return [(value, color) for value in range(start, start + length)]


def random_state(rng, board_tiles, hand_size, board_jokers, hand_jokers, top=13, colors=COLORS):
    """Return ``(hand, board)``: a random legal table and a random hand from the tiles left.

    The table is built set by set until it holds about ``board_tiles`` tiles.
    A joker replaces one tile of a set, which keeps the set legal. The flat
    board is shuffled, because the agent receives it without set structure.

    Args:
        rng: Random generator.
        board_tiles: Wanted number of tiles on the table.
        hand_size: Wanted number of tiles in the hand, jokers included.
        board_jokers: Jokers to put on the table (none if the table stays empty).
        hand_jokers: Jokers to put in the hand.
        top: Highest tile value used.
        colors: Colours used.
    """
    colors = list(colors)
    pool = Counter({(value, color): 2 for color in colors for value in range(1, top + 1)})
    board = []
    jokers_to_place = board_jokers
    for _ in range(60 * (board_tiles + 1)):
        if len(board) >= board_tiles:
            break
        candidate = random_set(rng, top, colors, 9)
        jokers_here = 0
        if jokers_to_place:
            jokers_here = 2 if jokers_to_place == 2 and rng.random() < 0.2 else 1
            for position in rng.sample(range(len(candidate)), jokers_here):
                candidate[position] = JOKER
        need = Counter(tile for tile in candidate if tile != JOKER)
        if any(pool[tile] < count for tile, count in need.items()):
            continue
        pool -= need
        jokers_to_place -= jokers_here
        board.extend(candidate)
    rng.shuffle(board)
    rest = list(pool.elements())
    rng.shuffle(rest)
    hand = rest[:max(0, hand_size - hand_jokers)] + [JOKER] * hand_jokers
    rng.shuffle(hand)
    return hand, board


def split_jokers(rng, on_board_rate, in_hand_rate):
    """Return ``(board jokers, hand jokers)`` with each joker placed independently."""
    board_jokers = hand_jokers = 0
    for _ in range(2):
        draw = rng.random()
        if draw < on_board_rate:
            board_jokers += 1
        elif draw < on_board_rate + in_hand_rate:
            hand_jokers += 1
    return board_jokers, hand_jokers


def random_states(rng):
    """Return positions that come from no game: any table size with any hand size."""
    states = []
    for _ in range(RANDOM_STATES):
        board_jokers, hand_jokers = split_jokers(rng, 0.35, 0.2)
        hand, board = random_state(rng, rng.randint(0, 75), rng.randint(1, 22), board_jokers, hand_jokers)
        states.append(("random", hand, board, rng.random() < 0.25))
    for _ in range(DENSE_STATES):
        # Few values and colours: almost every hand tile touches the table,
        # which forces heavy rearrangement.
        board_jokers, hand_jokers = split_jokers(rng, 0.4, 0.3)
        hand, board = random_state(
            rng, rng.randint(6, 30), rng.randint(1, 9), board_jokers, hand_jokers, top=6, colors=COLORS[:3]
        )
        states.append(("random", hand, board, False))
    return states


# -------------------------------------------------------------- stress states

# (how many, table tiles, hand tiles, jokers on the table, jokers in hand, initial meld)
STRESS_FAMILIES = (
    (120, (50, 80), (14, 26), 2, 0, False),
    (60, (50, 80), (14, 26), 1, 1, False),
    (60, (50, 80), (14, 26), 0, 2, False),
    (40, (30, 60), (20, 40), 2, 0, False),
    (30, (0, 12), (25, 45), 0, 2, False),
    (30, (0, 12), (25, 45), 0, 2, True),
    (30, (50, 80), (14, 26), 2, 0, True),
)


def stress_states(rng):
    """Return the hardest positions: both jokers in play, crowded tables, the largest hands."""
    states = []
    for count, board_range, hand_range, board_jokers, hand_jokers, first_meld in STRESS_FAMILIES:
        for _ in range(count):
            hand, board = random_state(
                rng, rng.randint(*board_range), rng.randint(*hand_range), board_jokers, hand_jokers
            )
            states.append(("stress", hand, board, first_meld))
    return states


# --------------------------------------------------------------- rule states


def rule_states():
    """Return small hand-built positions, each exercising one rule."""
    seven_run = [(value, R) for value in range(1, 8)]
    four_group_and_run = [(5, R), (5, B), (5, Y), (5, K), (6, R), (7, R), (8, R)]
    cases = [
        ([], [(1, R), (2, R), (3, R)], False),
        ([], [], False),
        ([(5, R), (6, R), (7, R), (1, B)], [], False),
        ([(1, R), (5, B), (9, K)], [(3, Y), (4, Y), (5, Y)], False),
        ([(2, B), (2, Y)], [(1, R), (2, R), (3, R)], False),
        ([(4, R)], four_group_and_run, False),
        ([(4, B), (4, Y)], seven_run, False),
        ([(4, R), (7, B), (7, K)], [(3, R), JOKER, (5, R)], False),
        ([JOKER, JOKER, (7, Y)], [], False),
        ([(12, R), (13, R), (1, R)], [], False),
        ([(12, R), (13, R), JOKER], [], False),
        ([(5, R), (5, R), (5, B)], [], False),
        ([(5, R), (5, R), (5, B), JOKER], [], False),
        ([(value, K) for value in range(13, 0, -1)], [], False),
        ([(8, R)], seven_run, False),
        ([(1, R), (2, R), (12, R), (13, R), JOKER], [], False),
        ([(5, R), (6, R), (7, R), JOKER], [], False),
        ([(10, R), (11, R), (12, R)], [], True),
        ([(9, R), JOKER, (11, R)], [], True),
        ([(8, R), JOKER, (10, R)], [], True),
        ([JOKER, JOKER, (13, B)], [], True),
        ([JOKER, JOKER, (5, B)], [], True),
        ([(1, R), (2, R), (3, R), (9, B), (9, Y), (9, K)], [], True),
        ([(13, R)], [(10, R), (11, R), (12, R)], True),
        ([(13, R)], [(10, R), (11, R), (12, R)], False),
        ([(13, R), (13, B), (13, Y), (2, K)], [(1, R), (2, R), (3, R), (4, B), (4, Y), (4, K), JOKER], True),
    ]
    return [("rules", hand, board, first_meld) for hand, board, first_meld in cases]


# ------------------------------------------------------------------ recording


def first_solve_ms():
    """Return the time of the first ILP solve of the process.

    It also pays for starting HiGHS, a one-time cost that is reported apart
    and charged to no state. Must be called before any other solve.
    """
    solver = GreedySolver(cache_size=0)
    start = time.perf_counter()
    solver.solve([(4, R), (9, B)], [(5, R), (6, R), (7, R)])
    return 1000 * (time.perf_counter() - start)


def solve_all(states, rng):
    """Solve every state with the ILP agent, caches off, in random order.

    Each answer is also checked against the rules by the test suite's own
    checker, outside the timed part, so the reference itself is known legal.

    Returns:
        One dict per state, in the order given.
    """
    solver = GreedySolver(cache_size=0)
    checker = unittest.TestCase()
    order = list(range(len(states)))
    rng.shuffle(order)
    records = [None] * len(states)
    for index in order:
        source, hand, board, first_meld = states[index]
        start = time.perf_counter()
        result = solver.solve(hand, board, first_meld)
        elapsed_ms = 1000 * (time.perf_counter() - start)
        check_move(checker, hand, board, result, first_meld)
        action = [] if result == DRAW else result.action
        records[index] = {
            "id": index,
            "source": source,
            "stage": stage_of(board, first_meld),
            "first_meld": first_meld,
            "hand": hand,
            "board": board,
            "ilp_tiles": len(action),
            "ilp_value": value_sum(action),
            "ilp_ms": round(elapsed_ms, 3),
        }
    return records


def machine_description():
    """Return the machine and software the timings were taken on."""
    import highspy

    return {
        "platform": platform.platform(),
        "processor": platform.processor(),
        "logical_cpus": os.cpu_count(),
        "python": platform.python_version(),
        "pulp": pulp.__version__,
        "highspy": getattr(highspy, "__version__", "unknown"),
    }


def write_fixture(records, startup_ms):
    """Write the fixture with one state per line."""
    meta = {
        "description": "Game states with the ILP greedy agent's best move: tiles moved, their value sum "
        "(joker = 30) and the ILP runtime as a first call with caches off, in random order.",
        "seed": SEED,
        "created": time.strftime("%Y-%m-%d"),
        "machine": machine_description(),
        "ilp_startup_ms": round(startup_ms, 3),
        "stages": {
            PRE_MELD: "first_meld is true",
            EARLY: f"at most {EARLY_MAX_BOARD_TILES} tiles on the table",
            MIDDLE: f"{EARLY_MAX_BOARD_TILES + 1} to {MIDDLE_MAX_BOARD_TILES} tiles on the table",
            LATE: f"more than {MIDDLE_MAX_BOARD_TILES} tiles on the table",
        },
        "tile_format": "[number, color] or \"J\"; board is flat",
    }
    FIXTURE_PATH.parent.mkdir(exist_ok=True)
    lines = ",\n".join("  " + json.dumps(record, separators=(",", ":")) for record in records)
    text = '{"meta": ' + json.dumps(meta, indent=1) + ',\n "states": [\n' + lines + "\n ]}\n"
    FIXTURE_PATH.write_text(text, encoding="utf-8")


def summarise(records):
    """Print how many states each source and stage has, and the ILP timings."""
    print(f"{len(records)} states")
    for field in ("source", "stage"):
        for name, count in sorted(Counter(record[field] for record in records).items()):
            times = [record["ilp_ms"] for record in records if record[field] == name]
            print(f"  {field} {name:9s} n={count:5d}  ILP mean {sum(times) / count:7.2f} ms  max {max(times):8.2f} ms")
    times = [record["ilp_ms"] for record in records]
    draws = sum(1 for record in records if record["ilp_tiles"] == 0)
    print(f"  all: ILP mean {sum(times) / len(times):.2f} ms, max {max(times):.2f} ms; {draws} draws")


def main():
    """Generate the states, solve them with the ILP agent and write the fixture."""
    startup_ms = first_solve_ms()
    rng = random.Random(SEED)
    print("playing games ...")
    states = game_states(rng) + random_states(rng) + stress_states(rng) + rule_states()
    print(f"solving {len(states)} states with the ILP agent ...")
    records = solve_all(states, random.Random(SEED + 1))
    write_fixture(records, startup_ms)
    summarise(records)
    print(f"ILP start-up (first solve of the process): {startup_ms:.1f} ms")
    print(f"written: {FIXTURE_PATH}")


if __name__ == "__main__":
    main()

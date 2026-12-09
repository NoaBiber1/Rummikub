"""Tests for the greedy Rummikub agent (integer program solved by HiGHS, five best moves).

Three independent references are used.

* An exhaustive search written here from first principles (``oracle_turn``,
  ``oracle_initial``). It shares no code with the agent: it uses runs of any
  length, reads jokers at explicit positions, and decides by recursion over
  the tiles. On small hands it judges every subset of the hand, which gives
  the true list of best moves by brute force.
* The fixture ``fixtures/ilp_reference.json``: 2,716 states with the answer of
  the original single-move agent. Index 0 of every answer must match it.
* A dynamic program (``dp_reference_for_tests``) that finds the five best
  moves in a completely different way.

Every move the agent returns is also checked against the rules by
``rummikub_check`` (the same check the agent runs before returning a move).

Run with ``python -m unittest test_rummikub_greedy -v`` (about 8 minutes).
The fixture test solves all 2,716 states and prints the timing table.
"""

import itertools
import random
import sys
import time
import unittest
from collections import Counter
from functools import lru_cache
from itertools import combinations
from pathlib import Path

# ``greedy_advisor.py``, the agent's entry point, is in the folder above this one.
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import bench_rummikub_greedy as bench
import dp_reference_for_tests as dp_reference
import rummikub_greedy
import rummikub_put_back
from greedy_advisor import get_move
from rummikub_check import find_move_problem
from rummikub_greedy import DRAW, MAX_MOVES, GreedySolver, MoveResult, greedy_move

COLORS = ("red", "yellow", "blue", "black")
JOKER = "J"
FIRST_MELD_POINTS = 30
NEG = float("-inf")
R, Y, B, K = COLORS


def key(tile):
    """Return the oracle's type index for a test tile: ``(value, colour)`` or ``"J"``."""
    if tile == JOKER:
        return 52
    value, color = tile
    return COLORS.index(color) * 13 + value - 1


def counts(tiles):
    """Return the 53-slot count tuple of a list of test tiles."""
    out = [0] * 53
    for tile in tiles:
        out[key(tile)] += 1
    return tuple(out)


def sets_through(first, avail):
    """Return every legal set that contains real type ``first`` and fits in ``avail``.

    ``first`` must be the lowest-indexed real type still available, so no
    real tile of its colour lies below it and every run through it can have
    only jokers beneath it.

    Returns:
        A list of ``(types, points)`` pairs, jokers counted at the value they hold.
    """
    value, color = first % 13 + 1, first // 13
    jokers = avail[52]
    found = []
    others = [c for c in range(4) if c != color and avail[c * 13 + value - 1]]
    for r in range(len(others) + 1):
        for chosen in combinations(others, r):
            for extra in range(jokers + 1):
                size = 1 + r + extra
                if 3 <= size <= 4:
                    tiles = [first] + [c * 13 + value - 1 for c in chosen] + [52] * extra
                    found.append((tiles, value * size))
    for lead in range(jokers + 1):
        low = value - lead
        if low < 1:
            break
        stack = [(value + 1, [52] * lead + [first], lead)]
        while stack:
            nxt, tiles, used = stack.pop()
            if len(tiles) >= 3:
                found.append((tiles, sum(range(low, low + len(tiles)))))
            if nxt > 13:
                continue
            real = color * 13 + nxt - 1
            if avail[real]:
                stack.append((nxt + 1, tiles + [real], used))
            if used < jokers:
                stack.append((nxt + 1, tiles + [52], used + 1))
    return found


def take(avail, must, tiles):
    """Remove ``tiles`` from ``avail``, crediting each against the compulsory counts ``must``."""
    a, m = list(avail), list(must)
    for t in tiles:
        a[t] -= 1
        m[t] = max(m[t] - 1, 0)
    return tuple(a), tuple(m)


class OracleGaveUp(Exception):
    """Raised when the exhaustive search exceeds its state budget on a position."""


def oracle_turn(board_tiles, hand_tiles, budget=None):
    """Return the most hand tiles an ordinary turn can place, or ``None`` if the board is illegal.

    Args:
        board_tiles: Every tile on the table, as a flat list.
        hand_tiles: The player's tiles.
        budget: Maximum number of distinct search states to evaluate, or
            ``None`` for no limit.

    Raises:
        OracleGaveUp: If the search needs more than ``budget`` states.
    """
    states = [0]

    @lru_cache(maxsize=None)
    def best(avail, must):
        """Most tiles placeable from ``avail`` while placing every copy counted in ``must``."""
        states[0] += 1
        if budget is not None and states[0] > budget:
            raise OracleGaveUp
        first = next((t for t in range(52) if avail[t]), None)
        if first is None:
            return 0 if must[52] == 0 else NEG
        score = NEG
        if avail[first] > must[first]:
            a = list(avail)
            a[first] -= 1
            score = best(tuple(a), must)
        for tiles, _ in sets_through(first, avail):
            rest = best(*take(avail, must, tiles))
            if rest != NEG:
                score = max(score, len(tiles) + rest)
        return score

    board = counts(board_tiles)
    hand = counts(hand_tiles)
    total = best(tuple(b + h for b, h in zip(board, hand)), board)
    return None if total == NEG else total - len(board_tiles)


def oracle_initial(hand_tiles):
    """Return the most tiles an initial meld of new hand-only sets worth 30+ can place, or 0."""

    @lru_cache(maxsize=None)
    def best(avail, need):
        """Most tiles placeable from ``avail`` in sets worth at least ``need`` points in total."""
        first = next((t for t in range(52) if avail[t]), None)
        if first is None:
            return 0 if need == 0 else NEG
        a = list(avail)
        a[first] -= 1
        score = best(tuple(a), need)
        for tiles, points in sets_through(first, avail):
            rest = best(take(avail, avail, tiles)[0], max(0, need - points))
            if rest != NEG:
                score = max(score, len(tiles) + rest)
        return score

    total = best(counts(hand_tiles), FIRST_MELD_POINTS)
    return 0 if total == NEG else total


def penalty_points(tiles):
    """Return the value sum of test tiles: face value, joker 30."""
    return sum(30 if t == JOKER else t[0] for t in tiles)


def is_subsequence(part, whole):
    """Return ``True`` if ``part`` appears in ``whole`` in order, by identity."""
    it = iter(whole)
    return all(any(x is y for y in it) for x in part)


def flatten(sets):
    """Return the tiles of a list of sets as one flat list."""
    return [tile for tile_set in sets for tile in tile_set]


def scores_of(result):
    """Return the ``(tiles played, value sum)`` of each move of an answer; empty for a draw."""
    return [] if result == DRAW else [(move.numOfTails, move.valueSum) for move in result]


def check_answer(case, hand, board, result, first_meld=False):
    """Assert every rule-level property of an answer and return the tiles played by its best move.

    Each move must pass ``rummikub_check``; the tiles left and the tiles
    played must keep the hand's order; the list must be in rank order, hold no
    two moves that play the same hand tiles, and be at most five long.
    """
    if result == DRAW:
        case.assertEqual(result, "Draw a tile")
        return 0
    case.assertIsInstance(result, list)
    case.assertTrue(1 <= len(result) <= MAX_MOVES)
    for move in result:
        case.assertIsInstance(move, MoveResult)
        case.assertIsNone(find_move_problem(hand, board, move, first_meld))
        case.assertTrue(is_subsequence(move.hand, hand))
        case.assertTrue(is_subsequence(move.action, hand))
    scores = scores_of(result)
    case.assertEqual(scores, sorted(scores, reverse=True), "moves are not in rank order")
    played = [frozenset(Counter(move.action).items()) for move in result]
    case.assertEqual(len(set(played)), len(played), "two moves play the same hand tiles")
    return result[0].numOfTails


def random_set(rng, top, colors):
    """Return a random legal set laid out in order, before any jokers are substituted."""
    if rng.random() < 0.4:
        value = rng.randint(1, top)
        chosen = rng.sample(colors, rng.choice([3, 4]) if len(colors) >= 4 else 3)
        return [(value, c) for c in chosen]
    length = rng.randint(3, min(7, top))
    start = rng.randint(1, top - length + 1)
    color = rng.choice(colors)
    return [(v, color) for v in range(start, start + length)]


def random_position(rng, top, n_colors, n_sets, hand_size, joker_rate, hand_jokers=0):
    """Return ``(hand, board_sets)`` drawn without replacement from a full two-copy tile set.

    Args:
        rng: Random generator.
        top: Highest tile value used.
        n_colors: Number of colours used.
        n_sets: Number of sets on the board.
        hand_size: Number of tiles in the hand.
        joker_rate: Chance of each joker replacing a tile of a board set.
        hand_jokers: Jokers forced into the hand, if the board left that many.
    """
    colors = list(COLORS[:n_colors])
    pool = Counter({(v, c): 2 for c in colors for v in range(1, top + 1)})
    pool[JOKER] = 2
    board = []
    for _ in range(40 * n_sets):
        if len(board) == n_sets:
            break
        candidate = random_set(rng, top, colors)
        for _ in range(2):
            if rng.random() < joker_rate:
                candidate[rng.randrange(len(candidate))] = JOKER
        need = Counter(candidate)
        if rummikub_set_is_illegal(candidate) or any(pool[t] < k for t, k in need.items()):
            continue
        pool -= need
        board.append(candidate)
    forced = min(hand_jokers, pool[JOKER], hand_size)
    pool[JOKER] -= forced
    rest = list(pool.elements())
    rng.shuffle(rest)
    hand = rest[:hand_size - forced] + [JOKER] * forced
    rng.shuffle(hand)
    return hand, board


def rummikub_set_is_illegal(tiles):
    """Return whether ``tiles``, in the order given, is neither a legal group nor a legal run."""
    from rummikub_check import set_points

    return set_points(tiles) is None


def sub_hands(hand):
    """Return every non-empty selection of hand tiles, equal selections once, as tile lists."""
    kinds = sorted(Counter(hand).items(), key=lambda item: key(item[0]))
    selections = []
    for amounts in itertools.product(*(range(copies + 1) for _, copies in kinds)):
        tiles = [tile for (tile, _), amount in zip(kinds, amounts) for _ in range(amount)]
        if tiles:
            selections.append(tiles)
    return selections


def brute_force_moves(hand, board, first_meld, budget):
    """Return every legal move as a set of played-tile multisets, judged by the exhaustive oracle.

    A selection of hand tiles is a legal ordinary move when the board plus
    the selection splits into legal sets, and a legal initial meld when the
    selection alone forms sets worth at least 30 points using all its tiles.

    Raises:
        OracleGaveUp: If the oracle needs more than ``budget`` states for a selection.
    """
    legal = set()
    for selection in sub_hands(hand):
        if first_meld:
            is_legal = oracle_initial(selection) == len(selection)
        else:
            is_legal = oracle_turn(board + selection, [], budget) is not None
        if is_legal:
            legal.add(frozenset(Counter(selection).items()))
    return legal


class RuleScenarios(unittest.TestCase):
    """Hand-built positions with known answers, one rule at a time."""

    def play(self, hand, board, first_meld=False):
        """Solve, check the answer against the rules, and return it."""
        result = greedy_move(hand, board, first_meld)
        check_answer(self, hand, board, result, first_meld)
        return result

    def test_empty_hand_draws(self):
        """With nothing in hand the answer is the draw string."""
        self.assertEqual(self.play([], [(1, R), (2, R), (3, R)]), DRAW)
        self.assertEqual(self.play([], []), DRAW)

    def test_new_run_from_hand(self):
        """A run held entirely in hand is laid down and the stray tile kept."""
        result = self.play([(5, R), (6, R), (7, R), (1, B)], [])
        self.assertEqual(len(result), 1)
        self.assertEqual(result[0].numOfTails, 3)
        self.assertEqual(result[0].valueSum, 18)
        self.assertEqual(result[0].hand, [(1, B)])

    def test_nothing_playable_draws(self):
        """Unrelated tiles produce the draw string."""
        self.assertEqual(self.play([(1, R), (5, B), (9, K)], [(3, Y), (4, Y), (5, Y)]), DRAW)

    def test_board_tiles_cannot_return_to_hand(self):
        """Taking R2 for a group would strand R1 and R3, so nothing is playable."""
        self.assertEqual(self.play([(2, B), (2, Y)], [(1, R), (2, R), (3, R)]), DRAW)

    def test_take_from_four_group_to_extend_run(self):
        """R5 leaves a full four-group to extend a run downward with R4."""
        board = [(5, R), (5, B), (5, Y), (5, K), (6, R), (7, R), (8, R)]
        self.assertEqual(self.play([(4, R)], board)[0].numOfTails, 1)

    def test_split_long_run_around_new_group(self):
        """R4 leaves the middle of a seven-run to join B4 and Y4."""
        board = [(v, R) for v in range(1, 8)]
        self.assertEqual(self.play([(4, B), (4, Y)], board)[0].numOfTails, 2)

    def test_retrieve_joker_and_reuse_it(self):
        """R4 replaces the joker, which then completes a group of sevens."""
        result = self.play([(4, R), (7, B), (7, K)], [(3, R), JOKER, (5, R)])
        self.assertEqual(result[0].numOfTails, 3)

    def test_two_jokers_with_one_tile(self):
        """Two jokers and one real tile form a legal set."""
        result = self.play([JOKER, JOKER, (7, Y)], [])
        self.assertEqual((result[0].numOfTails, result[0].valueSum), (3, 67))

    def test_runs_do_not_wrap(self):
        """12-13-1 is not a run, but 12-13 with a joker is."""
        self.assertEqual(self.play([(12, R), (13, R), (1, R)], []), DRAW)
        self.assertEqual(self.play([(12, R), (13, R), JOKER], [])[0].numOfTails, 3)

    def test_group_needs_distinct_colours(self):
        """Two red fives cannot share a group; a joker rescues one of them."""
        self.assertEqual(self.play([(5, R), (5, R), (5, B)], []), DRAW)
        self.assertEqual(self.play([(5, R), (5, R), (5, B), JOKER], [])[0].numOfTails, 3)

    def test_full_thirteen_run_is_merged(self):
        """A whole colour is reported as one 13-tile run, not as atomic pieces."""
        result = self.play([(v, K) for v in range(13, 0, -1)], [])
        self.assertEqual(result[0].numOfTails, 13)
        self.assertEqual(result[0].sBoard, [[(v, K) for v in range(1, 14)]])

    def test_extension_reported_as_single_run(self):
        """Extending a seven-run yields one eight-run on the board."""
        result = self.play([(8, R)], [(v, R) for v in range(1, 8)])
        self.assertEqual(result[0].sBoard, [[(v, R) for v in range(1, 9)]])

    def test_tie_broken_by_value_sum(self):
        """Of two three-tile plays sharing the joker, the one with the higher value sum comes first."""
        result = self.play([(1, R), (2, R), (12, R), (13, R), JOKER], [])
        self.assertEqual(scores_of(result), [(3, 55), (3, 33)])
        self.assertEqual(Counter(result[0].action), Counter([(12, R), (13, R), JOKER]))
        self.assertEqual(Counter(result[1].action), Counter([(1, R), (2, R), JOKER]))

    def test_all_moves_listed_when_fewer_than_five(self):
        """Red 5-6-7-8 has exactly three moves: the run of four and the two runs of three."""
        result = self.play([(5, R), (6, R), (7, R), (8, R)], [])
        self.assertEqual(scores_of(result), [(4, 26), (3, 21), (3, 18)])

    def test_at_most_five_moves(self):
        """Red 1 to 7 has 16 moves; the best five are returned in order (1-2-3 with 5-6-7 is the 24)."""
        result = self.play([(v, R) for v in range(1, 8)], [])
        self.assertEqual(scores_of(result), [(7, 28), (6, 27), (6, 24), (6, 21), (5, 25)])

    def test_initial_meld_threshold(self):
        """The initial meld needs 30 points from the hand alone; jokers score as the tile they replace."""
        self.assertEqual(self.play([(10, R), (11, R), (12, R)], [], True)[0].numOfTails, 3)
        self.assertEqual(self.play([(9, R), JOKER, (11, R)], [], True)[0].numOfTails, 3)
        self.assertEqual(self.play([(8, R), JOKER, (10, R)], [], True), DRAW)
        self.assertEqual(self.play([JOKER, JOKER, (13, B)], [], True)[0].numOfTails, 3)
        self.assertEqual(self.play([JOKER, JOKER, (5, B)], [], True), DRAW)
        self.assertEqual(self.play([(1, R), (2, R), (3, R), (9, B), (9, Y), (9, K)], [], True)[0].numOfTails, 6)

    def test_initial_meld_ignores_board(self):
        """A tile that only fits a board set cannot count toward the initial meld."""
        board = [(10, R), (11, R), (12, R)]
        self.assertEqual(self.play([(13, R)], board, True), DRAW)
        self.assertEqual(self.play([(13, R)], board)[0].numOfTails, 1)

    def test_initial_meld_partitions_board_first(self):
        """The board comes back as legal sets of its own, followed by the new sets."""
        board = [(1, R), (2, R), (3, R), (4, B), (4, Y), (4, K), JOKER]
        result = self.play([(13, R), (13, B), (13, Y), (2, K)], board, True)
        self.assertEqual(result[0].numOfTails, 3)
        self.assertEqual(Counter(flatten(result[0].sBoard[-1:])), Counter([(13, R), (13, B), (13, Y)]))


class MoveIdentity(unittest.TestCase):
    """A move is the set of tiles taken from the hand, jokers included."""

    def test_joker_makes_a_different_move(self):
        """5-6-7 and 5-6-7 with the joker are two moves, each listed once."""
        hand = [(5, R), (6, R), (7, R), JOKER]
        result = greedy_move(hand, [])
        check_answer(self, hand, [], result)
        played = [Counter(move.action) for move in result]
        self.assertEqual(played[0], Counter(hand))
        self.assertEqual(sum(1 for tiles in played if tiles == Counter([(5, R), (6, R), (7, R)])), 1)
        self.assertEqual(scores_of(result), [(4, 48), (3, 43), (3, 42), (3, 41), (3, 18)])

    def test_joker_position_does_not_repeat_a_move(self):
        """The joker can sit before 12-13 or between other tiles; the move is still listed once."""
        hand = [(5, B), (6, B), JOKER]
        result = greedy_move(hand, [])
        self.assertEqual(scores_of(result), [(3, 41)])

    def test_two_copies_of_a_tile(self):
        """With two red fours, playing one of them is a single move, and playing both is another."""
        hand = [(4, R), (4, R), (5, R), (6, R), (5, R), (6, R)]
        result = greedy_move(hand, [])
        check_answer(self, hand, [], result)
        self.assertEqual(scores_of(result), [(6, 30), (3, 15)])
        self.assertEqual(Counter(result[1].action), Counter([(4, R), (5, R), (6, R)]))

    def test_board_arrangement_does_not_repeat_a_move(self):
        """The blue 4 can join the group or leave it complete; either way it is one move."""
        board = [(4, R), (4, Y), (4, K), (1, B), (2, B), (3, B)]
        hand = [(4, B)]
        result = greedy_move(hand, board)
        check_answer(self, hand, board, result)
        self.assertEqual(scores_of(result), [(1, 4)])


class InputFormat(unittest.TestCase):
    """Only "J" and (number, color) tuples in flat lists are accepted."""

    def test_rejects_every_other_tile_spelling(self):
        """Reversed tuples, strings, lists, mappings, wrong case, bools, floats and out-of-range values raise ValueError."""
        rejected = [
            ("red", 5),
            "5 red",
            "red5",
            [5, "red"],
            {"value": 5, "color": "red"},
            (5, "Red"),
            (5, "green"),
            (True, "red"),
            (5.0, "red"),
            (14, "red"),
            (0, "red"),
            (5, "red", 1),
            "j",
            "joker",
            "JOKER",
            None,
            52,
        ]
        for tile in rejected:
            with self.subTest(tile=tile):
                with self.assertRaises(ValueError):
                    greedy_move([tile], [])
                with self.assertRaises(ValueError):
                    greedy_move([], [tile, (1, R), (2, R)])

    def test_accepts_the_strict_format(self):
        """Every colour, both ends of the value range and the joker parse and play."""
        hand = [(1, c) for c in COLORS[:3]] + [(13, c) for c in COLORS] + [JOKER]
        self.assertEqual(greedy_move(hand, [])[0].numOfTails, 8)

    def test_board_sets_are_rejected(self):
        """A board given as nested sets is not a flat list of tiles."""
        with self.assertRaises(ValueError):
            greedy_move([(1, Y)], [[(5, R), (6, R), (7, R)]])

    def test_requires_lists(self):
        """Hand and board must be lists, not tuples, strings or None."""
        for hand, board in [(((5, R),), []), ([], ((5, R), (6, R), (7, R))), ("J", []), ([], None)]:
            with self.subTest(hand=hand, board=board):
                with self.assertRaises(TypeError):
                    greedy_move(hand, board)

    def test_rejects_too_many_copies(self):
        """A third copy of any tile, or a third joker, raises ValueError."""
        with self.assertRaises(ValueError):
            greedy_move([(5, R), (5, R)], [(5, R), (5, B), (5, Y)])
        with self.assertRaises(ValueError):
            greedy_move([JOKER, JOKER], [(5, R), JOKER, (7, R)])

    def test_output_reuses_caller_objects(self):
        """Every tile returned is one of the objects passed in."""
        hand = [(4, R), (9, B)]
        board = [(1, R), (2, R), (3, R)]
        move = greedy_move(hand, board)[0]
        self.assertIs(move.action[0], hand[0])
        self.assertIs(move.hand[0], hand[1])
        given = {id(t) for t in hand + board}
        self.assertTrue(all(id(t) in given for t in flatten(move.sBoard)))


class BoardValidation(unittest.TestCase):
    """The flat board must split completely and disjointly into legal sets."""

    def test_illegal_boards_raise_whatever_the_hand(self):
        """An unsplittable board raises even when the hand is empty or could complete it."""
        illegal = [
            [(5, R), (6, R)],
            [(5, R), (6, R), (7, R), (5, R)],
            [(5, R), (5, B), (5, B)],
            [(5, R), (6, B), (7, R)],
            [(12, R), (13, R), (1, R)],
            [(1, R), (2, R), (3, R), (4, R), (6, R), (7, R)],
            [JOKER],
            [(9, B)],
            [(5, R), (6, R), (7, R), (5, R), (6, R)],
        ]
        for board in illegal:
            for hand in ([], [(7, R)], [(5, B), (5, Y), (8, R)], [JOKER], [(10, B), (11, B), (12, B)]):
                with self.subTest(board=board, hand=hand):
                    with self.assertRaises(ValueError):
                        greedy_move(hand, board)
                    with self.assertRaises(ValueError):
                        greedy_move(hand, board, True)

    def test_legal_boards_pass(self):
        """Boards that do split, including ones needing jokers or long runs, are accepted."""
        legal = [
            [(5, R), (6, R), (7, R), (5, R), (6, R), (7, R)],
            [(1, R), JOKER, (3, R), (7, B), (7, Y), JOKER],
            [(v, B) for v in range(1, 14)],
            [(4, c) for c in COLORS] + [(5, R), (6, R)],
        ]
        for board in legal:
            with self.subTest(board=board):
                self.assertEqual(greedy_move([], board), DRAW)
                self.assertEqual(greedy_move([], board, True), DRAW)

    def test_matches_oracle_on_perturbed_boards(self):
        """On legal boards with a tile added, removed or swapped, validation agrees with the oracle.

        Each board is tried with an empty hand and with a hand that holds tiles,
        on an ordinary turn and on an initial meld.
        """
        rng = random.Random(8)
        solver = GreedySolver()
        decided = illegal = 0
        for _ in range(400):
            hand, sets = random_position(rng, 13, 4, rng.randint(1, 6), 5, 0.2)
            board = flatten(sets)
            pool = [(v, c) for c in COLORS for v in range(1, 14)]
            move = rng.random()
            if move < 0.35 and board:
                board.pop(rng.randrange(len(board)))
            elif move < 0.7:
                board.append(rng.choice(pool))
            elif board:
                board[rng.randrange(len(board))] = rng.choice(pool)
            if any(n > 2 for n in (Counter(board) + Counter(hand)).values()):
                continue
            try:
                expected_legal = oracle_turn(board, [], 60000) is not None
            except OracleGaveUp:
                continue
            decided += 1
            illegal += not expected_legal
            for tiles_in_hand in ([], hand):
                for first_meld in (False, True):
                    if expected_legal:
                        result = solver.solve(tiles_in_hand, board, first_meld)
                        check_answer(self, tiles_in_hand, board, result, first_meld)
                    else:
                        with self.assertRaises(ValueError, msg=f"illegal board accepted: {board}"):
                            solver.solve(tiles_in_hand, board, first_meld)
        self.assertGreater(decided, 300)
        self.assertGreater(illegal, 100)


class OracleCrossCheck(unittest.TestCase):
    """Randomised positions solved by both the agent and the exhaustive oracle."""

    def compare(self, seed, cases, top, n_colors, sets_range, hand_range, joker_rate, budget=None, share=0.9):
        """Require the best move to place as many tiles as the oracle on ``cases`` random positions.

        Positions on which the oracle exhausts ``budget`` are skipped; at least
        a ``share`` of them must still be verified.
        """
        rng = random.Random(seed)
        solver = GreedySolver()
        verified = plays = 0
        for _ in range(cases):
            hand, sets = random_position(
                rng, top, n_colors, rng.randint(*sets_range), rng.randint(*hand_range), joker_rate
            )
            board = flatten(sets)
            got = check_answer(self, hand, board, solver.solve(hand, board))
            try:
                expected = oracle_turn(board, hand, budget)
            except OracleGaveUp:
                continue
            self.assertEqual(got, expected, f"hand={hand} board={board}")
            verified += 1
            plays += got > 0
        self.assertGreaterEqual(verified, int(cases * share))
        self.assertGreater(plays, verified // 4)

    def test_dense_small_range(self):
        """Few values and colours force heavy rearrangement of the board."""
        self.compare(1, 300, 6, 3, (1, 6), (1, 8), 0.25)

    def test_full_tile_set(self):
        """Positions drawn from the complete 106-tile set."""
        self.compare(2, 300, 13, 4, (1, 6), (1, 10), 0.15)

    def test_crowded_tables(self):
        """Late-game tables of 6-10 sets with jokers about; the oracle settles about half in budget."""
        self.compare(4, 150, 13, 4, (6, 10), (4, 12), 0.3, budget=60000, share=0.4)

    def test_initial_meld(self):
        """Initial melds match the oracle and keep the board tiles in sets of their own."""
        rng = random.Random(3)
        solver = GreedySolver()
        melded = 0
        for _ in range(300):
            hand, sets = random_position(rng, 13, 4, rng.randint(0, 4), rng.randint(3, 14), 0.15)
            board = flatten(sets)
            got = check_answer(self, hand, board, solver.solve(hand, board, True), True)
            self.assertEqual(got, oracle_initial(hand), f"hand={hand}")
            melded += got > 0
        self.assertGreater(melded, 30)


class BruteForceTopFive(unittest.TestCase):
    """On small hands every selection of hand tiles is judged, giving the true list of best moves."""

    def compare(self, seed, cases, top, n_colors, sets_range, hand_range, first_meld):
        """Require the agent's list to equal the true best five on ``cases`` random positions.

        The true list comes from ``brute_force_moves``. Because moves with
        equal scores may be listed in any order, the lists are compared by
        score, and every move the agent returns must be one of the legal ones.
        A third of the positions get a joker forced into the hand.

        Returns:
            ``(positions checked, with a joker in hand or on the board, with five or more legal moves)``.
        """
        rng = random.Random(seed)
        solver = GreedySolver()
        checked = with_joker = with_five = 0
        for case in range(cases):
            hand, sets = random_position(
                rng, top, n_colors, rng.randint(*sets_range), rng.randint(*hand_range), 0.3, hand_jokers=1 if case % 3 == 0 else 0
            )
            board = flatten(sets)
            try:
                legal = brute_force_moves(hand, board, first_meld, 20000)
            except OracleGaveUp:
                continue
            result = solver.solve(hand, board, first_meld)
            check_answer(self, hand, board, result, first_meld)
            expected = sorted(
                ((sum(amount for _, amount in play), sum(penalty_points([tile]) * amount for tile, amount in play)) for play in legal),
                reverse=True,
            )[:MAX_MOVES]
            self.assertEqual(scores_of(result), expected, f"hand={hand} board={board} first_meld={first_meld}")
            if result != DRAW:
                for move in result:
                    self.assertIn(frozenset(Counter(move.action).items()), legal)
            checked += 1
            with_joker += JOKER in hand or JOKER in board
            with_five += len(legal) >= MAX_MOVES
        return checked, with_joker, with_five

    def test_ordinary_turns_dense(self):
        """Few values and colours: most hand tiles can be played in several ways."""
        checked, with_joker, with_five = self.compare(21, 250, 7, 3, (1, 5), (2, 8), False)
        self.assertGreater(checked, 200)
        self.assertGreater(with_joker, 100)
        self.assertGreater(with_five, 60)

    def test_ordinary_turns_full_set(self):
        """Positions from the complete tile set."""
        checked, with_joker, _ = self.compare(22, 200, 13, 4, (1, 5), (2, 8), False)
        self.assertGreater(checked, 150)
        self.assertGreater(with_joker, 80)

    def test_hand_only(self):
        """An empty board: every move is new sets from the hand."""
        checked, with_joker, with_five = self.compare(23, 200, 8, 3, (0, 0), (4, 9), False)
        self.assertGreater(checked, 190)
        self.assertGreater(with_joker, 50)
        self.assertGreater(with_five, 40)

    def test_initial_melds(self):
        """Initial melds: hand-only sets worth at least 30 points."""
        checked, with_joker, _ = self.compare(24, 250, 13, 3, (0, 3), (4, 10), True)
        self.assertGreater(checked, 240)
        self.assertGreater(with_joker, 100)


class DynamicProgramCrossCheck(unittest.TestCase):
    """The five best moves agree with a dynamic program that works in a completely different way."""

    def test_score_lists_match_on_fixture_states(self):
        """On a random sample of fixture states the two score lists are equal.

        The dynamic program is slow on crowded tables with jokers; positions
        it cannot finish in one second are skipped.
        """
        _, states = bench.load_fixture()
        rng = random.Random(5)
        solver = GreedySolver()
        compared = with_five = 0
        for state in rng.sample(states, 500):
            hand, board, first_meld = state["hand"], state["board"], state["first_meld"]
            try:
                expected = dp_reference.best_scores(hand, board, first_meld, 1.0)
            except dp_reference.OutOfTime:
                continue
            self.assertEqual(scores_of(solver.solve(hand, board, first_meld)), expected, f"state {state['id']}")
            compared += 1
            with_five += len(expected) == MAX_MOVES
        self.assertGreater(compared, 400)
        self.assertGreater(with_five, 100)


class Determinism(unittest.TestCase):
    """The same input always gives the same output, moves with equal scores included."""

    def test_same_answer_twice(self):
        """Solving a state again, with the same solver and with a new one, gives an identical answer."""
        _, states = bench.load_fixture()
        rng = random.Random(6)
        solver = GreedySolver()
        ties = 0
        for state in rng.sample(states, 150):
            hand, board, first_meld = state["hand"], state["board"], state["first_meld"]
            first = solver.solve(hand, board, first_meld)
            self.assertEqual(solver.solve(hand, board, first_meld), first)
            self.assertEqual(GreedySolver().solve(hand, board, first_meld), first)
            scores = scores_of(first)
            ties += len(set(scores)) < len(scores)
        self.assertGreater(ties, 10, "the sample should include answers with equally scored moves")

    def test_answer_does_not_depend_on_the_time_left(self):
        """A call that finishes well inside the limit gives the same answer whatever the limit is."""
        _, states = bench.load_fixture()
        rng = random.Random(12)
        sample = rng.sample(states, 150) + [s for s in states if s["source"] == "stress"][:50]
        solver = GreedySolver()
        real_limit = rummikub_greedy.TIME_LIMIT_SECONDS
        try:
            answers = []
            for limit in (real_limit, 10 * real_limit):
                rummikub_greedy.TIME_LIMIT_SECONDS = limit
                answers.append([solver.solve(s["hand"], s["board"], s["first_meld"]) for s in sample])
        finally:
            rummikub_greedy.TIME_LIMIT_SECONDS = real_limit
        self.assertEqual(answers[0], answers[1])

    def test_order_of_the_input_lists_does_not_change_the_moves(self):
        """Shuffling the hand and the board changes no move, only the order tiles are listed in."""
        _, states = bench.load_fixture()
        rng = random.Random(7)
        solver = GreedySolver()
        for state in rng.sample(states, 60):
            hand, board, first_meld = list(state["hand"]), list(state["board"]), state["first_meld"]
            first = solver.solve(hand, board, first_meld)
            rng.shuffle(hand)
            rng.shuffle(board)
            second = solver.solve(hand, board, first_meld)
            if first == DRAW:
                self.assertEqual(second, DRAW)
                continue
            self.assertEqual([Counter(move.action) for move in second], [Counter(move.action) for move in first])
            self.assertEqual(
                [sorted(map(sorted_tiles, move.sBoard)) for move in second],
                [sorted(map(sorted_tiles, move.sBoard)) for move in first],
            )


def sorted_tiles(tile_set):
    """Return a set's tiles as a tuple of type indices, kept in the set's own order."""
    return tuple(key(tile) for tile in tile_set)


class TimeLimit(unittest.TestCase):
    """A call returns within the limit and falls back to what it has when time runs out."""

    def tearDown(self):
        """Restore the real limit."""
        rummikub_greedy.TIME_LIMIT_SECONDS = self.real_limit

    def setUp(self):
        """Remember the real limit."""
        self.real_limit = rummikub_greedy.TIME_LIMIT_SECONDS

    def test_no_time_at_all_gives_a_draw(self):
        """With no time for even the board check the answer is the draw string, and the fallback is flagged."""
        rummikub_greedy.TIME_LIMIT_SECONDS = rummikub_greedy.RESERVED_SECONDS
        solver = GreedySolver()
        self.assertEqual(solver.solve([(4, R)], [(5, R), (6, R), (7, R)]), DRAW)
        self.assertTrue(solver.timed_out)
        self.assertEqual(solver.solve([(10, R), (11, R), (12, R)], [], True), DRAW)
        self.assertTrue(solver.timed_out)

    def test_short_limit_returns_a_legal_beginning_of_the_full_answer(self):
        """When time runs out mid-way the moves returned are legal and score as the first moves of the full answer.

        Scores are compared, not the moves themselves: a solver stopped close
        to its deadline may pick another of several equally good moves, or
        another arrangement of the table for the same move.
        """
        _, states = bench.load_fixture()
        heavy = [s for s in states if s["source"] == "stress" and not s["first_meld"] and s["ilp_tiles"] > 0][:25]
        solver = GreedySolver()
        full = [solver.solve(s["hand"], s["board"]) for s in heavy]
        cut_short = 0
        for limit_after_reserve in (0.02, 0.05, 0.1):
            rummikub_greedy.TIME_LIMIT_SECONDS = rummikub_greedy.RESERVED_SECONDS + limit_after_reserve
            for state, complete in zip(heavy, full):
                start = time.perf_counter()
                result = solver.solve(state["hand"], state["board"])
                seconds = time.perf_counter() - start
                self.assertLess(seconds, rummikub_greedy.TIME_LIMIT_SECONDS)
                check_answer(self, state["hand"], state["board"], result)
                if not solver.timed_out:
                    self.assertEqual(result, complete)
                    continue
                cut_short += 1
                moves = [] if result == DRAW else result
                self.assertLess(len(moves), MAX_MOVES)
                if len(moves) > 1:
                    # Two or more moves: each was proven best before the next was looked for.
                    self.assertEqual(scores_of(moves), scores_of(complete)[:len(moves)])
        self.assertGreater(cut_short, 10, "the short limits should cut some searches short")

    def test_limit_is_a_single_constant_of_three_seconds(self):
        """The limit the agent is built around is 3 seconds."""
        self.assertEqual(rummikub_greedy.TIME_LIMIT_SECONDS, 3.0)
        self.assertLess(rummikub_greedy.RESERVED_SECONDS, 1.0)


class TimeOutFlag(unittest.TestCase):
    """``get_move`` returns the answer together with a flag that says whether the time limit cut it short."""

    def setUp(self):
        """Remember the real limit."""
        self.real_limit = rummikub_greedy.TIME_LIMIT_SECONDS

    def tearDown(self):
        """Restore the real limit."""
        rummikub_greedy.TIME_LIMIT_SECONDS = self.real_limit

    def test_flag_is_false_on_normal_answers(self):
        """Moves, no move at all, and an initial meld: none of them is a time-out."""
        board = [(5, R), (6, R), (7, R)]
        result, timed_out = get_move([(4, R), (9, B)], board)
        self.assertFalse(timed_out)
        self.assertEqual(scores_of(result), [(1, 4)])
        self.assertEqual(get_move([(9, B)], board), (DRAW, False))
        self.assertEqual(get_move([], []), (DRAW, False))
        result, timed_out = get_move([(10, R), (11, R), (12, R)], board, True)
        self.assertFalse(timed_out)
        self.assertEqual(scores_of(result), [(3, 33)])
        self.assertEqual(get_move([(8, R), (9, R), (10, R)], [], True), (DRAW, False))

    def test_answer_is_the_solvers_answer(self):
        """The first part of the pair is exactly what ``GreedySolver.solve`` returns."""
        _, states = bench.load_fixture()
        for state in random.Random(4).sample(states, 40):
            hand, board, first_meld = state["hand"], state["board"], state["first_meld"]
            result, timed_out = get_move(hand, board, first_meld)
            self.assertFalse(timed_out)
            self.assertEqual(result, GreedySolver().solve(hand, board, first_meld))

    def test_flag_is_true_when_there_is_no_time_at_all(self):
        """Every one of these positions has a move; with no time the answer is the draw string, flagged."""
        rummikub_greedy.TIME_LIMIT_SECONDS = rummikub_greedy.RESERVED_SECONDS
        self.assertEqual(get_move([(4, R)], [(5, R), (6, R), (7, R)]), (DRAW, True))
        self.assertEqual(get_move([(5, R), (6, R), (7, R)], []), (DRAW, True))
        self.assertEqual(get_move([(10, R), (11, R), (12, R)], [], True), (DRAW, True))
        self.assertEqual(get_move([(10, R), (11, R), (12, R)], [(1, B), (2, B), (3, B)], True), (DRAW, True))

    def test_flag_is_true_on_a_list_cut_short(self):
        """With a short limit some answers are a shorter list of moves; exactly those are flagged."""
        _, states = bench.load_fixture()
        heavy = [s for s in states if s["source"] == "stress" and not s["first_meld"] and s["ilp_tiles"] > 0][:25]
        full = [get_move(s["hand"], s["board"]) for s in heavy]
        self.assertTrue(all(not timed_out for _, timed_out in full))
        shorter_lists = 0
        for limit_after_reserve in (0.02, 0.05, 0.1):
            rummikub_greedy.TIME_LIMIT_SECONDS = rummikub_greedy.RESERVED_SECONDS + limit_after_reserve
            for state, (complete, _) in zip(heavy, full):
                result, timed_out = get_move(state["hand"], state["board"])
                check_answer(self, state["hand"], state["board"], result)
                if not timed_out:
                    self.assertEqual(result, complete)
                    continue
                moves = [] if result == DRAW else result
                self.assertLess(len(moves), MAX_MOVES)
                shorter_lists += len(moves) > 0
        self.assertGreater(shorter_lists, 3, "the short limits should cut some lists short")

    def test_flag_belongs_to_its_own_call(self):
        """A call that timed out leaves nothing behind: the next call reports its own result."""
        rummikub_greedy.TIME_LIMIT_SECONDS = rummikub_greedy.RESERVED_SECONDS
        self.assertEqual(get_move([(4, R)], [(5, R), (6, R), (7, R)]), (DRAW, True))
        rummikub_greedy.TIME_LIMIT_SECONDS = self.real_limit
        result, timed_out = get_move([(4, R)], [(5, R), (6, R), (7, R)])
        self.assertFalse(timed_out)
        self.assertEqual(scores_of(result), [(1, 4)])


def unchanged_sets(table_sets, s_board):
    """Return how many of the table's sets are on the new board with exactly the same tiles."""
    on_board = Counter(frozenset(Counter(tile_set).items()) for tile_set in s_board)
    count = 0
    for tile_set in table_sets:
        same_tiles = frozenset(Counter(tile_set).items())
        if on_board[same_tiles] > 0:
            on_board[same_tiles] -= 1
            count += 1
    return count


def moves_of(result):
    """Return what identifies each move of an answer: tiles played, tiles left, count and value sum."""
    if result == DRAW:
        return DRAW
    return [(move.action, move.hand, move.numOfTails, move.valueSum) for move in result]


class BoardSets(unittest.TestCase):
    """Given the sets on the table, each board keeps the ones it can; the moves stay the same."""

    def test_sets_the_move_does_not_need_stay(self):
        """Three runs and a hand that fits them as groups: without the sets the runs are broken, with them they stay."""
        sets = [[(v, c) for v in (1, 2, 3)] for c in (R, B, K)]
        hand = [(1, Y), (2, Y), (3, Y)]
        without = GreedySolver().solve(hand, flatten(sets))
        self.assertEqual(unchanged_sets(sets, without[0].sBoard), 0)
        result = GreedySolver().solve(hand, flatten(sets), False, sets)
        check_answer(self, hand, flatten(sets), result)
        self.assertEqual(result[0].sBoard, sets + [[(1, Y), (2, Y), (3, Y)]])

    def test_a_kept_set_comes_back_in_the_order_it_was_given(self):
        """Kept sets are listed first, in table order, each with its tiles in the order given."""
        sets = [[(4, K), (4, B), (4, R)], [(9, Y), JOKER, (11, Y)], [(7, R), (8, R), (9, R)]]
        hand = [(10, R), (2, B)]
        result = GreedySolver().solve(hand, flatten(sets), False, sets)
        check_answer(self, hand, flatten(sets), result)
        self.assertEqual(result[0].sBoard, [sets[0], sets[1], [(7, R), (8, R), (9, R), (10, R)]])

    def test_moves_are_the_same_with_and_without_the_sets(self):
        """Random positions: identical moves in identical order, legal boards, and never fewer kept sets."""
        rng = random.Random(21)
        solver = GreedySolver()
        kept_without = kept_with = positions_with_a_move = 0
        for _ in range(150):
            hand, sets = random_position(rng, 13, 4, rng.randint(1, 10), rng.randint(1, 16), 0.2, rng.randint(0, 1))
            board = flatten(sets)
            without = solver.solve(hand, board)
            result = solver.solve(hand, board, False, sets)
            self.assertFalse(solver.timed_out)
            self.assertEqual(moves_of(result), moves_of(without), f"hand={hand} sets={sets}")
            check_answer(self, hand, board, result)
            if result == DRAW:
                continue
            positions_with_a_move += 1
            for move, move_without in zip(result, without):
                self.assertGreaterEqual(unchanged_sets(sets, move.sBoard), unchanged_sets(sets, move_without.sBoard))
            kept_without += unchanged_sets(sets, without[0].sBoard)
            kept_with += unchanged_sets(sets, result[0].sBoard)
        self.assertGreater(positions_with_a_move, 75)
        self.assertGreater(kept_with, kept_without)

    def test_initial_meld_moves_are_the_same_and_the_table_comes_back_as_given(self):
        """On an initial meld the board is exactly the table's sets, followed by the new sets."""
        rng = random.Random(22)
        solver = GreedySolver()
        melds = 0
        for _ in range(100):
            hand, sets = random_position(rng, 13, 4, rng.randint(0, 6), rng.randint(3, 14), 0.2)
            board = flatten(sets)
            without = solver.solve(hand, board, True)
            result = solver.solve(hand, board, True, sets)
            self.assertFalse(solver.timed_out)
            self.assertEqual(moves_of(result), moves_of(without))
            check_answer(self, hand, board, result, True)
            if result == DRAW:
                continue
            melds += 1
            for move in result:
                self.assertEqual(move.sBoard[:len(sets)], sets)
        self.assertGreater(melds, 10)

    def test_initial_meld_keeps_sets_the_solver_would_rearrange(self):
        """Three runs that the board's own model lays out as three groups come back as the runs."""
        sets = [[(v, c) for v in (1, 2, 3)] for c in (R, B, K)]
        hand = [(10, R), (11, R), (12, R), (2, Y)]
        without = GreedySolver().solve(hand, flatten(sets), True)
        self.assertEqual(unchanged_sets(sets, without[0].sBoard), 0)
        result = GreedySolver().solve(hand, flatten(sets), True, sets)
        self.assertEqual(result[0].sBoard, sets + [[(10, R), (11, R), (12, R)]])

    def test_a_set_that_is_not_legal_as_it_lies_is_not_kept(self):
        """A run given out of order cannot be kept; the other sets still are, and the moves do not change."""
        sets = [[(3, R), (1, R), (2, R)], [(5, B), (5, Y), (5, K)]]
        board = flatten(sets)
        for first_meld, hand in ((False, [(4, R), (9, K)]), (True, [(10, K), (11, K), (12, K)])):
            with self.subTest(first_meld=first_meld):
                solver = GreedySolver()
                result = solver.solve(hand, board, first_meld, sets)
                check_answer(self, hand, board, result, first_meld)
                self.assertEqual(moves_of(result), moves_of(solver.solve(hand, board, first_meld)))
                self.assertIn(sets[1], result[0].sBoard)
                self.assertNotIn(sets[0], result[0].sBoard)

    def test_sets_must_hold_exactly_the_tiles_of_the_board(self):
        """A missing tile, an extra tile, a wrong tile or a wrong type is refused."""
        board = [(1, R), (2, R), (3, R), (5, B), (5, Y), (5, K)]
        wrong = [
            [[(1, R), (2, R), (3, R)]],
            [[(1, R), (2, R), (3, R)], [(5, B), (5, Y), (5, K)], [(7, K), (8, K), (9, K)]],
            [[(1, R), (2, R), (4, R)], [(5, B), (5, Y), (5, K)]],
            [[(1, R), (2, R), (3, R)], [(5, B), (5, Y), "5 black"]],
        ]
        for sets in wrong:
            with self.subTest(sets=sets):
                with self.assertRaises(ValueError):
                    GreedySolver().solve([(4, R)], board, False, sets)
        for sets in (((1, R), (2, R), (3, R)), [((1, R), (2, R), (3, R)), [(5, B), (5, Y), (5, K)]], "sets"):
            with self.subTest(sets=sets):
                with self.assertRaises(TypeError):
                    GreedySolver().solve([(4, R)], board, False, sets)

    def test_empty_table(self):
        """No sets on an empty table is a valid input and changes nothing."""
        hand = [(5, R), (6, R), (7, R)]
        self.assertEqual(GreedySolver().solve(hand, [], False, []), GreedySolver().solve(hand, []))
        self.assertEqual(GreedySolver().solve(hand, [], True, []), DRAW)

    def test_same_answer_twice(self):
        """With the sets given the answer is still the same every time, boards included."""
        rng = random.Random(23)
        for _ in range(40):
            hand, sets = random_position(rng, 13, 4, rng.randint(1, 10), rng.randint(1, 16), 0.3)
            first = GreedySolver().solve(hand, flatten(sets), False, sets)
            self.assertEqual(GreedySolver().solve(hand, flatten(sets), False, sets), first)

    def test_advisor_and_wrapper_pass_the_sets_on(self):
        """``get_move`` and ``greedy_move`` take the sets as their fourth argument."""
        sets = [[(v, c) for v in (1, 2, 3)] for c in (R, B, K)]
        hand = [(1, Y), (2, Y), (3, Y)]
        result, timed_out = get_move(hand, flatten(sets), False, sets)
        self.assertFalse(timed_out)
        self.assertEqual(result[0].sBoard[:3], sets)
        self.assertEqual(greedy_move(hand, flatten(sets), False, sets), result)


class PutBack(unittest.TestCase):
    """The step that rearranges one board, and its small search, on their own."""

    def tearDown(self):
        """Restore what a test may have replaced."""
        rummikub_put_back.SEARCH_STEP_LIMIT = self.real_step_limit
        rummikub_greedy.put_back_board_sets = rummikub_put_back.put_back_board_sets

    def setUp(self):
        """Remember the real step limit."""
        self.real_step_limit = rummikub_put_back.SEARCH_STEP_LIMIT

    def lay_out(self, tiles):
        """Lay out test tiles; return the sets as tuples of type indices, or None."""
        return rummikub_put_back.lay_out(counts(tiles))

    def test_lay_out_small_piles(self):
        """Runs, groups, jokers, long runs in one piece, and piles that cannot be laid out."""
        types = lambda tiles: tuple(key(tile) for tile in tiles)
        self.assertEqual(self.lay_out([]), [])
        self.assertEqual(self.lay_out([(1, R), (2, R), (3, R)]), [types([(1, R), (2, R), (3, R)])])
        self.assertEqual(self.lay_out([(1, R), JOKER, (3, R)]), [types([(1, R), JOKER, (3, R)])])
        self.assertEqual(self.lay_out([(v, K) for v in range(7, 0, -1)]), [types([(v, K) for v in range(1, 8)])])
        two_sets = self.lay_out([(5, R), (5, B), (5, K), (9, Y), (10, Y), (11, Y), (12, Y)])
        self.assertEqual(two_sets, [types([(5, R), (5, B), (5, K)]), types([(9, Y), (10, Y), (11, Y), (12, Y)])])
        for pile in ([(1, R), (2, R)], [JOKER], [(1, R), (2, R), (4, R)], [(5, R), (5, R), (5, B)]):
            with self.subTest(pile=pile):
                self.assertIsNone(self.lay_out(pile))

    def test_every_layout_is_legal_and_uses_exactly_the_pile(self):
        """On random legal boards, whatever ``lay_out`` returns is a legal board of the same tiles."""
        rng = random.Random(24)
        found = 0
        for _ in range(200):
            _, sets = random_position(rng, 13, 4, rng.randint(1, 6), 0, 0.2)
            tiles = flatten(sets)
            layout = self.lay_out(tiles)
            if layout is None:
                continue
            found += 1
            self.assertEqual(Counter(flatten(layout)), Counter(key(tile) for tile in tiles))
            for tile_set in layout:
                back = ["J" if t == 52 else (t % 13 + 1, COLORS[t // 13]) for t in tile_set]
                self.assertFalse(rummikub_set_is_illegal(back), back)
        self.assertGreater(found, 150)

    def test_lay_out_gives_up_at_the_step_limit(self):
        """With no steps allowed nothing but the empty pile is laid out."""
        rummikub_put_back.SEARCH_STEP_LIMIT = 0
        self.assertIsNone(self.lay_out([(1, R), (2, R), (3, R)]))
        self.assertEqual(self.lay_out([]), [])

    def test_when_time_is_up_the_board_comes_back_as_it_was(self):
        """Past the deadline the solver's board is returned untouched; before it, the sets are put back."""
        groups = [tuple(key((v, c)) for c in (R, B, K)) for v in (1, 2, 3)]
        runs = [tuple(key((v, c)) for v in (1, 2, 3)) for c in (R, B, K)]
        self.assertIs(rummikub_put_back.put_back_board_sets(groups, runs, time.perf_counter()), groups)
        self.assertEqual(rummikub_put_back.put_back_board_sets(groups, runs, time.perf_counter() + 60), runs)

    def test_no_time_for_putting_back_is_not_a_time_out(self):
        """If the moves are found but no time is left for the boards, the answer is complete and not flagged."""
        def no_time_left(layouts, board_sets, deadline):
            return rummikub_put_back.put_back_board_sets(layouts, board_sets, time.perf_counter())

        sets = [[(v, c) for v in (1, 2, 3)] for c in (R, B, K)]
        hand = [(1, Y), (2, Y), (3, Y)]
        solver = GreedySolver()
        without = solver.solve(hand, flatten(sets))
        rummikub_greedy.put_back_board_sets = no_time_left
        result = solver.solve(hand, flatten(sets), False, sets)
        self.assertFalse(solver.timed_out)
        self.assertEqual(result, without)
        self.assertEqual(get_move(hand, flatten(sets), False, sets), (without, False))


class SolverFailure(unittest.TestCase):
    """A HiGHS outcome other than optimal, infeasible or out of time is never turned into an answer."""

    def test_unexpected_status_raises(self):
        """An unexpected solver status surfaces as RuntimeError."""
        import highspy

        original = highspy.Highs.getModelStatus
        highspy.Highs.getModelStatus = lambda self: highspy.HighsModelStatus.kUnbounded
        try:
            with self.assertRaises(RuntimeError):
                GreedySolver().solve([(4, R)], [(5, R), (6, R), (7, R)])
        finally:
            highspy.Highs.getModelStatus = original


class RulesCheckAtRuntime(unittest.TestCase):
    """A move that fails the rules check is reported as a bug and not returned."""

    def test_rejected_move_is_logged_and_dropped(self):
        """If the layout code produced an illegal board, the move would be logged and left out."""
        original = rummikub_greedy._TableModel.sets
        rummikub_greedy._TableModel.sets = lambda self: [layout[:-1] for layout in original(self)]
        try:
            with self.assertLogs("rummikub_greedy", level="ERROR") as logs:
                result = GreedySolver().solve([(4, R)], [(5, R), (6, R), (7, R)])
        finally:
            rummikub_greedy._TableModel.sets = original
        self.assertEqual(result, DRAW)
        self.assertIn("BUG", logs.output[0])

    def test_no_move_is_rejected_in_normal_use(self):
        """Across random positions the check never rejects a move."""
        rng = random.Random(9)
        solver = GreedySolver()
        with self.assertNoLogs("rummikub_greedy", level="ERROR"):
            for _ in range(150):
                hand, sets = random_position(rng, 13, 4, rng.randint(0, 8), rng.randint(1, 16), 0.3, rng.randint(0, 1))
                solver.solve(hand, flatten(sets), rng.random() < 0.3)


class SelfPlay(unittest.TestCase):
    """Complete two-player games between greedy players, every turn checked."""

    def test_games(self):
        """Each turn obeys the rules, and positions the oracle settles in budget match it."""
        rng = random.Random(11)
        solver = GreedySolver()
        verified = 0
        for _ in range(6):
            deck = [(v, c) for c in COLORS for v in range(1, 14)] * 2 + [JOKER, JOKER]
            rng.shuffle(deck)
            hands = [deck[:14], deck[14:28]]
            deck = deck[28:]
            board, melded, passes, turn = [], [False, False], 0, 0
            while passes < 2 and all(hands):
                me = turn % 2
                result = solver.solve(hands[me], board, not melded[me])
                check_answer(self, hands[me], board, result, not melded[me])
                if melded[me]:
                    try:
                        expected = oracle_turn(board, hands[me], 60000)
                    except OracleGaveUp:
                        expected = None
                    if expected is not None:
                        self.assertEqual(0 if result == DRAW else result[0].numOfTails, expected)
                        verified += 1
                if result == DRAW:
                    if deck:
                        hands[me].append(deck.pop())
                        passes = 0
                    else:
                        passes += 1
                else:
                    hands[me], board = result[0].hand, flatten(result[0].sBoard)
                    melded[me], passes = True, 0
                turn += 1
        self.assertGreater(verified, 20)


class Fixture(unittest.TestCase):
    """All 2,716 fixture states, each solved once as a first call and timed."""

    def test_every_state(self):
        """Index 0 equals the fixture, every move is legal, lists are well formed, and no call exceeds the limit.

        This is the same run as ``python bench_rummikub_greedy.py``; the
        timing table is printed. The fallback is expected never to fire.
        """
        _, states = bench.load_fixture()
        self.assertEqual(len(states), 2716)
        with self.assertNoLogs("rummikub_greedy", level="ERROR"):
            results = bench.run_states(states, seed=0)
        print()
        bench.print_report(states, results)
        bench.print_slowest(states, results, 5)
        failed = {state["id"]: result["problems"] for state, result in zip(states, results) if result["problems"]}
        self.assertEqual(failed, {})
        self.assertEqual(sum(1 for result in results if result["timed_out"]), 0, "the fallback fired")
        self.assertLess(max(result["ms"] for result in results), 1000 * rummikub_greedy.TIME_LIMIT_SECONDS)


if __name__ == "__main__":
    unittest.main()

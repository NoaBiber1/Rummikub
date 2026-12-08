"""Greedy Rummikub move finder: the five best moves of a position, by integer programming.

Usage::

    from rummikub_greedy import greedy_move, DRAW

    result = greedy_move(hand, board)
    if result == DRAW:
        ...
    else:
        for hand_left, action, sBoard, numOfTails, valueSum in result:
            ...

``hand`` and ``board`` are lists of tiles, each ``"J"`` or a tuple
``(number, color)`` (see ``rummikub_tiles``). ``board`` is flat: the tiles on
the table with no set structure. The answer is a list of up to five moves,
best first, or the string ``DRAW`` when no tile can be played. A plain-language
description with a worked example is in ``HOW_IT_WORKS.md``.

What a move is
--------------
A move is the set of tiles taken from the hand, jokers included. How the table
is arranged afterwards does not make a different move; one legal arrangement
is returned with each move. Moves are ranked by the number of tiles played,
then by the sum of their values (a joker counts 30).

The model
---------
After den Hertog and Hulshof, "Solving Rummikub problems by integer linear
programming", The Computer Journal 49(6), 2006. The catalogue in
``rummikub_melds`` lists every set without jokers, as a *template*. The
unknowns are whole numbers:

* for each template, how many copies of it lie on the table (0, 1 or 2);
* for each tile type, how many jokers stand in for a tile of that type;
* for each hand tile, a *switch*: 1 if the tile is played, 0 if it is kept.

One equation per tile type ties them together::

    copies of the type in the chosen templates
        - jokers standing in for the type
        - switches of that type that are on
        = tiles of that type on the board

The left side is the number of real tiles of the type the table needs beyond
the hand tiles played, and the right side says exactly the board's own tiles
supply them: every board tile stays on the table, and nothing else appears
there. A similar equation counts the jokers. The objective gives
``LEX_WEIGHT`` plus the tile's value for each switch that is on. ``LEX_WEIGHT``
is larger than the value of all tiles together, so one more tile always beats
any gain in value.

The five best moves
-------------------
The solver returns one best move. To get the next one, that exact move is
ruled out by one more row and the model is solved again, up to five times.
The row says "at least one switch must differ from the move just found".
Two equal tiles in the hand would allow two switch patterns for "one of them
is played", so their switches are ordered: the second may be on only if the
first is. Each move then has exactly one switch pattern, and ruling out a
pattern rules out exactly one move.

Board check and initial meld
----------------------------
One more row counts the hand tiles played (the sum of the switches). Before
any move is looked for, that count is fixed at 0 and the model is solved once:
"can the board be arranged with nothing added?". If not, the board cannot be
split into legal sets and ``ValueError`` is raised, whatever the hand holds.
The count is then required to be at least 1, and the search for moves begins.

On an initial meld (``first_meld=True``) the rules allow only new sets from
the hand, worth at least ``INITIAL_MELD_POINTS``, jokers counted as the tile
they stand for, with the board left as it is. The board is then arranged by a
model of its own, and the moves come from a second model over the hand alone
with one more row for the points.

The sets on the table
---------------------
The model sees the board as loose tiles, so the board it returns for a move
is one legal arrangement with no regard for the sets that lay on the table.
When the caller also passes those sets (``board_sets``), each move's board is
rearranged afterwards, without the solver, to show as many of them unchanged
as can be found (``rummikub_put_back``). This happens after the moves are
found and never changes which moves are returned or their order. On an
initial meld the table's sets are simply returned as they were given.

Time limit
----------
A call returns within ``TIME_LIMIT_SECONDS``. Each solve is given only the
time that is left. If the time runs out, the moves already found are returned;
see ``GreedySolver.solve``.
"""

import logging
import threading
import time
from typing import NamedTuple

import highspy

from rummikub_check import find_move_problem, set_points, value_sum
from rummikub_melds import assemble, catalogue
from rummikub_put_back import put_back_board_sets
from rummikub_tiles import (
    JOKER,
    MAX_COPIES,
    NUM_REAL,
    NUM_TYPES,
    check_copy_limits,
    count_types,
    parse_tile,
    tile_points,
)

# The whole call, from the first line of ``solve`` to its return, takes at most this long.
TIME_LIMIT_SECONDS = 3.0
# Part of the limit the solver may not use: it pays for the work after the
# solver's last look at the clock (laying out and checking the moves).
RESERVED_SECONDS = 0.25
MAX_MOVES = 5
DRAW = "Draw a tile"
INITIAL_MELD_POINTS = 30
LEX_WEIGHT = 1000
ILLEGAL_BOARD = "board tiles cannot be partitioned into valid sets"
NO_TILES = (0,) * NUM_TYPES

# How one solve can end.
OPTIMAL = "optimal"            # the best solution was found and proven best
INFEASIBLE = "infeasible"      # proven: the rows cannot all hold
BEST_SO_FAR = "best so far"    # time ran out; a solution is held but not proven best
OUT_OF_TIME = "out of time"    # time ran out with no solution at all

# HiGHS settings. The gaps are zero so that the solver stops only at a proven
# best answer, never at one "within tolerance". Presolve, the feasibility-jump
# heuristic and symmetry detection are switched off: they are meant for large
# models, and on these tiny ones each costs more time than it saves (measured;
# see HOW_IT_WORKS.md). None of them changes which answers are best.
SOLVER_OPTIONS = {
    "output_flag": False,
    "mip_rel_gap": 0.0,
    "mip_abs_gap": 0.0,
    "presolve": "off",
    "mip_heuristic_run_feasibility_jump": False,
    "mip_detect_symmetry": False,
}

_log = logging.getLogger(__name__)


class MoveResult(NamedTuple):
    """One move.

    Attributes:
        hand: Tiles left in the hand, in their original order.
        action: Tiles moved from the hand to the table, in hand order.
        sBoard: Every set on the table after the move, each a list of tiles in
            display order (a joker sits in the position whose value it takes);
            together they hold each board tile and each played tile exactly once.
            When the table's sets were given, the ones left unchanged come
            first, as they were given, and the other sets follow.
        numOfTails: Number of tiles played, equal to ``len(action)``.
        valueSum: Sum of the values of the tiles played, a joker counting 30.
    """

    hand: list
    action: list
    sBoard: list
    numOfTails: int
    valueSum: int


class _Variables:
    """The variables of a model while it is being written down.

    Each variable is a whole number from 0 up to its own maximum, and is known
    by its position in the list.
    """

    def __init__(self):
        """Start with no variables."""
        self.most = []
        self.gains = []

    def add(self, most, gain=0):
        """Add a variable and return its number.

        Args:
            most: Largest value the variable may take.
            gain: What one unit of the variable adds to the objective.
        """
        self.most.append(float(most))
        self.gains.append(float(gain))
        return len(self.most) - 1


class _Model:
    """A small integer program inside one HiGHS solver object.

    The model is maximised. It stays in HiGHS between solves, so a row added
    after one solve applies to the next.
    """

    def __init__(self, variables):
        """Create the model with all its variables and no rows yet.

        The variables are handed to HiGHS in one call, which is much faster
        than one call per variable.

        Args:
            variables: The ``_Variables`` of the model.
        """
        self._highs = highspy.Highs()
        for name, value in SOLVER_OPTIONS.items():
            if self._highs.setOptionValue(name, value) != highspy.HighsStatus.kOk:
                raise RuntimeError(f"HiGHS rejected the option {name}={value!r}")
        self._highs.changeObjectiveSense(highspy.ObjSense.kMaximize)
        count = len(variables.most)
        if count:
            # addCols(count, gains, lowest values, largest values, then four
            # arguments describing rows, of which there are none yet).
            self._highs.addCols(count, variables.gains, [0.0] * count, variables.most, 0, [], [], [])
            whole_number = [highspy.HighsVarType.kInteger] * count
            self._highs.changeColsIntegrality(count, list(range(count)), whole_number)
        self._rows = 0
        self._values = []

    def add_row(self, terms, low, high):
        """Require ``low <= sum(coefficient * variable) <= high`` and return the row's number.

        Args:
            terms: ``(variable, coefficient)`` pairs.
            low: Lower limit, or ``None`` for none.
            high: Upper limit, or ``None`` for none.
        """
        variables = [variable for variable, _ in terms]
        coefficients = [float(coefficient) for _, coefficient in terms]
        self._highs.addRow(_limit(low, -1), _limit(high, 1), len(terms), variables, coefficients)
        self._rows += 1
        return self._rows - 1

    def set_row_limits(self, row, low, high):
        """Replace the limits of an existing row; ``None`` means no limit on that side."""
        self._highs.changeRowBounds(row, _limit(low, -1), _limit(high, 1))

    def solve(self, deadline):
        """Solve the model as it stands, stopping at ``deadline`` at the latest.

        Args:
            deadline: A ``time.perf_counter()`` reading.

        Returns:
            ``OPTIMAL``, ``INFEASIBLE``, ``BEST_SO_FAR`` or ``OUT_OF_TIME``.
            After ``OPTIMAL`` and ``BEST_SO_FAR``, ``value`` reads the solution.

        Raises:
            RuntimeError: If HiGHS ends in any other way.
        """
        seconds_left = deadline - time.perf_counter()
        if seconds_left <= 0:
            return OUT_OF_TIME
        self._highs.setOptionValue("time_limit", seconds_left)
        self._highs.run()
        status = self._highs.getModelStatus()
        if status == highspy.HighsModelStatus.kInfeasible:
            return INFEASIBLE
        if status == highspy.HighsModelStatus.kOptimal:
            self._values = list(self._highs.getSolution().col_value)
            return OPTIMAL
        if status == highspy.HighsModelStatus.kTimeLimit:
            if self._highs.getInfo().primal_solution_status == int(highspy.kSolutionStatusFeasible):
                self._values = list(self._highs.getSolution().col_value)
                return BEST_SO_FAR
            return OUT_OF_TIME
        raise RuntimeError(f"HiGHS ended with status {self._highs.modelStatusToString(status)}")

    def value(self, variable):
        """Return a variable's value in the last solution, as a whole number."""
        return int(round(self._values[variable]))


def _limit(value, sign):
    """Return a row limit as HiGHS wants it: the number, or infinity of the given sign for ``None``."""
    return sign * highspy.kHighsInf if value is None else float(value)


def _usable_templates(melds, tiles):
    """Return the templates that ``tiles`` can fill, each with the most copies possible.

    A template is usable when jokers can stand in for every tile type it
    needs and ``tiles`` lacks.

    Args:
        melds: The template catalogue.
        tiles: Per-type counts of the tiles in play, jokers included.

    Returns:
        ``(catalogue index, most copies)`` pairs.
    """
    jokers = tiles[JOKER]
    usable = []
    for index, meld in enumerate(melds):
        missing = 0
        most = MAX_COPIES
        for tile_type in meld.layout:
            if tiles[tile_type] == 0:
                missing += 1
            most = min(most, tiles[tile_type] + jokers)
        if missing > jokers:
            continue
        if missing:
            most = min(most, jokers // missing)
        usable.append((index, most))
    return usable


class _TableModel:
    """The integer program for one position: which sets lie on the table after the move.

    See the module text for the variables and rows. ``board`` tiles must all
    be on the table; ``hand`` tiles may be.

    Attributes:
        switches: ``(tile type, variable)`` per hand tile that could be
            played; the variable is 1 when the tile is played.
    """

    def __init__(self, melds, board, hand):
        """Build the model.

        Args:
            melds: The template catalogue.
            board: Per-type counts of the tiles that must be on the table.
            hand: Per-type counts of the tiles that may be added.

        Raises:
            ValueError: If a board tile fits no set that the tiles in play can
                form, so the board cannot be legal.
        """
        self._melds = melds
        in_play = [on_board + in_hand for on_board, in_hand in zip(board, hand)]
        jokers = in_play[JOKER]
        variables = _Variables()

        # One variable per usable template: its copies on the table.
        # rows[t] collects the terms of the equation of tile type t.
        self._templates = []
        rows = [[] for _ in range(NUM_REAL)]
        for index, most in _usable_templates(melds, in_play):
            variable = variables.add(most)
            self._templates.append((index, variable))
            for tile_type in melds[index].layout:
                rows[tile_type].append((variable, 1))
        if any(board[t] and not rows[t] for t in range(NUM_REAL)) or (board[JOKER] and not self._templates):
            raise ValueError(ILLEGAL_BOARD)

        # One variable per tile type that some template uses: the jokers standing in for it.
        self._stand_ins = []
        joker_row = []
        if jokers:
            for tile_type in range(NUM_REAL):
                if rows[tile_type]:
                    variable = variables.add(jokers)
                    self._stand_ins.append((tile_type, variable))
                    rows[tile_type].append((variable, -1))
                    joker_row.append((variable, 1))

        # One switch per hand tile. A hand tile whose type no template uses
        # can never be played and gets no switch. With two equal tiles the
        # second switch may be on only if the first is, so that "one of the
        # two is played" has a single switch pattern.
        self.switches = []
        second_after_first = []
        for tile_type in range(NUM_TYPES):
            row = joker_row if tile_type == JOKER else rows[tile_type]
            if not row:
                continue
            first = None
            for _ in range(hand[tile_type]):
                switch = variables.add(1, LEX_WEIGHT + tile_points(tile_type))
                self.switches.append((tile_type, switch))
                row.append((switch, -1))
                if first is None:
                    first = switch
                else:
                    second_after_first.append([(switch, 1), (first, -1)])

        # All variables exist; create the model and add the rows.
        self._model = _Model(variables)
        for tile_type in range(NUM_REAL):
            if rows[tile_type]:
                self._model.add_row(rows[tile_type], board[tile_type], board[tile_type])
        if joker_row:
            self._model.add_row(joker_row, board[JOKER], board[JOKER])
        for terms in second_after_first:
            self._model.add_row(terms, None, 0)
        # The number of hand tiles played, unrestricted for now.
        self._played_row = None
        if self.switches:
            self._played_row = self._model.add_row([(switch, 1) for _, switch in self.switches], 0, None)

    def limit_tiles_played(self, low, high):
        """Require the number of hand tiles played to lie in ``low..high``; ``None`` means no upper limit."""
        if self._played_row is not None:
            self._model.set_row_limits(self._played_row, low, high)

    def require_points(self, points):
        """Require the sets on the table to be worth at least ``points``, a joker counting as the tile it stands for."""
        terms = [(variable, self._melds[index].points) for index, variable in self._templates]
        self._model.add_row(terms, points, None)

    def solve(self, deadline):
        """Solve the model; see ``_Model.solve``."""
        return self._model.solve(deadline)

    def played(self):
        """Return the per-type counts of the hand tiles the last solution plays."""
        counts = [0] * NUM_TYPES
        for tile_type, switch in self.switches:
            counts[tile_type] += self._model.value(switch)
        return counts

    def exclude_last_move(self):
        """Add the row that rules out exactly the move of the last solution.

        A different move differs in at least one switch: one that was off is
        on, or one that was on is off. Counting those differences::

            sum(switches that were off) + sum(1 - switch, for those that were on) >= 1
        """
        terms = []
        were_on = 0
        for _, switch in self.switches:
            if self._model.value(switch):
                terms.append((switch, -1))
                were_on += 1
            else:
                terms.append((switch, 1))
        self._model.add_row(terms, 1 - were_on, None)

    def sets(self):
        """Return the sets on the table in the last solution, as tile-type tuples in display order.

        Each chosen template is written out once per copy, and each joker is
        seated in a copy that holds the type it stands for.

        Raises:
            RuntimeError: If a joker finds no position of its type, which
                would mean the solver broke the model's rows.
        """
        copies = []
        for index, variable in self._templates:
            meld = self._melds[index]
            for _ in range(self._model.value(variable)):
                copies.append((meld, list(meld.layout)))
        for tile_type, variable in self._stand_ins:
            to_seat = self._model.value(variable)
            for _, layout in copies:
                if not to_seat:
                    break
                if tile_type in layout:
                    layout[layout.index(tile_type)] = JOKER
                    to_seat -= 1
            if to_seat:
                raise RuntimeError("HiGHS placed a joker with no position to fill")
        return assemble([(meld, tuple(layout)) for meld, layout in copies])


def _parse_list(tiles, name):
    """Return the type indices of a list of tiles.

    Raises:
        TypeError: If ``tiles`` is not a list.
        ValueError: If any element is not a tile in the strict format.
    """
    if not isinstance(tiles, list):
        raise TypeError(f"{name} must be a list of tiles, got {type(tiles).__name__}")
    try:
        return [parse_tile(tile) for tile in tiles]
    except ValueError as error:
        raise ValueError(f"{name}: {error}") from None


def _parse_board_sets(board_sets, board_counts):
    """Return the table's sets that are legal as they lie, and whether all of them are.

    Args:
        board_sets: The caller's ``board_sets``: a list of sets, each a list
            of tiles, or ``None`` when the sets were not given.
        board_counts: Per-type counts of the tiles of ``board``.

    Returns:
        ``(legal_sets, all_legal)``. ``legal_sets`` holds the sets that are a
        legal group or run in the order their tiles were given, each as a
        tuple of type indices. A set that is not legal as it lies cannot be
        kept, so it is left out. Without ``board_sets`` the answer is
        ``([], False)``.

    Raises:
        TypeError: If ``board_sets`` or one of its sets is not a list.
        ValueError: If a tile is not in the strict format, or the sets do not
            hold exactly the tiles of ``board``.
    """
    if board_sets is None:
        return [], False
    if not isinstance(board_sets, list):
        raise TypeError(f"board_sets must be a list of sets, got {type(board_sets).__name__}")
    legal_sets = []
    types_in_sets = []
    for number, tile_set in enumerate(board_sets):
        set_types = _parse_list(tile_set, f"board_sets[{number}]")
        types_in_sets.extend(set_types)
        if set_points(tile_set) is not None:
            legal_sets.append(tuple(set_types))
    if count_types(types_in_sets) != board_counts:
        raise ValueError("board_sets must hold exactly the tiles of board")
    return legal_sets, len(legal_sets) == len(board_sets)


def _as_move(hand, hand_types, board, board_types, played, layouts):
    """Turn a solution into a ``MoveResult`` made of the caller's own tile objects.

    Args:
        hand: The caller's hand.
        hand_types: The type index of each hand tile.
        board: The caller's flat board.
        board_types: The type index of each board tile.
        played: Per-type counts of the hand tiles played.
        layouts: The sets on the table, as tile-type tuples.

    Raises:
        IndexError: If the sets need a tile that is neither on the board nor played.
    """
    to_play = list(played)
    action, action_types, hand_left = [], [], []
    for tile, tile_type in zip(hand, hand_types):
        if to_play[tile_type]:
            to_play[tile_type] -= 1
            action.append(tile)
            action_types.append(tile_type)
        else:
            hand_left.append(tile)
    # Per type, the caller's tiles waiting to be placed: board tiles first.
    waiting = [[] for _ in range(NUM_TYPES)]
    for tile, tile_type in zip(board, board_types):
        waiting[tile_type].append(tile)
    for tile, tile_type in zip(action, action_types):
        waiting[tile_type].append(tile)
    for tiles in waiting:
        tiles.reverse()
    s_board = [[waiting[tile_type].pop() for tile_type in layout] for layout in layouts]
    return MoveResult(hand_left, action, s_board, len(action), value_sum(action))


class GreedySolver:
    """Finds the best moves of a Rummikub position with an integer program solved by HiGHS.

    Nothing is remembered between calls: every call builds its own model.

    Attributes:
        timed_out: Whether the last call ran out of time and returned what it
            had instead of the full answer.
    """

    def __init__(self):
        """Load the template catalogue."""
        self._melds = catalogue()
        self.timed_out = False

    def solve(self, hand, board, first_meld=False, board_sets=None):
        """Find up to ``MAX_MOVES`` best moves.

        Args:
            hand: List of the player's tiles.
            board: Flat list of the tiles on the table.
            first_meld: ``True`` while the player has not yet made the initial
                meld; a move must then be new sets from the hand alone worth
                at least ``INITIAL_MELD_POINTS``, with the board untouched.
            board_sets: Optional. The sets on the table, as a list of lists
                of tiles that together hold exactly the tiles of ``board``.
                With them, each move's board shows as many of these sets
                unchanged as can be found. The moves themselves, and their
                order, are the same with or without ``board_sets``.

        Returns:
            A list of ``MoveResult``, best first, or the string ``DRAW`` when
            no tile can be played. No two moves play the same hand tiles.
            Every move has passed ``rummikub_check.find_move_problem``.

            If the time limit is reached, the moves found so far are returned,
            still in rank order. If it is reached before the first move is
            proven best, the best move the solver holds at that moment is
            returned alone; with none, or if the board check itself did not
            finish, the answer is ``DRAW``. ``timed_out`` tells these cases apart.

        Raises:
            TypeError: If ``hand``, ``board`` or ``board_sets`` is not a list.
            ValueError: On a tile outside the strict format, more than two
                copies of a tile, a board that cannot be split completely
                and disjointly into legal sets, or ``board_sets`` that do
                not hold exactly the tiles of ``board``.
            RuntimeError: If HiGHS fails.
        """
        deadline = time.perf_counter() + TIME_LIMIT_SECONDS - RESERVED_SECONDS
        self.timed_out = False
        hand_types = _parse_list(hand, "hand")
        board_types = _parse_list(board, "board")
        hand_counts = count_types(hand_types)
        board_counts = count_types(board_types)
        check_copy_limits(hand_counts, board_counts)
        table_sets, all_table_sets_legal = _parse_board_sets(board_sets, board_counts)
        if first_meld:
            plays = self._initial_meld_plays(board_counts, hand_counts, deadline, table_sets, all_table_sets_legal)
        else:
            plays = self._turn_plays(board_counts, hand_counts, deadline)
            if table_sets:
                # The moves are found. Only now is each move's board rearranged
                # to show the table's own sets; the tiles played stay the same.
                plays = [
                    (played, put_back_board_sets(layouts, table_sets, deadline))
                    for played, layouts in plays
                ]
        moves = []
        for played, layouts in plays:
            try:
                move = _as_move(hand, hand_types, board, board_types, played, layouts)
                problem = find_move_problem(hand, board, move, first_meld)
            except IndexError:
                move = None
                problem = "the sets need a tile that is neither on the board nor played"
            if problem is None:
                moves.append(move)
            else:
                _log.error(
                    "BUG: a move failed the rules check and was not returned (%s). "
                    "hand=%r board=%r first_meld=%r played=%r sets=%r",
                    problem, hand, board, first_meld, played, layouts,
                )
        return moves if moves else DRAW

    def _turn_plays(self, board, hand, deadline):
        """Return the best plays of an ordinary turn, in which the whole board may be rearranged.

        Returns:
            ``(played, layouts)`` pairs, best first: per-type counts of the
            hand tiles played, and the sets on the table afterwards.
        """
        table = _TableModel(self._melds, board, hand)
        if any(board):
            # The board is legal exactly when "play nothing" has a solution.
            table.limit_tiles_played(0, 0)
            status = table.solve(deadline)
            if status == INFEASIBLE:
                raise ValueError(ILLEGAL_BOARD)
            if status != OPTIMAL:
                self.timed_out = True
                return []
        if not table.switches:
            return []
        table.limit_tiles_played(1, None)
        return self._best_plays(table, deadline)

    def _initial_meld_plays(self, board, hand, deadline, table_sets=(), all_table_sets_legal=False):
        """Return the best plays of an initial meld: new hand-only sets worth at least 30 points.

        The board's sets are listed before the new sets. They are the table's
        own sets when those were given and every one of them is legal.
        Otherwise they are an arrangement of the board found by a model of
        its own, with the table's legal sets put back into it.

        Args:
            board: Per-type counts of the tiles on the table.
            hand: Per-type counts of the player's tiles.
            deadline: A ``time.perf_counter()`` reading.
            table_sets: The table's sets that are legal as they lie.
            all_table_sets_legal: Whether the sets were given and all legal.
        """
        board_sets = []
        if all_table_sets_legal:
            # Legal sets that hold exactly the board's tiles: the board is
            # legal, and it stays as it lies. No solve is needed for it.
            board_sets = list(table_sets)
        elif any(board):
            board_table = _TableModel(self._melds, board, NO_TILES)
            status = board_table.solve(deadline)
            if status == INFEASIBLE:
                raise ValueError(ILLEGAL_BOARD)
            if status != OPTIMAL:
                self.timed_out = True
                return []
            board_sets = board_table.sets()
            if table_sets:
                # Some of the table's sets are not legal as they lie. The
                # legal ones are still put back into the model's arrangement.
                board_sets = put_back_board_sets(board_sets, table_sets, deadline)
        hand_table = _TableModel(self._melds, NO_TILES, hand)
        if not hand_table.switches:
            return []
        hand_table.require_points(INITIAL_MELD_POINTS)
        return [(played, board_sets + new_sets) for played, new_sets in self._best_plays(hand_table, deadline)]

    def _best_plays(self, table, deadline):
        """Solve, rule out the move found, and solve again, up to ``MAX_MOVES`` times.

        Each solve returns the best move not yet ruled out, so the moves come
        out in rank order. The loop ends early when no further move exists or
        when the time runs out.
        """
        plays = []
        while len(plays) < MAX_MOVES:
            status = table.solve(deadline)
            if status == INFEASIBLE:
                break
            if status == OPTIMAL:
                plays.append((table.played(), table.sets()))
                table.exclude_last_move()
                continue
            self.timed_out = True
            if status == BEST_SO_FAR and not plays:
                plays.append((table.played(), table.sets()))
            break
        return plays


_shared = None
_shared_lock = threading.Lock()


def _shared_solver():
    """Return the lazily created process-wide ``GreedySolver``."""
    global _shared
    if _shared is None:
        with _shared_lock:
            if _shared is None:
                _shared = GreedySolver()
    return _shared


def greedy_move(hand, board, first_meld=False, board_sets=None):
    """Return up to five best moves, best first, or ``DRAW``.

    Convenience wrapper around a shared ``GreedySolver``; see
    ``GreedySolver.solve`` for arguments, return value and errors.
    """
    return _shared_solver().solve(hand, board, first_meld, board_sets)

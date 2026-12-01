"""Rummikub move finder: place as many rack tiles as possible (CP-SAT).

Formulation and original implementation (PuLP 4.2 + HiGHS) by Gal Shoshan.
This version solves the same model with OR-Tools CP-SAT, so that a solve has a
hard time limit and can keep the sets already on the table. ``solver.py`` maps
the tile types used here to the physical tiles of a game state.

Model, after den Hertog and Hulshof, "Solving Rummikub problems by integer
linear programming", The Computer Journal 49(6), 2006, with jokers decoupled
from the sets. Each catalogue template ``s`` (a joker-free group or run, see
``rummikub_melds``) gets an integer ``x_s`` counting its new copies on the
table after the move, each real tile type ``t`` gets an integer ``v_t``
counting the jokers that stand in for a ``t`` in those copies, and each set
``k`` on the table gets a 0/1 ``keep_k``: it stays exactly as it is. With
``b_t`` and ``h_t`` the board and hand counts of ``t``, ``a_ts`` its
multiplicity in ``s`` and ``c_tk`` in ``k``::

    maximise    LEX_WEIGHT * tiles on the table + points on the table
    subject to  b_t <= sum_s a_ts x_s - v_t + sum_k c_tk keep_k <= b_t + h_t
                v_t <= sum_s a_ts x_s                      for every real type t
                b_J <= sum_t v_t + sum_k c_Jk keep_k <= b_J + h_J    for jokers

The middle expression is the number of real ``t`` tiles on the table. Its
lower bound keeps every board tile there (the board may be rearranged freely
but never taken from); its upper bound places each hand tile at most once.
The formulation is exact: every set has at least three tiles and the game has
only two jokers, so a template copy keeps a real tile however the jokers fall,
and ``v_t`` jokers can always be dealt into ``v_t`` distinct copies holding a
``t``. It needs one variable per usable template and per tile type instead of
one per joker pattern (185 templates in place of 1,173 joker-aware melds).

``LEX_WEIGHT`` exceeds the 788 points of a whole tile set (face value, joker
30), so one extra tile always outweighs any gain in points: the scalarisation
is exactly lexicographic, maximising tiles first and points shed among
equal-tile plays. A second solve fixes that optimum and keeps as many sets on
the table untouched as possible, so the move is easy to follow.

Initial meld: the official rules require a player's first play to consist of
new sets built only from their own rack and worth at least
``INITIAL_MELD_POINTS``, jokers counted at the value they represent, with the
board left untouched. That model covers the hand alone and adds
``sum points_s x_s >= 30``; it is infeasible when there is no such play.
"""

import time
from typing import NamedTuple

from ortools.sat.python import cp_model

from rummikub_melds import assemble, catalogue
from rummikub_tiles import (
    JOKER,
    JOKER_POINTS,
    MAX_COPIES,
    NUM_REAL,
    NUM_TYPES,
    tile_value,
)

INITIAL_MELD_POINTS = 30
LEX_WEIGHT = 1000
# A solve never runs longer than this (project constraint).
TIME_LIMIT_SECONDS = 5.0
# Most of that the second solve (keeping sets untouched) may use.
TIE_BREAK_SECONDS = 1.0
_ALL_REAL = (1 << NUM_REAL) - 1
_ZEROS = (0,) * NUM_TYPES

_MELDS = catalogue()
_MASKS = tuple(m.mask for m in _MELDS)


class Plan(NamedTuple):
    """The table after the best move, in tile types.

    Attributes:
        kept: For each input set, whether it stays exactly as it is.
        layouts: The other sets, each a tuple of type indices in display
            order (a joker sits in the position whose value it takes).
        placed: Number of hand tiles on the table.
        status: CP-SAT status of the main solve (``"OPTIMAL"`` or ``"FEASIBLE"``).
    """

    kept: tuple
    layouts: tuple
    placed: int
    status: str


def _mask_of(counts):
    """Return the bitmask of real tile types whose count is positive."""
    mask = 0
    for t in range(NUM_REAL):
        if counts[t]:
            mask |= 1 << t
    return mask


def _bits(mask):
    """Return the number of set bits in a non-negative integer."""
    return mask.bit_count()


def _usable(avail):
    """Return the templates the available tiles and jokers can fill.

    A template is usable when the jokers in ``avail`` can stand in for every
    one of its types that ``avail`` lacks.
    """
    absent = _ALL_REAL ^ _mask_of(avail)
    jokers = avail[JOKER]
    return [i for i, mask in enumerate(_MASKS) if _bits(mask & absent) <= jokers]


class _Model:
    """One CP-SAT problem over catalogue templates, joker slots and kept sets."""

    def __init__(self, avail, low, kept_counts=()):
        """Build the variables and the tile-conservation rows.

        Args:
            avail: Copies of each type on the table and in the hand together,
                the most that may lie on the table afterwards.
            low: Copies of each type that must lie on the table.
            kept_counts: Per-type counts of each set that may be kept as it is.
        """
        self.model = cp_model.CpModel()
        # False when some tile that must lie on the table fits no set at all.
        self.possible = True
        model, jokers = self.model, avail[JOKER]
        in_templates = [[] for _ in range(NUM_REAL)]
        self.templates = []
        for i in _usable(avail):
            layout = _MELDS[i].layout
            bound = min(MAX_COPIES, min(avail[t] + jokers for t in layout))
            missing = sum(1 for t in layout if not avail[t])
            if missing:
                bound = min(bound, jokers // missing)
            var = model.new_int_var(0, bound, f"x{i}")
            self.templates.append((i, var))
            for t in layout:
                in_templates[t].append(var)

        self.keep = [model.new_bool_var(f"keep{k}") for k in range(len(kept_counts))]
        in_kept = [[] for _ in range(NUM_TYPES)]
        for counts, var in zip(kept_counts, self.keep):
            for t, count in enumerate(counts):
                if count:
                    in_kept[t].append(count * var)

        self.stand_ins = []
        self.on_table = []
        for t in range(NUM_REAL):
            terms = in_templates[t] + in_kept[t]
            if not terms:
                self.possible = self.possible and not low[t]
                continue
            expression = sum(terms)
            if jokers and in_templates[t]:
                var = model.new_int_var(0, jokers, f"j{t}")
                self.stand_ins.append((t, var))
                # A joker stands in only inside a new set, never in a kept one.
                model.add(var <= sum(in_templates[t]))
                expression -= var
            model.add_linear_constraint(expression, low[t], avail[t])
            self.on_table.append((t, expression))
        if jokers:
            terms = [var for _, var in self.stand_ins] + in_kept[JOKER]
            if terms:
                model.add_linear_constraint(sum(terms), low[JOKER], jokers)
                self.on_table.append((JOKER, sum(terms)))
            else:
                self.possible = self.possible and not low[JOKER]

    def objective(self):
        """``LEX_WEIGHT`` per tile on the table plus its penalty points."""
        return sum(
            (LEX_WEIGHT + (JOKER_POINTS if t == JOKER else tile_value(t))) * expression
            for t, expression in self.on_table
        )

    def variables(self):
        """Every decision variable, for hints."""
        return (
            self.keep
            + [var for _, var in self.templates]
            + [var for _, var in self.stand_ins]
        )

    def read(self, solver, status):
        """Return the solver's answer as a ``Plan`` (``placed`` counts the whole table)."""
        chosen = [(i, solver.value(var)) for i, var in self.templates if solver.value(var)]
        jokers = [(t, solver.value(var)) for t, var in self.stand_ins if solver.value(var)]
        return Plan(
            kept=tuple(bool(solver.value(var)) for var in self.keep),
            layouts=tuple(assemble(_deal(chosen, jokers))),
            placed=sum(solver.value(expression) for _, expression in self.on_table),
            status=solver.status_name(status),
        )


def _new_solver(seconds):
    """Return a solver that stops after ``seconds``, and never after 5 s."""
    solver = cp_model.CpSolver()
    solver.parameters.max_time_in_seconds = max(0.0, min(TIME_LIMIT_SECONDS, seconds))
    # One worker with a fixed seed: the same request always gets the same
    # answer, which the benchmark and the tests rely on.
    solver.parameters.num_workers = 1
    solver.parameters.random_seed = 0
    # Presolve costs more than it saves on these small models.
    solver.parameters.cp_model_presolve = False
    return solver


def best_turn(sets, hand, deadline):
    """Solve an ordinary turn, in which the whole board may be rearranged.

    Args:
        sets: ``(counts, legal)`` per set on the table: its per-type counts
            and whether it is legal, so that it may stay as it is.
        hand: Per-type counts of the player's tiles.
        deadline: ``time.perf_counter()`` value to stop at.

    Returns:
        A ``Plan``, or ``None`` when the board tiles cannot all be laid out or
        no answer was found in time.
    """
    board = [sum(column) for column in zip(_ZEROS, *(counts for counts, _ in sets))]
    avail = [b + h for b, h in zip(board, hand)]
    keepable = [k for k, (_, legal) in enumerate(sets) if legal]
    model = _Model(avail, board, [sets[k][0] for k in keepable])
    if not model.possible or not model.on_table:
        return None
    objective = model.objective()
    model.model.maximize(objective)
    # The unchanged board is always feasible; hinting it gives the search a
    # legal answer from the start.
    for var in model.keep:
        model.model.add_hint(var, 1)
    for var in model.variables()[len(model.keep):]:
        model.model.add_hint(var, 0)
    solver = _new_solver(deadline - time.perf_counter())
    status = solver.solve(model.model)
    if status not in (cp_model.OPTIMAL, cp_model.FEASIBLE):
        return None

    # Second solve: with tiles and points fixed at their best, keep as many
    # sets untouched as possible. The first answer is the hint, so running out
    # of time here loses nothing.
    best = solver
    seconds = min(TIE_BREAK_SECONDS, deadline - time.perf_counter())
    placed = sum(solver.value(expression) for _, expression in model.on_table) - sum(board)
    if model.keep and placed and seconds > 0:
        model.model.add(objective == round(solver.objective_value))
        model.model.clear_hints()
        for var in model.variables():
            model.model.add_hint(var, solver.value(var))
        model.model.maximize(sum(model.keep))
        tie_breaker = _new_solver(seconds)
        if tie_breaker.solve(model.model) in (cp_model.OPTIMAL, cp_model.FEASIBLE):
            best = tie_breaker

    plan = model.read(best, status)
    kept = [False] * len(sets)
    for k, stays in zip(keepable, plan.kept):
        kept[k] = stays
    return plan._replace(kept=tuple(kept), placed=placed)


def best_opening(hand, deadline):
    """Solve an initial-meld turn: new hand-only sets worth at least 30 points.

    Returns:
        A ``Plan`` of the new sets alone, or ``None`` when there is no such play.
    """
    model = _Model(hand, _ZEROS)
    if not model.templates:
        return None
    model.model.add(sum(_MELDS[i].points * var for i, var in model.templates) >= INITIAL_MELD_POINTS)
    model.model.maximize(model.objective())
    solver = _new_solver(deadline - time.perf_counter())
    status = solver.solve(model.model)
    if status not in (cp_model.OPTIMAL, cp_model.FEASIBLE):
        return None
    return model.read(solver, status)


def _deal(chosen, jokers):
    """Expand chosen templates into copies and seat each joker in a copy holding its type.

    Returns:
        A list of ``(meld, layout)`` pairs, one per copy, with ``JOKER``
        in the positions jokers take.

    Raises:
        RuntimeError: If a joker finds no free position of its type.
    """
    copies = [(_MELDS[i], list(_MELDS[i].layout)) for i, k in chosen for _ in range(k)]
    for t, count in jokers:
        for _, layout in copies:
            if not count:
                break
            if t in layout:
                layout[layout.index(t)] = JOKER
                count -= 1
        if count:
            raise RuntimeError("the solver placed a joker with no position to fill")
    return [(meld, tuple(layout)) for meld, layout in copies]

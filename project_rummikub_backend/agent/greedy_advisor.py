"""Greedy Rummikub advisor: the single entry point for code outside this folder.

Import only from here::

    from greedy_advisor import get_move

    result, timed_out = get_move(hand, board, first_meld=False, board_sets=None)

``get_move`` is the only public name. The formats of the arguments and of the
result are described in ``greedy_advisor.md``, next to this file. Everything
the advisor needs is in the ``greedy`` folder.
"""

import sys
from pathlib import Path

# The files in ``greedy`` import each other by plain module name
# (``from rummikub_tiles import ...``), so that folder has to be on the path.
sys.path.insert(0, str(Path(__file__).resolve().parent / "greedy"))

from rummikub_greedy import GreedySolver as _GreedySolver

__all__ = ["get_move"]


def get_move(hand, board, first_meld=False, board_sets=None):
    """Return the best moves for a position, and whether the time limit cut the search short.

    Args:
        hand: List of the player's tiles. A tile is ``"J"`` (joker) or a
            tuple ``(number, color)``, for example ``(5, "red")``.
        board: Flat list of every tile on the table, with no set structure.
        first_meld: ``True`` if the player has not yet made the initial meld.
        board_sets: Optional. The sets on the table: a list of lists of
            tiles that together hold exactly the tiles of ``board``. With
            them, the board of each move keeps as many of these sets
            unchanged as can be found. The moves and their order are the
            same with or without it.

    Returns:
        A pair ``(result, timed_out)``.

        ``result`` is a list of 1 to 5 moves, best first, each a tuple
        ``(hand, action, sBoard, numOfTails, valueSum)``; or the string
        ``"Draw a tile"`` when no tile can be played.

        ``timed_out`` is ``True`` when the call stopped because of the time
        limit. ``result`` is then only what was found in time: there may be
        more moves or better moves, and ``"Draw a tile"`` may stand for a
        position that does have a move.

    Raises:
        TypeError: If ``hand``, ``board`` or ``board_sets`` is not a list.
        ValueError: On a tile outside the format, more than two copies of a
            tile, a board that cannot be split into legal sets, or
            ``board_sets`` that do not hold exactly the tiles of ``board``.
        RuntimeError: If the HiGHS solver fails.
    """
    # A solver of its own for every call. The solver keeps the time-out flag
    # of its last call, so a solver shared by two calls running at the same
    # time (two requests to a server) could report the other call's flag.
    solver = _GreedySolver()
    result = solver.solve(hand, board, first_meld, board_sets)
    return result, solver.timed_out

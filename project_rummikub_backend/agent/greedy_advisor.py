"""Greedy Rummikub advisor: the single entry point for code outside this folder.

Import only from here::

    from greedy_advisor import get_move

    result = get_move(hand, board, first_meld=False)

``get_move`` is the only public name. The formats of the arguments and of the
result are described in ``greedy_advisor.md``, next to this file. Everything
the advisor needs is in the ``greedy`` folder.
"""

import sys
from pathlib import Path

# The files in ``greedy`` import each other by plain module name
# (``from rummikub_tiles import ...``), so that folder has to be on the path.
sys.path.insert(0, str(Path(__file__).resolve().parent / "greedy"))

from rummikub_greedy import greedy_move as _greedy_move

__all__ = ["get_move"]


def get_move(hand, board, first_meld=False):
    """Return the best moves for a position, or the recommendation to draw.

    Args:
        hand: List of the player's tiles. A tile is ``"J"`` (joker) or a
            tuple ``(number, color)``, for example ``(5, "red")``.
        board: Flat list of every tile on the table, with no set structure.
        first_meld: ``True`` if the player has not yet made the initial meld.

    Returns:
        A list of 1 to 5 moves, best first, each a tuple
        ``(hand, action, sBoard, numOfTails, valueSum)``; or the string
        ``"Draw a tile"`` when no tile can be played.

    Raises:
        TypeError: If ``hand`` or ``board`` is not a list.
        ValueError: On a tile outside the format, more than two copies of a
            tile, or a board that cannot be split into legal sets.
        RuntimeError: If the HiGHS solver fails.
    """
    return _greedy_move(hand, board, first_meld)

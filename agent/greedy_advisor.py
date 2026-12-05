import sys
from pathlib import Path

# The greedy policy's files import each other by plain module name
# (``from rummikub_tiles import ...``), so their folder has to be on the path.
sys.path.insert(0, str(Path(__file__).resolve().parent / "policies" / "greedy"))

from rummikub_greedy import greedy_move


def get_move(hand, board, first_meld=False):
    return {"greedy_result": greedy_move(hand, board, first_meld), "max_q_result": ''}

"""Independent check of a move against the rules of Rummikub.

This module knows nothing about how a move was found. It looks only at the
caller's hand and board and at the move itself, and decides by the rules
whether the move is legal. The agent runs it on every move before returning
it, and the tests run it on every move they see.

A move is the tuple ``(hand, action, sBoard, numOfTails, valueSum)`` described
in ``greedy_advisor.md``. Tiles are ``"J"`` or ``(number, color)``.
"""

from collections import Counter

JOKER_TILE = "J"
JOKER_VALUE = 30
MIN_SET_SIZE = 3
MAX_GROUP_SIZE = 4
HIGHEST_NUMBER = 13
INITIAL_MELD_POINTS = 30


def tile_value(tile):
    """Return the value of a tile for ranking moves: its number, or 30 for a joker."""
    return JOKER_VALUE if tile == JOKER_TILE else tile[0]


def value_sum(tiles):
    """Return the sum of the values of a list of tiles, a joker counting 30."""
    return sum(tile_value(tile) for tile in tiles)


def group_points(tiles):
    """Return the points of ``tiles`` read as a group, or ``None`` if it is not a legal group.

    A group is 3 or 4 tiles of one number in different colours. A joker may
    stand in for any missing colour and scores the group's number.
    """
    real = [tile for tile in tiles if tile != JOKER_TILE]
    if not MIN_SET_SIZE <= len(tiles) <= MAX_GROUP_SIZE or not real:
        return None
    numbers = {number for number, _ in real}
    colors = [color for _, color in real]
    if len(numbers) != 1 or len(set(colors)) != len(colors):
        return None
    return real[0][0] * len(tiles)


def run_points(tiles):
    """Return the points of ``tiles`` read as a run in the order given, or ``None`` if it is not one.

    A run is 3 or more tiles of one colour with consecutive numbers, lowest
    first, staying inside 1..13. A joker takes the number of its position.
    """
    real_positions = [(position, tile) for position, tile in enumerate(tiles) if tile != JOKER_TILE]
    if len(tiles) < MIN_SET_SIZE or not real_positions:
        return None
    if len({color for _, (_, color) in real_positions}) != 1:
        return None
    # Every real tile must agree on the number of the run's first position.
    starts = {number - position for position, (number, _) in real_positions}
    if len(starts) != 1:
        return None
    start = starts.pop()
    end = start + len(tiles) - 1
    if start < 1 or end > HIGHEST_NUMBER:
        return None
    return sum(range(start, end + 1))


def set_points(tiles):
    """Return the points of a legal set, or ``None`` if ``tiles`` is neither a group nor a run."""
    as_group = group_points(tiles)
    as_run = run_points(tiles)
    if as_group is None:
        return as_run
    if as_run is None:
        return as_group
    return max(as_group, as_run)


def find_move_problem(hand, board, move, first_meld=False):
    """Return ``None`` if ``move`` is legal for this hand and board, else a sentence saying what is wrong.

    Checked for every move:

    * the move has five parts, plays at least one tile, and its counts and
      value sum match the tiles it lists;
    * the tiles left in the hand plus the tiles played are exactly the hand;
    * the tiles on the new board are exactly the old board's tiles plus the
      tiles played, each exactly once;
    * every set on the new board is a legal group or run.

    Checked in addition for an initial meld (``first_meld``): the new board
    begins with sets holding exactly the old board's tiles, and the sets after
    them hold exactly the played tiles and are worth at least 30 points.

    Args:
        hand: The player's tiles as given to the agent.
        board: The flat list of board tiles as given to the agent.
        move: The move to check.
        first_meld: Whether the turn is an initial meld.
    """
    if not isinstance(move, tuple) or len(move) != 5:
        return "a move must be a tuple of five parts"
    hand_left, action, s_board, num_of_tiles, move_value = move
    if not action:
        return "a move must play at least one tile"
    if num_of_tiles != len(action):
        return f"numOfTails is {num_of_tiles} but {len(action)} tiles are played"
    if move_value != value_sum(action):
        return f"valueSum is {move_value} but the played tiles sum to {value_sum(action)}"
    if Counter(hand_left) + Counter(action) != Counter(hand):
        return "the tiles left in the hand plus the tiles played are not the original hand"
    on_new_board = Counter(tile for tile_set in s_board for tile in tile_set)
    if on_new_board != Counter(board) + Counter(action):
        return "the new board is not exactly the old board's tiles plus the tiles played"
    for tile_set in s_board:
        if set_points(tile_set) is None:
            return f"{tile_set} is not a legal group or run"
    if first_meld:
        return _find_initial_meld_problem(board, action, s_board)
    return None


def _find_initial_meld_problem(board, action, s_board):
    """Return what is wrong with an initial meld whose sets are all legal, or ``None``."""
    board_tiles = Counter(board)
    seen = Counter()
    split = 0
    # Walk past the leading sets until they hold as many tiles as the old board.
    while split < len(s_board) and sum(seen.values()) < len(board):
        seen += Counter(s_board[split])
        split += 1
    if seen != board_tiles:
        return "an initial meld must leave the board's own sets apart from the new sets"
    new_sets = s_board[split:]
    if Counter(tile for tile_set in new_sets for tile in tile_set) != Counter(action):
        return "the new sets of an initial meld must hold exactly the tiles played"
    points = sum(set_points(tile_set) for tile_set in new_sets)
    if points < INITIAL_MELD_POINTS:
        return f"the initial meld is worth {points} points, fewer than {INITIAL_MELD_POINTS}"
    return None

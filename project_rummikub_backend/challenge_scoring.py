"""Scoring for community "beat the algorithm" challenges, as pure functions.

Challenges and the leaderboard live in Firestore; nothing here touches storage.
"""

from models import GameState, Set
from validator import validate_board, validate_opening


def count_placed_rack_tiles(
    initial: GameState, final_board: list[Set], first_meld: bool = False
) -> int:
    """Check a submitted board is a legal result for ``initial``; return how many rack tiles it places.

    Every tile that started on the board must still be on it, and every other tile must come
    from the rack, unchanged. With ``first_meld`` the 30-point opening rule applies. Raises ``ValueError`` with the reason otherwise.
    """
    is_valid, error_message = validate_board(final_board)
    if not is_valid:
        raise ValueError(error_message)
    final_tiles = [tile for s in final_board for tile in s.tiles]
    if len({tile.id for tile in final_tiles}) != len(final_tiles):
        raise ValueError("A tile appears more than once on the board.")

    board_tiles = {tile.id: tile for s in initial.board for tile in s.tiles}
    rack_tiles = {tile.id: tile for tile in initial.rack}
    final_by_id = {tile.id: tile for tile in final_tiles}
    if board_tiles.keys() - final_by_id.keys():
        raise ValueError("Tiles that were on the board cannot be removed.")
    placed = 0
    for tile_id, tile in final_by_id.items():
        original = board_tiles.get(tile_id) or rack_tiles.get(tile_id)
        if original is None or (original.color, original.value) != (tile.color, tile.value):
            raise ValueError(f"Tile {tile_id} is not part of this challenge.")
        if tile_id in rack_tiles:
            placed += 1
    if first_meld:
        is_valid, error_message = validate_opening(initial.board, final_board)
        if not is_valid:
            raise ValueError(error_message)
    return placed


def challenge_score(human_placed: int, ai_placed: int) -> int:
    """``human_placed - ai_placed``: positive beats the algorithm, 0 ties it."""
    return human_placed - ai_placed
